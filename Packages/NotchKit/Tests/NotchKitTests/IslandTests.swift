// CoreGraphics provides CGRect.
import CoreGraphics
// Foundation provides TimeInterval.
import Foundation
// NotchUI provides the motion system.
import NotchUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// A scheduler that only runs actions when a test fires them.
@MainActor
final class ManualScheduler: IslandScheduler {
    /// One scheduled action.
    final class Item: ScheduledWork {
        /// Seconds it was scheduled for.
        let delay: TimeInterval
        /// The action.
        let action: @MainActor () -> Void
        /// Set by cancel().
        var isCancelled = false
        /// Set once fired.
        var hasFired = false

        /// Creates an item.
        init(delay: TimeInterval, action: @escaping @MainActor () -> Void) {
            // Store the delay.
            self.delay = delay
            // Store the action.
            self.action = action
        }

        /// Marks it cancelled.
        func cancel() {
            // Cancelled items never fire.
            isCancelled = true
        }
    }

    /// Everything ever scheduled.
    private(set) var items: [Item] = []

    /// Records the action without running it.
    func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ScheduledWork {
        // Build the item.
        let item = Item(delay: delay, action: action)
        // Remember it.
        items.append(item)
        // Hand it back.
        return item
    }

    /// Delays of the actions still waiting, excluding the settle fallback.
    var pendingDelays: [TimeInterval] {
        // Waiting items other than the fallback settle.
        items.filter { !$0.isCancelled && !$0.hasFired && $0.delay != IslandController.settleFallbackDelay }
            .map(\.delay)
    }

    /// Fires the oldest waiting action with this delay.
    /// - Parameter delay: The delay it was scheduled with.
    func fire(_ delay: TimeInterval) {
        // Find it.
        guard let item = items.first(where: { !$0.isCancelled && !$0.hasFired && $0.delay == delay }) else {
            // The test expected a timer that isn't there.
            Issue.record("no pending action scheduled after \(delay) s")
            // Nothing to run.
            return
        }
        // Mark it fired.
        item.hasFired = true
        // Run it.
        item.action()
    }
}

/// An input monitor the tests drive by hand.
@MainActor
final class FakeInputMonitor: IslandInputMonitoring {
    /// Whether start() was called without a matching stop().
    private(set) var isRunning = false
    /// The handlers while running.
    private(set) var handlers: IslandInputHandlers?

    /// Records the handlers.
    /// - Parameter handlers: What to call for each input.
    func start(_ handlers: IslandInputHandlers) {
        // Running now.
        isRunning = true
        // With all keys.
        released = []
        // Keep the handlers.
        self.handlers = handlers
    }

    /// Drops the handlers.
    func stop() {
        // Not running.
        isRunning = false
        // Forget the handlers.
        handlers = nil
    }

    /// What was given back since the last start.
    private(set) var released: Set<String> = []

    /// Records that the arrows were given back.
    func releaseArrows() {
        // Only these.
        released.insert("arrows")
    }

    /// Records that all keys were given back.
    func releaseKeys() {
        // Esc, ⌘K and the arrows.
        released.insert("keys")
    }

    /// Whether the tab keys (⌘1–9, arrows) are registered.
    var tabKeysActive: Bool {
        // Both come together.
        handlers?.onTabNumber != nil && handlers?.onArrow != nil
    }

    /// Simulates pressing Esc.
    func pressEscape() {
        // Only delivered while running, like the real hotkey.
        handlers?.onEscape()
    }

    /// Simulates clicking in another app.
    func clickOutside() {
        // Only delivered while running, like the real monitor.
        handlers?.onClickOutside()
    }

    /// Simulates ⌘ and a number key.
    /// - Parameter number: 1…9.
    func pressTabNumber(_ number: Int) {
        // Only delivered while registered.
        handlers?.onTabNumber?(number)
    }

