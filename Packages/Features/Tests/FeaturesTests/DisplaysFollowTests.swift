// AppKit provides a window that is never shown.
import AppKit
// CoreGraphics provides display IDs.
import CoreGraphics
// NotchKit provides keys and permissions.
import NotchKit
// SwiftUI draws the tab.
import SwiftUI
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import Displays

/// The brightness slider follows whatever changes the brightness (#69), with displays held in memory: nothing on this
/// Mac is read or changed. `rig.system.setBrightness` stands for the keys, Control Center and everybody else.
@MainActor
struct DisplaysFollowTests {
    /// The Mac's own screen.
    nonisolated static let builtIn = DisplaysTests.builtIn
    /// A monitor that answers.
    nonisolated static let monitor = DisplaysTests.monitor
    /// So long that it never happens in a test.
    nonisolated static let never = Duration.seconds(3600)

    /// Three displays, a model and open tabs.
    @MainActor final class Rig {
        /// macOS's own.
        let system: MemoryDisplayBrightness
        /// The monitor that answers.
        let monitors: MemoryMonitors
        /// The displays.
        let model: DisplaysModel
        /// The open tabs.
        private var tabs: [Task<Void, Never>] = []

        /// Creates them.
        /// - Parameters:
        ///   - messages: Whether macOS tells of changes.
        ///   - pace: How often the brightness is looked at.
        ///   - wrap: Puts something between the model and macOS's displays or the monitors.
        init(
            messages: MemoryDisplayBrightness.Messages, pace: BrightnessPace,
            wrap: (DisplayHardware) -> DisplayHardware = { $0 }
        ) {
            // The usual three.
            let base = DisplaysTests.Rig()
            // With this kind of messages.
            system = MemoryDisplayBrightness(levels: [DisplaysFollowTests.builtIn: 0.5], messages: messages)
            // The monitors.
            monitors = base.monitors
            // All of it.
            var hardware = base.hardware
            // With the Mac's own screen from here.
            hardware.system = system
            // Nobody has looked yet.
            model = DisplaysModel(hardware: wrap(hardware), pace: pace) { [:] }
        }

        /// Opens the tab, as SwiftUI does.
        /// - Returns: The tab.
        @discardableResult func open() -> Task<Void, Never> {
            // Until it's closed.
            let tab = Task { await model.follow() }
            // Closed at the end.
            tabs.append(tab)
            // This one.
            return tab
        }

        /// Closes every tab.
        func close() {
            // Each one.
            for tab in tabs { tab.cancel() }
        }

        /// What the slider shows.
        var shown: Double? { model.state(of: DisplaysFollowTests.builtIn)?.brightness }
    }

    /// Only for waiting.
    private let harness = FeatureHarness(DisplaysFeature.id)

    /// Waits until the slider shows something.
    /// - Parameters:
    ///   - level: What it should show.
    ///   - rig: Whose slider.
    private func shows(_ level: Double, _ rig: Rig) async -> Bool {
        // Close enough: macOS counts in 32 bits.
        await harness.eventually { rig.shown.map { abs($0 - level) < 0.0001 } ?? false }
    }

    /// macOS's message alone moves the slider: here nobody looks by the clock.
    @Test func followsMessages() async {
        // Told of each change.
        let rig = Rig(messages: .working, pace: BrightnessPace(usual: Self.never, told: Self.never, moving: Self.never))
        // Closed at the end.
        defer { rig.close() }
        // Open.
        rig.open()
        // Listening.
        #expect(await harness.eventually { await rig.system.listeners.count == 1 })
        // The keys, one step after the other.
        for step in 9...16 {
            // A sixteenth more.
            await rig.system.setBrightness(Float(step) / 16, of: Self.builtIn)
            // Shown.
            #expect(await shows(Double(step) / 16, rig))
        }
        // It's known for the log.
        #expect(rig.model.tellsChanges == true)
    }

    /// Without the message, or when it never comes, the slider follows all the same.
    @Test(arguments: [MemoryDisplayBrightness.Messages.missing, .silent])
    func followsWithoutMessages(messages: MemoryDisplayBrightness.Messages) async {
        // Looks a hundred times a second here, and each change is one of its own.
        let pace = BrightnessPace(usual: .milliseconds(10), told: Self.never, moving: .milliseconds(10), glide: .zero)
        // With that.
        let rig = Rig(messages: messages, pace: pace)
        // Closed at the end.
        defer { rig.close() }
        // Open.
        rig.open()
        // Up and down.
        for level in [0.25, 0.75, 0, 1] {
            // By somebody else.
            await rig.system.setBrightness(Float(level), of: Self.builtIn)
            // Shown.
            #expect(await shows(level, rig))
        }
        // It's known for the log.
        #expect(await harness.eventually { rig.model.tellsChanges == false })
    }

