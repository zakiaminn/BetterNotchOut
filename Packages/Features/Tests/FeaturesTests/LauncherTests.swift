// AppKit provides modifier flags.
import AppKit
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Launcher

/// The launcher: the wheel's geometry, pointing, tapping and running. Nothing is opened for real.
@MainActor
@Suite("Launcher")
struct LauncherTests {
    /// A wheel without a panel, with a pointer the test moves.
    private final class TestWheel: WheelPresenting {
        /// Where the pointer is.
        var pointer = CGPoint(x: 500, y: 500)
        /// A usual screen.
        var screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        /// Where the wheel is, while shown.
        var center: CGPoint?
        /// Whether the modifiers are held.
        var isHeld = true

        /// Whether any of the modifiers are still held.
        /// - Parameter modifiers: The modifiers.
        func isHolding(_ modifiers: NSEvent.ModifierFlags) -> Bool { isHeld }
        /// Shows the wheel.
        /// - Parameters:
        ///   - model: What's on it.
        ///   - center: Where its middle goes.
        func show(_ model: LauncherModel, at center: CGPoint) { self.center = center }
        /// Takes it away.
        func hide() { center = nil }
    }

    /// The first slot is at the top, then clockwise; the middle is none of them.
    @Test func slots() {
        // The middle.
        let center = CGPoint(x: 100, y: 100)
        // A shorthand for eight slots.
        let slot = { (dx: CGFloat, dy: CGFloat) in
            WheelGeometry.slot(at: CGPoint(x: 100 + dx, y: 100 + dy), center: center, count: 8)
        }
        // Up, up right, right, down, left, up left.
        #expect(
            [slot(0, 90), slot(60, 60), slot(90, 0), slot(0, -90), slot(-90, 0), slot(-60, 60)] == [0, 1, 2, 4, 6, 7])
        // A little left of up is still up.
        #expect(slot(-20, 90) == 0)
        // A long flick counts; the middle doesn't.
        #expect(slot(2000, 0) == 2 && slot(10, 10) == nil)
        // Nothing to point at.
        #expect(WheelGeometry.slot(at: .zero, center: center, count: 0) == nil)
        // The icon is drawn where it's pointed at: slot 2 of 8 to the right.
        #expect(WheelGeometry.offset(of: 2, count: 8).width.rounded() == WheelGeometry.iconRadius)
        // In a corner the wheel moves inside.
        #expect(
            WheelGeometry.center(for: .zero, in: CGRect(x: 0, y: 0, width: 1000, height: 800))
                == CGPoint(x: 140, y: 140))
    }

    /// What happened.
    @MainActor
    private final class Recorder {
        /// Commands run.
        var ran: [String] = []
        /// Tabs opened.
        var opened: [String] = []
    }

    /// Starts a launcher with four pinned test commands.
    /// - Parameters:
    ///   - wheel: The wheel double.
    ///   - recorder: Records what happens.
    ///   - popups: Records popups.
    ///   - now: The time.
    private func start(
        _ wheel: TestWheel, recorder: Recorder, popups: PopupRecorder = PopupRecorder(),
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now }
    ) async throws -> (LauncherFeature, FeatureContext) {
        // Popups are recorded.
        let activities = popups.center()
        // So are tabs.
        activities.openTabHandler = { recorder.opened.append($0) }
        // Settings of its own.
        let context = FeatureContext(
            featureID: LauncherFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: activities)
        // Four commands.
        let commands = ["a", "b", "c", "d"].map { id in
            // Recorded.
            IslandCommand(id: id, title: id.uppercased(), systemImage: "bolt") { recorder.ran.append(id) }
        }
        // Offered.
        context.commands.add(CommandSource(id: "test") { commands })
        // Pinned, with one that no longer exists.
        let gone = IslandCommand(id: "gone", title: "Gone", systemImage: "bolt") {}
        // Kept.
        context.settings[LauncherSettings.items] = StoredList.encode(
            (commands.prefix(3) + [gone]).map(SavedCommand.init))
        // The feature.
        let feature = LauncherFeature(context: context, wheel: wheel, now: now)
        // Started.
        try await feature.start()
        // Ready.
        return (feature, context)
    }

    /// Pointing and letting go runs it; moving back to the middle runs nothing.
    @Test func pointsAndRuns() async throws {
        // Doubles.
        let wheel = TestWheel()
        // Records.
        let recorder = Recorder()
        // Popups.
        let popups = PopupRecorder()
        // Started.
        let (feature, context) = try await start(wheel, recorder: recorder, popups: popups)
        // Four pinned.
        #expect(feature.model.wheel.map(\.id) == ["a", "b", "c", "gone"])
        // Held.
        feature.pressed()
        // Around the pointer.
        #expect(wheel.center == CGPoint(x: 500, y: 500))
        // To the right: the second of four.
        wheel.pointer.x += 120
        // Followed.
        feature.follow()
        // Lit.
        #expect(feature.model.selection == 1)
        // Let go.
        feature.released()
        // Gone at once.
        #expect(wheel.center == nil && feature.model.selection == nil)
        // The command runs after it's looked up.
        for _ in 0..<10_000 where recorder.ran.isEmpty { await Task.yield() }
        // The right one.
        #expect(recorder.ran == ["b"])
        // Again, but back to the middle.
        feature.pressed()
        // Away.
        wheel.pointer.x += 100
        // Followed.
        feature.follow()
        // And back.
        wheel.pointer.x -= 100
        // Let go.
        feature.released()
        // Nothing runs, and it wasn't a tap.
        #expect(recorder.opened.isEmpty && recorder.ran.count == 1)
        // To the left: the one that's gone.
        feature.pressed()
        // Left.
        wheel.pointer.x -= 120
        // Let go without another look.
        feature.released()
        // Told.
        for _ in 0..<10_000 where popups.popups.isEmpty { await Task.yield() }
        // Once.
        #expect(popups.popups.count == 1)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }

    /// A quick tap opens the tab; a long press without moving does nothing.
    @Test func taps() async throws {
        // Doubles.
        let wheel = TestWheel()
        // Records.
        let recorder = Recorder()
        // A clock.
        var time = ContinuousClock.now
        // Started.
        let (feature, _) = try await start(wheel, recorder: recorder, now: { time })
        // Down.
        feature.pressed()
        // Soon after.
        time += .milliseconds(120)
        // Up.
        feature.released()
        // The tab.
        #expect(recorder.opened == [LauncherFeature.tabID])
        // Down again.
        feature.pressed()
        // Much later.
        time += .seconds(2)
        // Up.
        feature.released()
        // Just looking.
        #expect(recorder.opened.count == 1 && recorder.ran.isEmpty)
        // Stopped.
        await feature.stop()
    }

    /// If the key coming up is missed, letting go of the modifiers ends it.
    @Test func modifiersEndIt() async throws {
        // Doubles.
        let wheel = TestWheel()
        // Started.
        let (feature, _) = try await start(wheel, recorder: Recorder())
        // Down.
        feature.pressed()
        // The modifiers are let go.
        wheel.isHeld = false
        // Noticed within a moment.
        for _ in 0..<200 where wheel.center != nil { try await Task.sleep(for: .milliseconds(5)) }
        // Gone.
        #expect(wheel.center == nil)
        // Stopped.
        await feature.stop()
    }
}