    /// Simulates ← (-1) or → (+1).
    /// - Parameter offset: The direction.
    func pressArrow(_ offset: Int) {
        // Only delivered while registered.
        handlers?.onArrow?(offset)
    }
}

/// A frame source that delivers 120 Hz frames when a test steps it.
@MainActor
final class SteppedFrames: FrameSource {
    /// The fake clock, in seconds.
    var now: TimeInterval = 50
    /// The callback while started.
    private var tick: (@MainActor (TimeInterval) -> Void)?

    /// Remembers the callback.
    func start(_ tick: @escaping @MainActor (TimeInterval) -> Void) {
        // Keep it.
        self.tick = tick
    }

    /// Forgets the callback.
    func stop() {
        // Nothing fires any more.
        tick = nil
    }

    /// Whether frames are being requested.
    var isRunning: Bool {
        // A stored callback means started.
        tick != nil
    }

    /// Delivers frames until nobody asks for more, up to a limit.
    /// - Parameter limit: The most frames to deliver.
    /// - Returns: How many frames were delivered.
    @discardableResult func run(limit: Int = 600) -> Int {
        // Frames delivered so far.
        var count = 0
        // Step while someone listens.
        while let tick, count < limit {
            // One refresh later.
            now += 1.0 / 120
            // Deliver it.
            tick(now)
            // Count it.
            count += 1
        }
        // Report.
        return count
    }
}

/// Everything one island test needs.
@MainActor
struct IslandFixture {
    /// Settings over a private suite.
    let settings: SettingsStore
    /// The manual clock.
    let scheduler = ManualScheduler()
    /// The fake input.
    let input = FakeInputMonitor()
    /// The island under test.
    let island: IslandController

    /// Builds a shown (closed) island on a MacBook-like display.
    /// - Parameter displayID: The display's number.
    init(displayID: DisplayID = 1) throws {
        // A private settings suite with every default.
        settings = SettingsStore(defaults: try makeTestDefaults())
        // The 14" MacBook Pro notch.
        let geometry = NotchGeometry(
            screenFrame: CGRect(x: 0, y: 0, width: 1800, height: 1169),
            notchRect: CGRect(x: 790, y: 1131, width: 220, height: 38), hasHardwareNotch: true)
        // The island under test.
        island = IslandController(
            displayID: displayID, layout: IslandLayout(geometry: geometry), settings: settings,
            motion: MotionSystem(readSystemReduceMotion: { false }), scheduler: scheduler, input: input)
        // Nothing hides it, so it comes on screen closed.
        island.setHideReasons([])
    }
}

/// Tests for the transition table and the island's triggers.
@MainActor
@Suite("Island state machine")
struct IslandTests {
    /// Spot-checks of the pure transition table.
    @Test func transitionTable() {
        // Hidden only answers to show.
        #expect(IslandStateMachine.next(from: .hidden, on: .click, pointerInside: false) == nil)
        // Show brings it back closed.
        #expect(IslandStateMachine.next(from: .hidden, on: .show, pointerInside: false) == .closed)
        // Hover peeks.
        #expect(IslandStateMachine.next(from: .closed, on: .pointerEntered, pointerInside: true) == .peek)
        // Clicking a closed island opens it.
        #expect(IslandStateMachine.next(from: .closed, on: .click, pointerInside: true) == .open)
        // Leaving a peek closes it.
        #expect(IslandStateMachine.next(from: .peek, on: .pointerExited, pointerInside: false) == .closed)
        // The exit timer is ignored if the pointer came back.
        #expect(IslandStateMachine.next(from: .open, on: .exitDelayElapsed, pointerInside: true) == nil)
        // Esc closes an open island.
        #expect(IslandStateMachine.next(from: .open, on: .escape, pointerInside: false) == .closed)
        // Hide works from any visible state.
        #expect(IslandStateMachine.next(from: .open, on: .hide, pointerInside: false) == .hidden)
    }