    /// Once macOS's message has come, looks are rare. If it stops coming, they're often again.
    @Test func looksOftenAgainWhenMessagesStop() async throws {
        // The rare look is far slower than the usual one.
        let pace = BrightnessPace(
            usual: .milliseconds(20), told: .seconds(3), moving: .milliseconds(5), glide: .milliseconds(20))
        // Told of each change at first.
        let rig = Rig(messages: .working, pace: pace)
        // Closed at the end.
        defer { rig.close() }
        // Open.
        rig.open()
        // Looking often, because nothing was told yet.
        #expect(await harness.eventually { await rig.system.readings > 5 })
        // Told.
        await rig.system.setBrightness(0.6, of: Self.builtIn)
        // Shown.
        #expect(await shows(0.6, rig))
        // The change is over.
        try await Task.sleep(for: .milliseconds(200))
        // So many looks.
        let before = await rig.system.readings
        // Time for 25 of the usual ones.
        try await Task.sleep(for: .milliseconds(500))
        // At most a rare one.
        #expect(await rig.system.readings <= before + 1)
        // The message stops coming, without a word.
        await rig.system.setMessages(.silent)
        // Something changes.
        await rig.system.setBrightness(0.7, of: Self.builtIn)
        // Found all the same, by a rare look.
        #expect(await shows(0.7, rig))
        // So many looks.
        let found = await rig.system.readings
        // Often again: that many rare ones would take three minutes.
        #expect(await harness.eventually { await rig.system.readings >= found + 60 })
    }

    /// What changed while the tab was closed says nothing about macOS's message, because nobody listened.
    @Test func changesWhileClosedDontCount() async {
        // The slider is right as soon as the first look is over.
        let rig = Rig(messages: .working, pace: BrightnessPace(usual: Self.never, told: Self.never, moving: Self.never))
        // Closed at the end.
        defer { rig.close() }
        // Known from last time.
        await rig.model.load()
        // Closed, and the keys are pressed.
        await rig.system.setBrightness(0.2, of: Self.builtIn)
        // Opened again.
        rig.open()
        // Shown.
        #expect(await shows(0.2, rig))
        // Listening.
        #expect(await harness.eventually { await rig.system.listeners.count == 1 })
        // Nobody can know yet.
        #expect(rig.model.tellsChanges == nil)
    }

    /// The knob stays where it's held, and for a moment after it's let go. Then it follows again.
    @Test func sliderWins() async throws {
        // Looks all the time, and rests for a while.
        let rig = Rig(
            messages: .working, pace: BrightnessPace(usual: .milliseconds(2), told: .milliseconds(2), rest: .seconds(1))
        )
        // Closed at the end.
        defer { rig.close() }
        // Open.
        rig.open()
        // Listening.
        #expect(await harness.eventually { await rig.system.listeners.count == 1 })
        // Grabbed.
        rig.model.setHeld(true, of: Self.builtIn)
        // Pulled.
        rig.model.setBrightness(0.8, of: Self.builtIn)
        // Arrived.
        #expect(await harness.eventually { await rig.system.levels[Self.builtIn] == 0.8 })
        // The light sensor doesn't care, and macOS tells of it.
        await rig.system.setBrightness(0.3, of: Self.builtIn)
        // Longer than the rest, with many looks in it.
        try await Task.sleep(for: .milliseconds(1200))
        // Still held.
        #expect(rig.shown == 0.8)
        // Let go.
        rig.model.setHeld(false, of: Self.builtIn)
        // Not right after either.
        try await Task.sleep(for: .milliseconds(20))
        // Unless this Mac was so busy that the rest is over.
        #expect(rig.shown == 0.8 || rig.shown.map { abs($0 - 0.3) < 0.0001 } == true)
        // But in the end.
        #expect(await shows(0.3, rig))
    }

