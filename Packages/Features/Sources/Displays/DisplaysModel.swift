// CoreGraphics provides display IDs.
import CoreGraphics
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the settings' names.
import SystemBridge
// os provides the lock around macOS's message.
import os

/// How often the brightness is looked at while a tab shows it.
///
/// macOS tells of changes, but not on every version, and it doesn't say so when it won't. So the looks go on until its
/// message has come once, and afterwards a rare one makes sure that it still comes.
struct BrightnessPace: Sendable {
    /// Between two looks as long as macOS hasn't told of a change by itself.
    var usual = Duration.milliseconds(250)
    /// Between two looks once it has.
    var told = Duration.seconds(2)
    /// Between two looks while the brightness is changing, so the knob glides along with macOS.
    var moving = Duration.milliseconds(50)
    /// How long after a change it still counts as changing.
    var glide = Duration.milliseconds(500)
    /// How long after the slider was used what macOS says is left alone: it may be from before.
    var rest = Duration.milliseconds(500)
}

/// The displays, and changes on their way to them.
///
/// Changes show at once and reach the display in the background, the newest one only: a monitor
/// takes a twentieth of a second per message, far longer than a slider waits.
///
/// While a tab is open, the brightness of the displays macOS controls itself follows whatever changes it. Other
/// monitors are slow to answer, so they're only asked when the tab opens.
@MainActor
@Observable
final class DisplaysModel {
    /// What's on its way to a display.
    private struct Change: Hashable {
        /// The display.
        let display: CGDirectDisplayID
        /// What changes.
        let kind: Kind

        /// The kinds of changes that replace each other.
        enum Kind: Hashable {
            /// The brightness.
            case brightness
            /// The picture's darkness.
            case picture
            /// A monitor's setting.
            case setting(MonitorSetting)
        }
    }

    /// The displays; nil until they were read.
    private(set) var displays: [DisplayState]?

    /// Reads and changes displays.
    @ObservationIgnored let hardware: DisplayHardware
    /// The displays' names.
    @ObservationIgnored let names: @MainActor () -> [CGDirectDisplayID: String]
    /// Changes not sent yet, the newest of each kind.
    @ObservationIgnored private var waiting: [Change: @Sendable (DisplayHardware) async -> Void] = [:]
    /// Sends them.
    @ObservationIgnored private var sender: Task<Void, Never>?
    /// How often something was changed, so an older reading can't undo a change.
    @ObservationIgnored private var changes = 0
    /// The displays were plugged in or out since they were read.
    @ObservationIgnored private var isStale = true
    /// How often the brightness is looked at.
    @ObservationIgnored private let pace: BrightnessPace
    /// The change being sent right now.
    @ObservationIgnored private var sending: Change?
    /// The displays whose brightness slider is held.
    @ObservationIgnored private var held: Set<CGDirectDisplayID> = []
    /// When each display's brightness was last changed from here.
    @ObservationIgnored private var touched: [CGDirectDisplayID: ContinuousClock.Instant] = [:]
    /// How many open tabs show the displays, one per island at most.
    @ObservationIgnored private var watchers = 0
    /// The displays being followed.
    @ObservationIgnored private var followed: [CGDirectDisplayID] = []
    /// Follows them, once for all tabs.
    @ObservationIgnored private var following: Task<Void, Never>?
    /// How often the brightness was found changed, so an older reading of all displays can't undo that.
    @ObservationIgnored private var updates = 0
    /// Whether macOS told of the last change that came from outside; nil before there was one.
    @ObservationIgnored private(set) var tellsChanges: Bool?
    /// Says so in the log, because it can't be seen anywhere else.
    @ObservationIgnored private let logger: Logger?

