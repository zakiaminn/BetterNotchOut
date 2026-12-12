// CoreGraphics provides display IDs.
import CoreGraphics
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the settings' names.
import SystemBridge

/// The displays, and changes on their way to them.
///
/// Changes show at once and reach the display in the background, the newest one only: a monitor
/// takes a twentieth of a second per message, far longer than a slider waits.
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

    /// Creates the model.
    /// - Parameters:
    ///   - hardware: Reads and changes displays.
    ///   - names: The displays' names.
    init(hardware: DisplayHardware, names: @escaping @MainActor () -> [CGDirectDisplayID: String]) {
        // Kept.
        self.hardware = hardware
        // Kept.
        self.names = names
    }

    /// Reads every display. A change made meanwhile wins over what was read.
    func load() async {
        // As of now.
        let before = changes
        // From what's known.
        let read = await hardware.read(names: names(), known: displays ?? [])
        // Closed, or something changed meanwhile: the next look gets it.
        guard !Task.isCancelled, waiting.isEmpty, changes == before else { return }
        // Only real changes reach the views.
        if displays != read { displays = read }
        // Fresh.
        isStale = false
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
                self.waiting[next.key] = nil
                // Sent.
                await next.value(self.hardware)
            }
            // Done.
            self?.sender = nil
        }
    }
}