    /// A reading that was on its way when the slider moved is too old, also with nobody holding the knob: VoiceOver and
    /// commands don't.
    @Test func olderReadingLoses() async {
        // Answers only when it's allowed to.
        let gate = Gate()
        // Rests forever.
        let rig = Rig(messages: .working, pace: BrightnessPace(usual: Self.never, moving: Self.never, rest: Self.never))
        {
            // The same displays.
            var hardware = $0
            // Slower.
            hardware.system = GatedBrightness(base: $0.system, gate: gate)
            // Ready.
            return hardware
        }
        // Closed at the end.
        defer { rig.close() }
        // Open.
        rig.open()
        // Listening, and the first looks are over.
        #expect(await harness.eventually { await rig.system.listeners.count == 1 && rig.shown == 0.5 })
        // Nobody gets an answer now.
        await gate.shut()
        // The keys: macOS tells, and the reading starts.
        await rig.system.setBrightness(0.4, of: Self.builtIn)
        // It has the 0.4 and waits.
        #expect(await harness.eventually { await gate.waiting == 1 })
        // The slider.
        rig.model.setBrightness(0.9, of: Self.builtIn)
        // Now the answer comes.
        await gate.open()
        // And the change arrives.
        #expect(await harness.eventually { await rig.system.levels[Self.builtIn] == 0.9 })
        // Everything that was waiting has run.
        for _ in 0..<100 { await Task.yield() }
        // The slider's.
        #expect(rig.shown == 0.9)
    }

    /// The Mac's own screen doesn't wait for a slow monitor, and the monitor's late answer doesn't undo what changed.
    @Test func slowMonitorsHoldNothingUp() async {
        // Answers only when it's allowed to.
        let gate = Gate()
        // Only the message counts.
        let rig = Rig(messages: .working, pace: BrightnessPace(usual: Self.never, told: Self.never, moving: Self.never))
        {
            // The same displays.
            var hardware = $0
            // Slower.
            hardware.monitors = GatedMonitors(base: $0.monitors, gate: gate)
            // Ready.
            return hardware
        }
        // Closed at the end.
        defer { rig.close() }
        // Known from last time.
        await rig.model.load()
        // The monitor takes its time.
        await gate.shut()
        // Somebody turned its contrast down.
        await rig.monitors.set(20, for: .contrast, on: Self.monitor)
        // Open.
        rig.open()
        // The Mac's screen was read, and now everybody waits for the monitor.
        #expect(await harness.eventually { await gate.waiting == 1 })
        // Listening already.
        #expect(await harness.eventually { await rig.system.listeners.count == 1 })
        // The keys.
        await rig.system.setBrightness(0.7, of: Self.builtIn)
        // Shown, without the monitor.
        #expect(await shows(0.7, rig))
        // The monitor answers.
        await gate.open()
        // What it says is shown.
        #expect(await harness.eventually { rig.model.state(of: Self.monitor)?.contrast?.current == 20 })
        // And the Mac's screen stays.
        #expect(await shows(0.7, rig))
    }