    /// Creates the model.
    /// - Parameters:
    ///   - hardware: Reads and changes displays.
    ///   - pace: How often the brightness is looked at.
    ///   - logger: Where to say whether macOS tells of changes.
    ///   - names: The displays' names.
    init(
        hardware: DisplayHardware, pace: BrightnessPace = BrightnessPace(), logger: Logger? = nil,
        names: @escaping @MainActor () -> [CGDirectDisplayID: String]
    ) {
        // Kept.
        self.hardware = hardware
        // Kept.
        self.pace = pace
        // Kept.
        self.logger = logger
        // Kept.
        self.names = names
    }

    /// Reads every display. A change made meanwhile wins over what was read.
    func load() async {
        // As of now.
        let (before, updatesBefore) = (changes, updates)
        // From what's known.
        var read = await hardware.read(names: names(), known: displays ?? [])
        // Closed, or something changed meanwhile: the next look gets it.
        guard !Task.isCancelled, waiting.isEmpty, changes == before else { return }
        // Monitors took their time, so a brightness can be older than the one shown.
        for index in read.indices {
            // The one shown, if it's changed the same way.
            guard let shown = state(of: read[index].id), shown.method == read[index].method else { continue }
            // The slider is or was just used, or following was faster.
            if !isSettled(shown.id) || (shown.method == .system && updates != updatesBefore) {
                // That one stays.
                read[index].brightness = shown.brightness
            }
        }
        // Only real changes reach the views.
        if displays != read { displays = read }
        // Fresh.
        isStale = false
        // There may be others now.
        followSystemDisplays()
    }

    /// Keeps the displays up to date for as long as a tab shows them: reads all of them once, and then follows the
    /// brightness of those macOS controls itself. Ends when its task is cancelled, which SwiftUI does with the tab.
    func follow() async {
        // One more tab.
        watchers += 1
        // Right away if they're known from the last time.
        followSystemDisplays()
        // Somebody may have turned a knob meanwhile. Not awaited: a monitor may still be thinking when the tab closes.
        let reading = Task { await load() }
        // Nothing ever comes. This only waits for the tab to close, without a clock.
        for await _ in AsyncStream(Never.self, { _ in }) {}
        // Nobody looks any more.
        reading.cancel()
        // One tab less.
        watchers -= 1
        // A slider that went away with its tab can't say that it was let go.
        held = []
        // Stops after the last one.
        followSystemDisplays()
    }

    /// A brightness slider was grabbed or let go. What macOS says doesn't move it in between.
    /// - Parameters:
    ///   - isHeld: Whether it's held.
    ///   - display: The display.
    func setHeld(_ isHeld: Bool, of display: CGDirectDisplayID) {
        // Grabbed or let go.
        if isHeld { held.insert(display) } else { held.remove(display) }
        // Only just: it rests for a moment afterwards.
        touched[display] = .now
    }

    /// Follows the displays macOS controls itself while a tab is open, and nothing otherwise.
    private func followSystemDisplays() {
        // Which ones.
        let wanted = watchers > 0 ? (displays ?? []).filter { $0.method == .system }.map(\.id) : []
        // As it is already, also for a second tab.
        guard wanted != followed else { return }
        // Not the old ones any more.
        following?.cancel()
        // From now on.
        followed = wanted
        // Until it's cancelled.
        following = wanted.isEmpty ? nil : Task { [weak self] in await self?.follow(wanted) }
    }

