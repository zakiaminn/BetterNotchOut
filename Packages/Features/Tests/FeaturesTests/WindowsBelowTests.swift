// AppKit names the announcements about our own windows.
import AppKit
// NotchKit provides the displays and apps.
import NotchKit
// Swift Testing provides @Test and #expect.
import Testing

// SystemBridge provides the window doubles.
@testable import SystemBridge
// The feature under test.
@testable import WindowsBelow

/// Whether a made-up mouse button is down.
@MainActor
final class DragFlag {
    /// Up, until a test says otherwise.
    var isDragging = false
}

/// One of the app's own windows, made up.
@MainActor
final class MadeUpWindow {
    /// Where it is.
    var frame: CGRect
    /// How often it was moved.
    private(set) var moves = 0

    /// Opens it somewhere.
    /// - Parameter frame: Where.
    init(frame: CGRect) {
        // Kept.
        self.frame = frame
    }

    /// What the feature sees of it.
    var described: OwnWindow {
        // Moving it is counted.
        OwnWindow(frame: frame, isResizable: true) { target in
            // There.
            self.frame = target
            // Once more.
            self.moves += 1
        }
    }
}

/// WIN-06: windows stay below the island where macOS doesn't keep them there.
@MainActor
struct WindowsBelowTests {
    /// A 1080p monitor whose menu bar hides itself, with a pill from 4 to 22 points.
    static let monitor = TopStrip(
        area: ScreenArea(
            displayID: 3, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080)),
        islandBottom: 22, gap: 4)
    /// The laptop beside it; its notch keeps 32 points free even with the menu bar hidden.
    static let laptop = TopStrip(
        area: ScreenArea(
            displayID: 1, frame: CGRect(x: -1512, y: 98, width: 1512, height: 982),
            visibleFrame: CGRect(x: -1512, y: 130, width: 1512, height: 950)),
        islandBottom: 32, gap: 0)

    /// Where windows go: shorter when they fill the height, otherwise just lower.
    @Test func findsTheRightPlace() {
        // Shorthand.
        let strip = Self.monitor
        // Filling the display: the bottom stays.
        #expect(
            strip.target(for: CGRect(x: 0, y: 0, width: 1920, height: 1080), isResizable: true)
                == CGRect(x: 0, y: 26, width: 1920, height: 1054))
        // The upper half: the bottom stays, so it doesn't cover the lower one.
        #expect(
            strip.target(for: CGRect(x: 0, y: 0, width: 960, height: 540), isResizable: true)
                == CGRect(x: 0, y: 26, width: 960, height: 514))
        // Dragged up by hand: the same size, lower.
        #expect(
            strip.target(for: CGRect(x: 300, y: 10, width: 800, height: 400), isResizable: true)
                == CGRect(x: 300, y: 26, width: 800, height: 400))
        // Too tall to just move down.
        #expect(
            strip.target(for: CGRect(x: 300, y: 5, width: 800, height: 1060), isResizable: true)?.maxY == 1080)
        // A fixed size only moves.
        #expect(
            strip.target(for: CGRect(x: 0, y: 0, width: 600, height: 540), isResizable: false)
                == CGRect(x: 0, y: 26, width: 600, height: 540))
        // Already below.
        #expect(strip.target(for: CGRect(x: 0, y: 26, width: 800, height: 400), isResizable: true) == nil)
        // Hanging over from a display above.
        #expect(strip.target(for: CGRect(x: 0, y: -200, width: 800, height: 700), isResizable: true) == nil)
    }

    /// Displays with a notch or a menu bar are macOS's business.
    @Test func leavesReservedDisplaysAlone() {
        // The laptop.
        #expect(Self.laptop.isReserved)
        // Even for a window in its strip.
        #expect(
            Self.laptop.target(for: CGRect(x: -1512, y: 98, width: 800, height: 400), isResizable: true) == nil)
        // A monitor with its menu bar showing, a point shorter than the pill and its gap.
        let menuBar = TopStrip(
            area: ScreenArea(
                displayID: 4, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1055)),
            islandBottom: 22, gap: 4)
        // Not moved by that point.
        #expect(menuBar.target(for: CGRect(x: 0, y: 25, width: 1920, height: 1055), isResizable: true) == nil)
    }

    /// Everything a feature test needs.
    private struct Rig {
        /// The feature.
        let feature: WindowsBelowFeature
        /// Its services.
        let harness: FeatureHarness
        /// The windows.
        let windows: MemoryWindowController
        /// The changes.
        let changes: MemoryWindowChanges
        /// The permission answers.
        let answers: TestPermissions
        /// The center that asks them.
        let permissions: PermissionsCenter
        /// The mouse button.
        let drag: DragFlag
    }

    /// A started feature with the monitor and the laptop.
    /// - Parameters:
    ///   - windows: The windows.
    ///   - granted: Whether Accessibility is granted.
    ///   - refusals: How often the app can't be watched yet.
    ///   - own: The app's own window, if one is open.
    private func makeRig(
        _ windows: MemoryWindowController, granted: Bool = true, refusals: Int = 0, own: MadeUpWindow? = nil
    ) async throws -> Rig {
        // Answers.
        let answers = TestPermissions(granted: granted ? [.accessibility] : [])
        // The center.
        let permissions = await answers.center(knowing: [.accessibility])
        // Fresh services.
        let harness = FeatureHarness(WindowsBelowFeature.id, permissions: permissions)
        // Changes a test makes.
        let changes = MemoryWindowChanges(refusals: refusals)
        // Nobody drags.
        let drag = DragFlag()
        // The feature.
        let feature = WindowsBelowFeature(
            context: harness.context,
            environment: WindowsBelowEnvironment(
                windows: windows, changes: changes, ownWindows: { own.map { [$0.described] } ?? [] },
                strips: { [Self.monitor, Self.laptop] },
                apps: { [OtherApp(processID: 70, name: "Browser"), OtherApp(processID: 71, name: "Editor")] },
                frontApp: { OtherApp(processID: 70, name: "Browser") }, isDragging: { drag.isDragging },
                settleDelay: .milliseconds(5), retryDelay: .milliseconds(5)))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(
            feature: feature, harness: harness, windows: windows, changes: changes, answers: answers,
            permissions: permissions, drag: drag)
    }

    /// Open windows are put right at the start, full-screen and borderless ones never.
    @Test func putsOpenWindowsRight() async throws {
        // The whole monitor.
        let full = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        // Five windows.
        let rig = try await makeRig(
            MemoryWindowController(
                windows: [
                    // Filling the monitor.
                    ControlledWindow(id: 1, processID: 70, frame: full),
                    // In macOS's full screen.
                    ControlledWindow(id: 2, processID: 70, frame: full, isFullScreen: true),
                    // A game covering the screen its own way.
                    ControlledWindow(id: 3, processID: 71, frame: full),
                    // On the laptop.
                    ControlledWindow(id: 4, processID: 71, frame: CGRect(x: -1512, y: 130, width: 1512, height: 950)),
                    // In the Dock.
                    ControlledWindow(id: 5, processID: 71, frame: full, isMinimized: true),
                ], borderless: [3]))
        // Looked at.
        await rig.feature.work?.value
        // Only the first moved.
        #expect(rig.windows.windows.first { $0.id == 1 }?.frame == CGRect(x: 0, y: 26, width: 1920, height: 1054))
        // One change in all.
        #expect(rig.windows.changes == 1)
        // Stopped.
        await rig.feature.stop()
        // Nobody is watched.
        #expect(await rig.harness.eventually { await rig.changes.watched == nil })
        // Nothing left.
        #expect(rig.harness.context.resources.isEmpty)
    }

    /// A window dragged into the strip moves back once it's let go, not before.
    @Test func waitsUntilLetGo() async throws {
        // Below the island.
        let rig = try await makeRig(
            MemoryWindowController(windows: [
                ControlledWindow(id: 1, processID: 70, frame: CGRect(x: 100, y: 200, width: 800, height: 400))
            ]), refusals: 2)
        // Watched, although the app wasn't ready at first.
        #expect(await rig.harness.eventually { await rig.changes.watched == 70 })
        // Nothing to do yet.
        await rig.feature.work?.value
        // Not touched.
        #expect(rig.windows.changes == 0)
        // Dragged up.
        rig.drag.isDragging = true
        // To the very top.
        rig.windows.windows[0].frame.origin.y = 0
        // Announced.
        await rig.changes.change()
        // Several times the settling delay.
        try await Task.sleep(for: .milliseconds(60))
        // Still in the hand.
        #expect(rig.windows.changes == 0)
        // Let go.
        rig.drag.isDragging = false
        // Moved down.
        #expect(await rig.harness.eventually { rig.windows.windows[0].frame.minY == 26 })
        // The same size.
        #expect(rig.windows.windows[0].frame.height == 400)
        // Stopped.
        await rig.feature.stop()
    }

    /// Our own Settings window keeps out of the strip like everyone else's.
    @Test func movesOwnWindows() async throws {
        // Open under the island, and not as tall as the upper half, which would keep its bottom.
        let settings = MadeUpWindow(frame: CGRect(x: 649, y: 12, width: 780, height: 620))
        // Started.
        let rig = try await makeRig(MemoryWindowController(windows: []), own: settings)
        // Moved down, the same size.
        #expect(await rig.harness.eventually { settings.frame == CGRect(x: 649, y: 26, width: 780, height: 620) })
        // Being dragged back up.
        rig.drag.isDragging = true
        // To the very top.
        settings.frame.origin.y = 0
        // Announced by AppKit.
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: nil)
        // Several times the settling delay.
        try await Task.sleep(for: .milliseconds(60))
        // Still in the hand.
        #expect(settings.moves == 1)
        // Let go.
        rig.drag.isDragging = false
        // Down again.
        #expect(await rig.harness.eventually { settings.frame.minY == 26 })
        // On the laptop, macOS keeps the space free.
        settings.frame.origin = CGPoint(x: -1400, y: 100)
        // Announced.
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: nil)
        // Looked at.
        await rig.feature.work?.value
        // Left there.
        #expect(settings.frame.minY == 100 && settings.moves == 2)
        // Stopped.
        await rig.feature.stop()
        // Back under the island.
        settings.frame.origin = CGPoint(x: 0, y: 0)
        // Announced, but nobody listens.
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: nil)
        // Nothing waits, nothing is left.
        #expect(rig.feature.work == nil && rig.harness.context.resources.isEmpty && settings.moves == 2)
    }

    /// Without Accessibility nothing is watched or moved; losing it stops everything.
    @Test func needsAccessibility() async throws {
        // Filling the monitor.
        let window = ControlledWindow(id: 1, processID: 70, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080))
        // Not granted.
        let rig = try await makeRig(MemoryWindowController(windows: [window]), granted: false)
        // Nothing waits.
        #expect(rig.feature.work == nil)
        // Nothing moved, nobody watched.
        #expect(rig.windows.changes == 0)
        // Granted.
        rig.answers.set(.accessibility, granted: true)
        // Noticed.
        await rig.permissions.refresh()
        // Moved and watched.
        #expect(await rig.harness.eventually { rig.windows.changes == 1 })
        // The app in front.
        #expect(await rig.harness.eventually { await rig.changes.watched == 70 })
        // Taken away.
        rig.answers.set(.accessibility, granted: false)
        // Noticed.
        await rig.permissions.refresh()
        // Nobody is watched.
        #expect(await rig.harness.eventually { await rig.changes.watched == nil })
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.harness.context.resources.isEmpty)
    }
}