    /// Monitors are asked when the tab opens and never again, whatever happens to the Mac's own screen.
    @Test func monitorsAreAskedOnce() async {
        // Looks all the time.
        let rig = Rig(messages: .silent, pace: BrightnessPace(usual: .milliseconds(2)))
        // Closed at the end.
        defer { rig.close() }
        // Just reading, as before.
        await rig.model.load()
        // So many questions.
        let once = await rig.monitors.questions
        // Some at least.
        #expect(once > 0)
        // Open.
        rig.open()
        // As many again.
        #expect(await harness.eventually { await rig.monitors.questions == 2 * once })
        // Changes from outside.
        for level in [0.2, 0.9] {
            // By somebody else.
            await rig.system.setBrightness(Float(level), of: Self.builtIn)
            // Shown.
            #expect(await shows(level, rig))
        }
        // The app's own change to the monitor shows without asking it.
        #expect(rig.model.stepExternals(up: true, fine: false) == 0.5625)
        // At once.
        #expect(rig.model.state(of: Self.monitor)?.brightness == 0.5625)
        // And reaches it.
        #expect(
            await harness.eventually { await rig.monitors.settings[Self.monitor]?[.brightness]?.current == 28 })
        // Still as many.
        #expect(await rig.monitors.questions == 2 * once)
    }

    /// The brightness keys move a monitor's slider in an open tab.
    @Test func keysMoveMonitorSlider() async throws {
        // Three displays.
        let rig = DisplaysTests.Rig()
        // Allowed to listen for keys.
        let permissions = TestPermissions(granted: [.inputMonitoring])
        // Services with that.
        let harness = FeatureHarness(
            DisplaysFeature.id, permissions: await permissions.center(knowing: [.inputMonitoring]))
        // Wanted.
        harness.settings[DisplaysSettings.keysDriveExternals] = true
        // Keys from the test.
        let tap = EventTapCenter.detached()
        // The feature.
        let feature = DisplaysFeature(context: harness.context, hardware: rig.hardware, tapCenter: tap) { [:] }
        // Started.
        try await feature.start()
        // The tab.
        let tab = Task { await feature.model.follow() }
        // Read.
        #expect(await harness.eventually { feature.model.state(of: Self.monitor)?.brightness == 0.5 })
        // So many questions.
        let questions = await rig.monitors.questions
        // Brighter.
        tap.deliver(SystemKeyPress(key: .brightnessUp).tapEvent)
        // The slider followed.
        #expect(await harness.eventually { feature.model.state(of: Self.monitor)?.brightness == 0.5625 })
        // Without asking.
        #expect(await rig.monitors.questions == questions)
        // Turned off with the tab still open.
        await feature.stop()
        // Nobody listens.
        #expect(await harness.eventually { await rig.system.listeners.isEmpty })
        // Closed.
        tab.cancel()
    }

    /// Two open islands listen and look once, the last one to close ends it, and the next one starts again.
    @Test func followsOnceForAllIslands() async throws {
        // Told of each change, with no look by the clock.
        let rig = Rig(messages: .working, pace: BrightnessPace(usual: Self.never, told: Self.never, moving: Self.never))
        // On one display.
        let first = rig.open()
        // And on the other.
        let second = rig.open()
        // Each one reads all displays, as before, and one of them looks once more after it started to listen.
        #expect(await harness.eventually { await rig.system.readings == 3 })
        // Listening once.
        #expect(await rig.system.registrations == 1)
        // The keys.
        await rig.system.setBrightness(0.6, of: Self.builtIn)
        // Shown.
        #expect(await shows(0.6, rig))
        // One look for both.
        #expect(await rig.system.readings == 4)
        // One closes.
        first.cancel()
        // Really.
        await first.value
        // The other one still follows.
        await rig.system.setBrightness(0.7, of: Self.builtIn)
        // Shown.
        #expect(await shows(0.7, rig))
        // By the same listener.
        #expect(await rig.system.registrations == 1)
        // The last one closes.
        second.cancel()
        // Really.
        await second.value
        // Nobody listens.
        #expect(await harness.eventually { await rig.system.listeners.isEmpty })
        // Opened again.
        rig.open()
        // Listening again.
        #expect(await harness.eventually { await rig.system.registrations == 2 })
        // Closed.
        rig.close()
    }

    /// Nothing runs while the tab is closed: nobody listens and nobody looks.
    @Test func stopsWhenClosed() async throws {
        // Looks all the time, and closes once while macOS's message works and once while it doesn't.
        for messages in [MemoryDisplayBrightness.Messages.silent, .working] {
            // All the time.
            let pace = BrightnessPace(usual: .milliseconds(1), told: .milliseconds(1), moving: .milliseconds(1))
            // Its displays.
            let rig = Rig(messages: messages, pace: pace)
            // Open.
            let tab = rig.open()
            // It looks.
            #expect(await harness.eventually { await rig.system.readings > 10 })
            // Closed.
            tab.cancel()
            // Nobody listens.
            #expect(await harness.eventually { await rig.system.listeners.isEmpty })
            // A look may have been on its way.
            try await Task.sleep(for: .milliseconds(50))
            // From here on.
            let readings = await rig.system.readings
            // Something changes.
            await rig.system.setBrightness(0.1, of: Self.builtIn)
            // Time for a hundred looks.
            try await Task.sleep(for: .milliseconds(100))
            // There were none.
            #expect(await rig.system.readings == readings)
            // And the model knows nothing of it.
            #expect(rig.shown == 0.5)
        }
    }

    /// With only other makers' monitors there's nothing to follow.
    @Test func followsNothingWithoutSystemDisplays() async throws {
        // Looks all the time.
        let rig = Rig(messages: .working, pace: BrightnessPace(usual: .milliseconds(1))) {
            // The same monitors.
            var hardware = $0
            // macOS controls none of them.
            hardware.system = MemoryDisplayBrightness(levels: [:])
            // Ready.
            return hardware
        }
        // Closed at the end.
        defer { rig.close() }
        // Open.
        rig.open()
        // Read.
        #expect(await harness.eventually { rig.model.displays?.count == 3 })
        // Time for many looks.
        try await Task.sleep(for: .milliseconds(50))
        // Nobody was asked again.
        let system = try #require(rig.model.hardware.system as? MemoryDisplayBrightness)
        // For its brightness.
        #expect(await system.readings == 0)
        // Nor listened to.
        #expect(await system.registrations == 0)
    }

    /// In the real tab, in a window that never comes on screen: the slider's knob moves, and closing the tab ends it.
    @Test func knobMoves() async throws {
        // Told of each change.
        let rig = Rig(messages: .working, pace: BrightnessPace())
        // Never shown.
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 440, height: 400), styleMask: [.titled], backing: .buffered,
            defer: false)
        // The test's to release.
        window.isReleasedWhenClosed = false
        // The tab.
        window.contentView = NSHostingView(
            rootView: DisplaysTab(model: rig.model) { _, _ in }.frame(width: 440, height: 400))
        /// The first slider's value: the Mac's brightness.
        func knob() -> Double? {
            // Drawn as it is now.
            window.contentView?.layoutSubtreeIfNeeded()
            // From the top down.
            var views = [window.contentView].compactMap { $0 }
            // Until there's one.
            while let view = views.first {
                // Found.
                if let slider = view as? NSSlider { return slider.doubleValue }
                // Then what's in it, before what comes after it.
                views.replaceSubrange(0..<1, with: view.subviews)
            }
            // Not there yet.
            return nil
        }
        // SwiftUI opened it by itself.
        #expect(await harness.eventually { await rig.system.listeners.count == 1 })
        // Where macOS has it.
        #expect(await harness.eventually { knob() == 0.5 })
        // The keys.
        await rig.system.setBrightness(0.75, of: Self.builtIn)
        // The knob moved.
        #expect(await harness.eventually { knob() == 0.75 })
        // The tab closes.
        window.contentView = nil
        // The window too.
        window.close()
        // Nobody listens.
        #expect(await harness.eventually { await rig.system.listeners.isEmpty })
    }
}