    /// Looks at some displays' brightness whenever macOS says that it changed, and now and then in case it doesn't.
    /// - Parameter displays: The displays.
    private func follow(_ displays: [CGDirectDisplayID]) async {
        // Rings for each look. Looks that pile up are one.
        let (bell, ringer) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Whether macOS rang since the last look. It may do so on any thread.
        let hasRung = OSAllocatedUnfairLock(initialState: false)
        // Whenever the brightness changes.
        let observation = await hardware.system.observe(displays) {
            // It was macOS.
            hasRung.withLock { $0 = true }
            // Look.
            ringer.yield()
        }
        // Until the tab closes.
        defer { observation?.cancel() }
        // The next look if nobody rings before.
        var clock: Task<Void, Never>?
        // Not after the tab closed either.
        defer { clock?.cancel() }
        // Whether macOS's message has come, in this very tab.
        var isTold = false
        // Whether the look before saw everything. The first one finds what changed while the tab was closed, and one
        // after the slider was used what changed meanwhile; macOS can't be blamed for either.
        var hadSeen = false
        // When the brightness last changed.
        var lastUpdate: ContinuousClock.Instant?
        // What was missed until now.
        ringer.yield()
        // Each look, one after the other.
        for await _ in bell {
            // Whether macOS rang for this one.
            let wasTold = hasRung.withLock { hasRung in
                // From now on it's for the next one.
                defer { hasRung = false }
                // As it was.
                return hasRung
            }
            // What's new.
            let isNew = await update(displays)
            // Whether it was changing already.
            let wasMoving = lastUpdate.map { $0.duration(to: .now) < pace.glide } ?? false
            // It works if it came, and not if something started to change without it.
            if wasTold || (isNew && !wasMoving && hadSeen) {
                // One of the two.
                isTold = wasTold
                // For the log.
                note(isTold)
            }
            // For the next look.
            hadSeen = displays.allSatisfy(isSettled)
            // Changing.
            if isNew { lastUpdate = .now }
            // How long until the next look.
            let pause =
                if isNew || wasMoving {
                    // There's probably more to come.
                    pace.moving
                } else if isTold, hadSeen {
                    // Only to make sure.
                    pace.told
                } else {
                    // Nobody else would notice, or the slider was just used and what came meanwhile was left alone.
                    pace.usual
                }
            // Not the one from before.
            clock?.cancel()
            // The new one.
            clock = Task {
                // Unless somebody rings first.
                guard (try? await Task.sleep(for: pause)) != nil else { return }
                // Time to look.
                ringer.yield()
            }
        }
    }