    /// Hovering peeks, then opens after the hover delay and installs the monitors.
    @Test func hoverOpensAfterDelay() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // The pointer arrives.
        fixture.island.pointerMoved(inside: true)
        // It peeks.
        #expect(fixture.island.state == .peek)
        // The 0.25 s hover countdown is pending.
        #expect(fixture.scheduler.pendingDelays == [0.25])
        // Time passes.
        fixture.scheduler.fire(0.25)
        // It opens.
        #expect(fixture.island.state == .open)
        // Esc and click-outside are watched.
        #expect(fixture.input.isRunning)
        // The pointer is inside, so no idle countdown runs.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
    }

    /// A terminal has every key while it's used, and nothing closes the island meanwhile.
    @Test func terminalTakesAllKeys() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // One of two tabs wants all keys.
        fixture.island.tabTakesAllKeys = { $0 == "terminal" }
        // Opened there by a shortcut, with the pointer elsewhere.
        fixture.island.openTab("terminal")
        // The island's own keys work, and it closes by itself.
        #expect(fixture.input.released.isEmpty && !fixture.scheduler.pendingDelays.isEmpty)
        // A click into the terminal.
        fixture.island.typingBegan()
        // All keys are the terminal's, and nothing counts down.
        #expect(fixture.input.released.contains("keys") && fixture.scheduler.pendingDelays.isEmpty)
        // Typing and moving the pointer change nothing about that.
        fixture.island.keyPressed()
        // In.
        fixture.island.pointerMoved(inside: true)
        // And out.
        fixture.island.pointerMoved(inside: false)
        // Still open, without a countdown.
        #expect(fixture.island.state == .open && fixture.scheduler.pendingDelays.isEmpty)
        // Another tab with a text field.
        fixture.island.selectTab("notes")
        // Esc works again; the arrows stay with the text field.
        #expect(fixture.input.isRunning && fixture.input.released == ["arrows"])
        // Back.
        fixture.island.selectTab("terminal")
        // All keys again.
        #expect(fixture.input.released.contains("keys"))
        // The keyboard goes to another app.
        fixture.island.typingEnded()
        // The island's own keys work, and it closes by itself again.
        #expect(fixture.input.released.isEmpty && !fixture.scheduler.pendingDelays.isEmpty)
        // Esc.
        fixture.input.handlers?.onEscape()
        // Closed, and nobody watches any more.
        #expect(fixture.island.state == .closed && !fixture.input.isRunning)
    }

    /// Leaving before the delay cancels the open.
    @Test func leavingEarlyCancelsHover() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Hover.
        fixture.island.pointerMoved(inside: true)
        // Leave straight away.
        fixture.island.pointerMoved(inside: false)
        // Back to closed.
        #expect(fixture.island.state == .closed)
        // The hover countdown was cancelled.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
    }

    /// Leaving the open island closes it after the exit delay, unless the pointer comes back.
    @Test func pointerExitClosesAfterDelay() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open it by hovering.
        fixture.island.pointerMoved(inside: true)
        // Let the hover delay pass.
        fixture.scheduler.fire(0.25)
        // Leave.
        fixture.island.pointerMoved(inside: false)
        // The exit (0.35 s) and idle (8 s) countdowns are pending.
        #expect(fixture.scheduler.pendingDelays.sorted() == [0.35, 8])
        // Come back before the exit delay.
        fixture.island.pointerMoved(inside: true)
        // Both countdowns were cancelled.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // Leave again.
        fixture.island.pointerMoved(inside: false)
        // This time let the exit delay pass.
        fixture.scheduler.fire(0.35)
        // Closed.
        #expect(fixture.island.state == .closed)
        // The monitors are gone.
        #expect(fixture.input.isRunning == false)
        // And so is the idle countdown.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
    }

    /// A click opens immediately, without waiting for the hover delay.
    @Test func clickOpensImmediately() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Hover (peek) then click.
        fixture.island.pointerMoved(inside: true)
        // Click.
        fixture.island.send(.click)
        // Open right away.
        #expect(fixture.island.state == .open)
        // The hover countdown was cancelled.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
    }

    /// The pose lands on each presentation's own, and the window settles only once it has.
    @Test func poseSettlesTheWindow() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Without frames the closed pose is already in place.
        #expect(fixture.island.pose.current == IslandPose(layout: fixture.island.layout, presentation: .closed))
        // Frames stepped by hand.
        let frames = SteppedFrames()
        // Attach them.
        fixture.island.pose.frameSource = frames
        // The frames the window was settled to.
        var settled: [CGRect?] = []
        // Record each settle.
        fixture.island.onFrameDidSettle = { settled.append($0) }
        // Open.
        fixture.island.send(.click)
        // The state changes at once.
        #expect(fixture.island.state == .open)
        // But the window waits for the outline.
        #expect(settled.isEmpty)
        // Let the spring run.
        let count = frames.run()
        // It took a believable number of frames: more than a few, under two seconds.
        #expect(count > 10 && count < 240)
        // The pose landed on the open one: open outline, only the panel showing.
        #expect(fixture.island.pose.current == IslandPose(layout: fixture.island.layout, presentation: .open))
        // And the window settled once, to the open frame.
        #expect(settled == [fixture.island.layout.windowFrame(for: .open)])
    }

    /// A dismissed popup keeps showing while it fades, and is gone once the pose lands.
    @Test func popupFadesBeforeLeaving() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Frames stepped by hand.
        let frames = SteppedFrames()
        // Attach them.
        fixture.island.pose.frameSource = frames
        // A popup.
        let popup = IslandPopup(systemImage: "speaker.wave.2", title: "Volume")
        // Show it.
        fixture.island.showPopup(popup)
        // Let it land.
        frames.run()
        // It's fully shown.
        #expect(fixture.island.pose.current.popup == 1)
        // Dismiss it.
        fixture.island.dismissPopup()
        // The slot is empty at once.
        #expect(fixture.island.popup == nil)
        // But it's still drawn while it fades.
        #expect(fixture.island.shownPopup == popup)
        // Let the fade finish.
        frames.run()
        // Gone from the pose.
        #expect(fixture.island.pose.current.popup == 0)
        // And no longer drawn.
        #expect(fixture.island.shownPopup == nil)
    }

    /// The shortcut opens with the pointer elsewhere; only the idle timeout closes it then.
    @Test func shortcutOpenUsesIdleTimeout() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Press the shortcut.
        fixture.island.send(.toggle)
        // Open.
        #expect(fixture.island.state == .open)
        // Only the 8 s idle countdown runs.
        #expect(fixture.scheduler.pendingDelays == [8])
        // Time passes.
        fixture.scheduler.fire(8)
        // Closed by the idle timeout.
        #expect(fixture.island.state == .closed)
    }

    /// Typing in an island opened with the shortcut keeps it open; the countdown starts over.
    @Test func typingRestartsIdleTimeout() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // A key while closed starts nothing.
        fixture.island.keyPressed()
        // No countdown.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // Press the shortcut.
        fixture.island.send(.toggle)
        // The first countdown.
        let first = try #require(fixture.scheduler.items.last { $0.delay == 8 })
        // Type.
        fixture.island.keyPressed()
        // The first countdown no longer closes it.
        #expect(first.isCancelled)
        // A new one runs.
        #expect(fixture.scheduler.pendingDelays == [8])
        // Nothing typed for 8 s.
        fixture.scheduler.fire(8)
        // Closed.
        #expect(fixture.island.state == .closed)
    }

    /// Typing with the pointer inside, or pinned, starts no countdown.
    @Test func typingStartsNoTimeoutWithPointerInside() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open with the shortcut.
        fixture.island.send(.toggle)
        // The pointer comes in.
        fixture.island.pointerMoved(inside: true)
        // Type.
        fixture.island.keyPressed()
        // Still no countdown.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
    }

    /// The shortcut toggles: pressing it again closes.
    @Test func shortcutToggles() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open.
        fixture.island.send(.toggle)
        // Close.
        fixture.island.send(.toggle)
        // Closed.
        #expect(fixture.island.state == .closed)
        // No timers left behind.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
    }

    /// An idle timeout of 0 means the island never closes on its own.
    @Test func idleTimeoutNever() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Choose "never".
        fixture.settings[CoreSettings.idleCloseTimeout] = 0
        // Open with the shortcut.
        fixture.island.send(.toggle)
        // No countdown at all.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
    }

    /// Esc closes, and the island doesn't peek again until the pointer leaves.
    @Test func escapeClosesAndSuppressesHover() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open by hovering.
        fixture.island.pointerMoved(inside: true)
        // Let the hover delay pass.
        fixture.scheduler.fire(0.25)
        // Press Esc.
        fixture.input.pressEscape()
        // Closed.
        #expect(fixture.island.state == .closed)
        // A stray re-entry report (pointer still there) doesn't peek.
        fixture.island.send(.pointerEntered)
        // Still closed.
        #expect(fixture.island.state == .closed)
        // The pointer leaves and comes back.
        fixture.island.pointerMoved(inside: false)
        // Back on the island.
        fixture.island.pointerMoved(inside: true)
        // Now it peeks again.
        #expect(fixture.island.state == .peek)
    }

    /// Clicking elsewhere closes, unless that's switched off.
    @Test func clickOutside() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open with the shortcut.
        fixture.island.send(.toggle)
        // Click in another app.
        fixture.input.clickOutside()
        // Closed.
        #expect(fixture.island.state == .closed)
        // Switch the behavior off.
        fixture.settings[CoreSettings.closeOnClickOutside] = false
        // Open again.
        fixture.island.send(.toggle)
        // Click elsewhere.
        fixture.input.clickOutside()
        // Still open.
        #expect(fixture.island.state == .open)
    }

    /// A zero hover delay opens on entry; hover-to-open off ignores hovering.
    @Test func hoverSettings() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // No delay.
        fixture.settings[CoreSettings.hoverOpenDelay] = 0
        // Hover.
        fixture.island.pointerMoved(inside: true)
        // Opens straight away.
        #expect(fixture.island.state == .open)
        // Close it with Esc.
        fixture.input.pressEscape()
        // Leave.
        fixture.island.pointerMoved(inside: false)
        // Turn hover-to-open off.
        fixture.settings[CoreSettings.openOnHover] = false
        // Hover again.
        fixture.island.pointerMoved(inside: true)
        // Nothing happens.
        #expect(fixture.island.state == .closed)
        // A click still opens it.
        fixture.island.send(.click)
        // Open.
        #expect(fixture.island.state == .open)
    }

    /// Popups show over the closed island and leave after their duration; the panel wins over them.
    @Test func popupSlot() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Show a 2 s popup.
        fixture.island.showPopup(IslandPopup(systemImage: "bell", title: "Hello", duration: 2))
        // It's showing.
        #expect(fixture.island.presentation == .popup)
        // Opening the panel takes over.
        fixture.island.send(.toggle)
        // The panel wins.
        #expect(fixture.island.presentation == .open)
        // Close again.
        fixture.island.send(.toggle)
        // The popup is still within its time.
        #expect(fixture.island.presentation == .popup)
        // Its time runs out.
        fixture.scheduler.fire(2)
        // Gone.
        #expect(fixture.island.presentation == .closed)
    }

    /// Hiding works from the open state and removes the monitors.
    @Test func hideFromOpen() throws {
        // A fresh closed island.
        let fixture = try IslandFixture()
        // Open.
        fixture.island.send(.toggle)
        // Hide.
        fixture.island.send(.hide)
        // Hidden.
        #expect(fixture.island.state == .hidden)
        // No monitors left.
        #expect(fixture.input.isRunning == false)
    }
}