/// Holds answers back until the test lets them through.
private actor Gate {
    /// Whether answers wait.
    private var isShut = false
    /// The ones that do.
    private var waiters: [CheckedContinuation<Void, Never>] = []
    /// How many.
    var waiting: Int { waiters.count }

    /// Answers wait from now on.
    func shut() {
        // Shut.
        isShut = true
    }

    /// Lets everything through.
    func open() {
        // Open.
        isShut = false
        // Each one.
        for waiter in waiters { waiter.resume() }
        // None left.
        waiters = []
    }

    /// Waits while it's shut.
    func pass() async {
        // Open.
        guard isShut else { return }
        // Until it is.
        await withCheckedContinuation { waiters.append($0) }
    }
}

/// macOS's displays, whose answers can be held back.
private struct GatedBrightness: DisplayBrightnessControlling {
    /// The displays.
    let base: any DisplayBrightnessControlling
    /// Holds the answers.
    let gate: Gate

    /// As the displays.
    func availability() async -> BridgeAvailability { await base.availability() }
    /// As the displays.
    func canChange(_ display: CGDirectDisplayID) async -> Bool { await base.canChange(display) }
    /// As the displays.
    func setBrightness(_ value: Float, of display: CGDirectDisplayID) async -> Bool {
        // Not held back.
        await base.setBrightness(value, of: display)
    }
    /// As the displays.
    func observe(
        _ displays: [CGDirectDisplayID], handler: @escaping @Sendable () -> Void
    ) async -> DisplayBrightnessObservation? {
        // Not held back.
        await base.observe(displays, handler: handler)
    }

    /// Reads at once and answers late.
    func brightness(of display: CGDirectDisplayID) async -> Float? {
        // As it is now.
        let level = await base.brightness(of: display)
        // Later.
        await gate.pass()
        // As it was.
        return level
    }
}

/// Monitors whose answers can be held back.
private struct GatedMonitors: MonitorControlling {
    /// The monitors.
    let base: any MonitorControlling
    /// Holds the answers.
    let gate: Gate

    /// As the monitors.
    func availability() async -> BridgeAvailability { await base.availability() }
    /// As the monitors.
    func set(_ value: Int, for setting: MonitorSetting, on display: CGDirectDisplayID) async -> Bool {
        // Not held back.
        await base.set(value, for: setting, on: display)
    }
    /// As the monitors.
    func displaysChanged() async { await base.displaysChanged() }

    /// Answers late.
    func level(of setting: MonitorSetting, on display: CGDirectDisplayID) async -> MonitorLevel? {
        // Later.
        await gate.pass()
        // As it is then.
        return await base.level(of: setting, on: display)
    }
}