    /// Remembers whether macOS tells of changes, and logs it whenever that's new.
    /// - Parameter tells: Whether it did just now.
    private func note(_ tells: Bool) {
        // Only news.
        guard tells != tellsChanges else { return }
        // Kept.
        tellsChanges = tells
        // Kept by macOS too, for the next look at the log.
        logger?.notice("the brightness changed \(tells ? "and macOS told" : "but macOS didn't tell", privacy: .public)")
    }

    /// Looks at some displays' brightness and shows it, unless the slider is being used.
    /// - Parameter displays: The displays.
    /// - Returns: Whether one of them had changed.
    private func update(_ displays: [CGDirectDisplayID]) async -> Bool {
        // Not yet.
        var isNew = false
        // Each one.
        for display in displays where isSettled(display) {
            // From macOS; a closed lid has none.
            guard let level = await hardware.system.brightness(of: display).map(Double.init) else { continue }
            // The tab closed or the slider was used meanwhile: this one is too old.
            guard !Task.isCancelled, isSettled(display) else { continue }
            // Still there, and really different: macOS rounds what it's given, which isn't a change.
            guard let index = self.displays?.firstIndex(where: { $0.id == display && $0.method == .system }),
                let shown = self.displays?[index].brightness, abs(shown - level) > 0.002
            else { continue }
            // Shown.
            self.displays?[index].brightness = level
            // Newer than any reading under way.
            updates += 1
            // Changed.
            isNew = true
        }
        // One of them.
        return isNew
    }

    /// Whether a display's brightness wasn't changed from here just now, so what's read is what should be shown.
    /// - Parameter display: The display.
    private func isSettled(_ display: CGDirectDisplayID) -> Bool {
        // Its brightness on its way.
        let change = Change(display: display, kind: .brightness)
        // Held, waiting or being sent.
        guard !held.contains(display), waiting[change] == nil, sending != change else { return false }
        // Long enough ago, or never.
        return touched[display].map { $0.duration(to: .now) >= pace.rest } ?? true
    }

    /// Reads the displays if they were never read or the layout changed.
    func loadIfNeeded() async {
        // Known.
        guard displays == nil || isStale else { return }
        // Read.
        await load()
    }

    /// A display was plugged in or out, or macOS set the pictures back.
    func layoutChanged() {
        // Read again before the next use.
        isStale = true
        // Monitors may be somewhere else now.
        Task { [hardware] in await hardware.monitors.displaysChanged() }
        // Dimmed pictures are set back by macOS.
        for state in displays ?? [] where state.pictureFactor != 1 { sendPicture(state) }
    }

    /// Changes a display's brightness.
    /// - Parameters:
    ///   - brightness: From 0 to 1.
    ///   - display: The display.
    func setBrightness(_ brightness: Double, of display: CGDirectDisplayID) {
        // Shown at once.
        guard let state = change(display, { $0.brightness = min(max(brightness, 0), 1) }) else { return }
        // Wins over what macOS says for a moment.
        touched[display] = .now
        // Then sent.
        send(Change(display: display, kind: .brightness)) { await $0.applyBrightness(state) }
    }

    /// Darkens a display beyond its lowest brightness.
    /// - Parameters:
    ///   - dim: From 0 (not at all) to 1.
    ///   - display: The display.
    func setDim(_ dim: Double, of display: CGDirectDisplayID) {
        // Shown at once.
        guard let state = change(display, { $0.dim = min(max(dim, 0), 1) }) else { return }
        // Then sent.
        sendPicture(state)
    }

    /// Changes a monitor's contrast.
    /// - Parameters:
    ///   - share: From 0 to 1.
    ///   - display: The monitor.
    func setContrast(_ share: Double, of display: CGDirectDisplayID) {
        // In its own steps.
        guard let maximum = state(of: display)?.contrast?.maximum else { return }
        // Rounded.
        let value = Int((min(max(share, 0), 1) * Double(maximum)).rounded())
        // Shown at once.
        _ = change(display) { $0.contrast = MonitorLevel(current: value, maximum: maximum) }
        // Then sent.
        send(value, for: .contrast, on: display)
    }

    /// Switches a monitor to another input. This Mac's picture may go away.
    /// - Parameters:
    ///   - input: The input.
    ///   - display: The monitor.
    func setInput(_ input: MonitorInput, of display: CGDirectDisplayID) {
        // Shown at once.
        _ = change(display) { $0.input = input.rawValue }
        // Then sent.
        send(input.rawValue, for: .input, on: display)
    }

    /// Changes a monitor's white point.
    /// - Parameters:
    ///   - temperature: The white point.
    ///   - display: The monitor.
    func setTemperature(_ temperature: ColorTemperature, of display: CGDirectDisplayID) {
        // Shown at once.
        _ = change(display) { $0.colorPreset = temperature.rawValue }
        // Then sent.
        send(temperature.rawValue, for: .colorPreset, on: display)
    }

    /// Changes how often a display draws a new picture, keeping its resolution.
    /// - Parameters:
    ///   - rate: The refresh rate.
    ///   - display: The display.
    /// - Returns: Whether macOS took it.
    func setRate(_ rate: Double, of display: CGDirectDisplayID) async -> Bool {
        // Asked.
        guard await hardware.modes.setRate(rate, of: display) else { return false }
        // Shown.
        _ = change(display) { $0.rate = rate }
        // Taken.
        return true
    }

    /// Changes the brightness of every monitor macOS's keys don't reach by one step.
    /// - Parameters:
    ///   - up: Brighter.
    ///   - fine: A quarter of a step, with ⇧⌥ held.
    /// - Returns: The first one's new brightness, or nil without such a monitor.
    func stepExternals(up: Bool, fine: Bool) -> Double? {
        // The new brightness to show.
        var shown: Double?
        // Each monitor that isn't macOS's.
        for state in displays ?? [] where !state.isBuiltIn && state.method != .system {
            // On the same grid as macOS's own steps.
            let next = Self.step(from: state.brightness, up: up, fine: fine)
            // Changed.
            setBrightness(next, of: state.id)
            // The first one.
            shown = shown ?? next
        }
        // Or none.
        return shown
    }

    /// Changes the brightness of every display by one step.
    /// - Parameter up: Brighter.
    func stepAll(up: Bool) {
        // Each display.
        for state in displays ?? [] {
            setBrightness(Self.step(from: state.brightness, up: up, fine: false), of: state.id)
        }
    }

    /// Waits until everything is sent, then takes every change to the picture back.
    func restore() async {
        // Nothing new.
        waiting = [:]
        // What's being sent now.
        await sender?.value
        // As it was.
        await hardware.gamma.restore(owner: DisplaysFeature.id.rawValue)
        // Nothing is known any more.
        (displays, isStale) = (nil, true)
        // So there's nothing to follow either.
        followSystemDisplays()
    }

    /// The next brightness on a grid of 16 steps, or 64 fine ones.
    /// - Parameters:
    ///   - level: The brightness now.
    ///   - up: Brighter.
    ///   - fine: Fine steps.
    static func step(from level: Double, up: Bool, fine: Bool) -> Double {
        // Steps from dark to bright.
        let count = fine ? 64.0 : 16.0
        // Where it is, with a little room for rounding.
        let position = level * count
        // The next line above or below.
        let next = up ? (position + 0.01).rounded(.down) + 1 : (position - 0.01).rounded(.up) - 1
        // Within range.
        return min(max(next, 0), count) / count
    }

    /// A display as it's shown now.
    /// - Parameter display: The display.
    func state(of display: CGDirectDisplayID) -> DisplayState? {
        // If it's there.
        displays?.first { $0.id == display }
    }

    /// Changes what's shown for a display.
    /// - Parameters:
    ///   - display: The display.
    ///   - change: The change.
    /// - Returns: The display afterwards, or nil when it's gone.
    private func change(_ display: CGDirectDisplayID, _ change: (inout DisplayState) -> Void) -> DisplayState? {
        // Still there.
        guard let index = displays?.firstIndex(where: { $0.id == display }), var state = displays?[index] else {
            return nil
        }
        // Changed.
        change(&state)
        // Newer than any reading under way.
        changes += 1
        // Shown.
        displays?[index] = state
        // The new one.
        return state
    }

    /// Sends a monitor's setting.
    /// - Parameters:
    ///   - value: The value.
    ///   - setting: The setting.
    ///   - display: The monitor.
    private func send(_ value: Int, for setting: MonitorSetting, on display: CGDirectDisplayID) {
        // The newest wins.
        send(Change(display: display, kind: .setting(setting))) {
            // Over the cable.
            await $0.monitors.set(value, for: setting, on: display)
        }
    }

    /// Sends a display's picture.
    /// - Parameter state: The display.
    private func sendPicture(_ state: DisplayState) {
        // The newest wins.
        send(Change(display: state.id, kind: .picture)) { await $0.applyPicture(state) }
    }

    /// Queues a change, replacing an older one of the same kind.
    /// - Parameters:
    ///   - change: What changes.
    ///   - work: Sends it.
    private func send(_ change: Change, _ work: @escaping @Sendable (DisplayHardware) async -> Void) {
        // The newest wins.
        waiting[change] = work
        // Somebody is sending already.
        guard sender == nil else { return }
        // Until nothing waits.
        sender = Task { @MainActor [weak self] in
            // One after another.
            while let self, let next = self.waiting.first {
                // Taken.
                (self.waiting[next.key], self.sending) = (nil, next.key)
                // Sent.
                await next.value(self.hardware)
                // Arrived.
                self.sending = nil
            }
            // Done.
            self?.sender = nil
        }
    }
}
