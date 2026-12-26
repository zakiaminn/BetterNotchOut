// CoreGraphics provides the rectangles.
import CoreGraphics
// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context and the tap's events.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the window double.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import WindowSnapping
// The feature that keeps windows below the island.
@testable import WindowsBelow

/// Records the outlines a feature shows.
@MainActor
private final class PreviewRecorder: SnapPreviewing {
    /// Every call, oldest first.
    var frames: [CGRect?] = []
    /// Records a call.
    /// - Parameter frame: The frame, or nil for hidden.
    func show(_ frame: CGRect?) {
        // Kept.
        frames.append(frame)
    }
}

/// Window snapping: the zones' arithmetic, apps that refuse a size, and dragging to the notch,
/// with windows that exist only here.
@MainActor
@Suite("Window snapping")
struct WindowSnappingTests {
    /// A notched laptop's screen in top-left points.
    nonisolated static let laptop = ScreenArea(
        displayID: 1, frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 33, width: 1512, height: 870),
        notch: CGRect(x: 663, y: 0, width: 186, height: 32))
    /// An external display to its right, placed higher.
    static let external = ScreenArea(
        displayID: 2, frame: CGRect(x: 1512, y: -200, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1512, y: -176, width: 2560, height: 1416),
        notch: CGRect(x: 2700, y: -200, width: 186, height: 24))
    /// A 1080p monitor whose menu bar hides itself, with a pill from 4 to 22 points: macOS keeps
    /// nothing free, and windows are kept below 26.
    nonisolated static let bareMonitor = TopStrip(
        area: ScreenArea(
            displayID: 3, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            visibleFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
            notch: CGRect(x: 867, y: 4, width: 186, height: 18)),
        islandBottom: 22, gap: 4)

    /// The built-in zone with an ID.
    /// - Parameter id: The ID.
    private func zone(_ id: String) throws -> SnapZone {
        // Known zones only.
        try #require(SnapZones.builtIn.first { $0.id == id })
    }

    // MARK: Geometry

    /// Halves, thirds and quarters tile the usable area exactly: no gaps, no overlaps.
    @Test func zonesTileTheScreen() throws {
        // Rows of zones that should fill the width together, on both screens.
        for area in [Self.laptop, Self.external] {
            // Each row.
            for row in [
                ["leftHalf", "rightHalf"], ["leftThird", "centerThird", "rightThird"], ["topLeft", "topRight"],
            ] {
                // Their frames.
                let frames = try row.map {
                    SnapGeometry.frame(of: try zone($0), in: area.visibleFrame, gap: 0)
                }
                // From edge to edge.
                #expect(frames.first?.minX == area.visibleFrame.minX && frames.last?.maxX == area.visibleFrame.maxX)
                // Each starts where the last one ended.
                for (left, right) in zip(frames, frames.dropFirst()) { #expect(left.maxX == right.minX) }
                // At the top of the usable area, below the menu bar.
                #expect(frames.allSatisfy { $0.minY == area.visibleFrame.minY })
            }
        }
        // Everything.
        #expect(
            SnapGeometry.frame(of: try zone("full"), in: Self.laptop.visibleFrame, gap: 0) == Self.laptop.visibleFrame)
    }

    /// A gap is the same around the screen and between windows.
    @Test func gapsAreEven() throws {
        // The halves with 10 points.
        let left = SnapGeometry.frame(of: try zone("leftHalf"), in: Self.laptop.visibleFrame, gap: 10)
        // The other.
        let right = SnapGeometry.frame(of: try zone("rightHalf"), in: Self.laptop.visibleFrame, gap: 10)
        // Between them.
        #expect(right.minX - left.maxX == 10)
        // Around them.
        #expect(left.minX - Self.laptop.visibleFrame.minX == 10 && Self.laptop.visibleFrame.maxX - right.maxX == 10)
        // Above and below.
        #expect(left.minY - Self.laptop.visibleFrame.minY == 10 && Self.laptop.visibleFrame.maxY - left.maxY == 10)
    }

    /// Apps with a minimum size stay on screen and against the right edge; ones that round to a
    /// character grid do too.
    @Test(arguments: [
        // A browser narrower than it allows.
        ("rightThird", CGSize(width: 575, height: 870), CGPoint(x: 937, y: 33)),
        // A chat app with a tall minimum in a bottom quarter.
        ("bottomLeft", CGSize(width: 756, height: 560), CGPoint(x: 0, y: 343)),
        // A terminal a few points short of the right half.
        ("rightHalf", CGSize(width: 749, height: 859), CGPoint(x: 763, y: 39)),
        // Settings, which never changes width, in the middle.
        ("centerThird", CGSize(width: 715, height: 870), CGPoint(x: 399, y: 33)),
        // A window wider than the screen keeps its title bar's left end.
        ("rightHalf", CGSize(width: 1700, height: 870), CGPoint(x: 0, y: 33)),
    ])
    func refusedSizesAreAnchored(id: String, size: CGSize, expected: CGPoint) throws {
        // The zone.
        let zone = try zone(id)
        // Its frame.
        let target = SnapGeometry.frame(of: zone, in: Self.laptop.visibleFrame, gap: 0)
        // Where the window goes.
        let origin = SnapGeometry.anchored(size, to: zone, target: target, in: Self.laptop.visibleFrame)
        // Within a point of rounding.
        #expect(abs(origin.x - expected.x) <= 1 && abs(origin.y - expected.y) <= 1)
    }

    /// Edited zones survive saving, stay on screen, and an untouched list stores nothing.
    @Test func zonesAreEditable() throws {
        // Untouched.
        #expect(SnapZones.encode(SnapZones.builtIn).isEmpty && SnapZones.decode("") == SnapZones.builtIn)
        // Damaged text means the built-in list.
        #expect(SnapZones.decode("not json") == SnapZones.builtIn)
        // One zone of the user's, far too wide and off the edge.
        var custom = SnapZones.custom()
        // Off the right.
        custom.x = 0.9
        // Too wide.
        custom.width = 1.4
        // Saved with only two others.
        let stored = SnapZones.encode([custom, try zone("rightHalf"), try zone("full")])
        // Read back.
        let decoded = SnapZones.decode(stored)
        // The user's order, then the zones the list didn't have.
        #expect(decoded.prefix(3).map(\.id) == [custom.id, "rightHalf", "full"])
        // All of them.
        #expect(decoded.count == SnapZones.builtIn.count + 1)
        // Kept inside the screen.
        #expect(decoded.first?.x == 0 && decoded.first?.width == 1)
    }

    // MARK: Telling drags apart

    /// Only a window that travels with the pointer and keeps its size counts.
    @Test func judgesDrags() {
        // A window.
        let frame = CGRect(x: 400, y: 300, width: 800, height: 500)
        // Moved with the pointer; the menu bar stopped it going up.
        #expect(
            DragJudge.isMoving(
                from: frame, to: frame.offsetBy(dx: 90, dy: -267), pointer: CGSize(width: 95, height: -330)))
        // Text selected: the window stayed.
        #expect(!DragJudge.isMoving(from: frame, to: frame, pointer: CGSize(width: 95, height: -330)))
        // Resized from its top edge.
        #expect(
            !DragJudge.isMoving(
                from: frame, to: CGRect(x: 400, y: 100, width: 800, height: 700),
                pointer: CGSize(width: 0, height: -200)
            ))
        // Moved by something else.
        #expect(
            !DragJudge.isMoving(
                from: frame, to: frame.offsetBy(dx: -300, dy: 0), pointer: CGSize(width: 200, height: -100)))
        // The zone around the notch is wider than it and reaches the very top.
        let hot = DragJudge.hotZone(for: Self.laptop)
        // Its corners.
        #expect(hot.contains(CGPoint(x: 640, y: 0)) && hot.contains(CGPoint(x: 756, y: 40)))
        // Not the menus.
        #expect(!hot.contains(CGPoint(x: 400, y: 10)))
    }

    /// The tap's thread wakes the main actor once per drag, and for moves only near the notch.
    @Test func watcherIsQuiet() {
        // With one notch.
        let watcher = DragWatcher()
        // Around it.
        watcher.setHotZones([DragJudge.hotZone(for: Self.laptop)])
        // A click with a shaky hand.
        #expect(!watcher.record(TapEvent(type: .leftMouseDown, location: CGPoint(x: 500, y: 500))))
        // Three points.
        #expect(!watcher.record(TapEvent(type: .leftMouseDragged, location: CGPoint(x: 502, y: 502))))
        // Released: nothing happened.
        #expect(!watcher.record(TapEvent(type: .leftMouseUp, location: CGPoint(x: 502, y: 502))))
        // A real drag.
        _ = watcher.record(TapEvent(type: .leftMouseDown, location: CGPoint(x: 500, y: 500)))
        // Past the threshold: one wake-up.
        #expect(watcher.record(TapEvent(type: .leftMouseDragged, location: CGPoint(x: 520, y: 500))))
        // Collected.
        #expect(watcher.drain() == [.began(CGPoint(x: 520, y: 500))])
        // Far from the notch: silence.
        #expect(!watcher.record(TapEvent(type: .leftMouseDragged, location: CGPoint(x: 600, y: 400))))
        // Near it: one wake-up for two moves, and only the last counts.
        #expect(watcher.record(TapEvent(type: .leftMouseDragged, location: CGPoint(x: 700, y: 20))))
        // Already awake.
        #expect(!watcher.record(TapEvent(type: .leftMouseDragged, location: CGPoint(x: 710, y: 20))))
        // The latest.
        #expect(watcher.drain() == [.moved(CGPoint(x: 710, y: 20))])
        // Released.
        #expect(watcher.record(TapEvent(type: .leftMouseUp, location: CGPoint(x: 710, y: 20))))
        // Told.
        #expect(watcher.drain() == [.ended(CGPoint(x: 710, y: 20))])
    }

    // MARK: The feature

    /// Everything a feature test needs.
    private struct Rig {
        /// The feature.
        let feature: WindowSnappingFeature
        /// Its context.
        let context: FeatureContext
        /// The windows.
        let windows: MemoryWindowController
        /// The tap.
        let tap: EventTapCenter
        /// The permission answers.
        let answers: TestPermissions
        /// The outlines shown.
        let preview: PreviewRecorder
        /// The popups shown.
        let popups: PopupRecorder
        /// Tabs opened and the island closed, in order.
        let island: IslandRecorder
    }

    /// What the feature asked the island to do.
    @MainActor
    private final class IslandRecorder {
        /// "open <tab>" and "close", oldest first.
        var requests: [String] = []
    }

    /// A started feature with a window on the laptop and one on the external display.
    /// - Parameters:
    ///   - granted: Whether Accessibility is granted.
    ///   - strips: The displays with their islands, instead of the laptop and the external one.
    ///   - keptBelow: Whether Keep Windows Below is on.
    private func makeRig(
        granted: Bool = true, strips: [TopStrip]? = nil, keptBelow: Bool = false
    ) async throws -> Rig {
        // The windows: an app in front and one with a minimum width.
        let windows = MemoryWindowController(
            windows: [
                ControlledWindow(id: 1, processID: 70, frame: CGRect(x: 400, y: 300, width: 800, height: 500)),
                ControlledWindow(id: 2, processID: 71, frame: CGRect(x: 1700, y: 0, width: 900, height: 700)),
            ], minimums: [2: CGSize(width: 1000, height: 300)])
        // The displays.
        let areas = strips?.map(\.area) ?? [Self.laptop, Self.external]
        // A tap that isn't real.
        let tap = EventTapCenter.detached()
        // Answers.
        let answers = TestPermissions(granted: granted ? [.accessibility] : [])
        // Outlines.
        let preview = PreviewRecorder()
        // Popups.
        let popups = PopupRecorder()
        // Requests.
        let island = IslandRecorder()
        // The center that records them.
        let activities = popups.center()
        // Tabs opened.
        activities.openTabHandler = { island.requests.append("open \($0)") }
        // Closed.
        activities.closeIslandHandler = { island.requests.append("close") }
        // Settings of its own.
        let context = FeatureContext(
            featureID: WindowSnappingFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: await answers.center(knowing: [.accessibility]), tabs: TabRegistry(), activities: activities)
        // The other feature's switch.
        if keptBelow { context.settings[FeatureRegistry.enabledKey(for: WindowsBelowFeature.self)] = true }
        // The feature.
        let feature = WindowSnappingFeature(
            context: context,
            environment: WindowSnappingEnvironment(
                windows: windows, tapCenter: tap, areas: { areas }, strips: { strips ?? [] },
                frontApp: { OtherApp(processID: 70, name: "Editor") }, preview: { preview }))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(
            feature: feature, context: context, windows: windows, tap: tap, answers: answers, preview: preview,
            popups: popups, island: island)
    }

    /// The keyboard and the tiles snap the front window; tiles also close the island.
    @Test func snapsTheFrontWindow() async throws {
        // Started.
        let rig = try await makeRig()
        // ⌃⌥⌘←.
        rig.feature.snapFront(toZone: SnapZones.leftHalf)
        // Done.
        await rig.feature.snapWork?.value
        // The left half.
        #expect(rig.windows.windows.first?.frame == CGRect(x: 0, y: 33, width: 756, height: 870))
        // The island stayed as it was.
        #expect(rig.island.requests.isEmpty)
        // A tile.
        rig.feature.model.snap(try zone("topRight"))
        // Done.
        await rig.feature.snapWork?.value
        // The top right quarter.
        #expect(rig.windows.windows.first?.frame == CGRect(x: 756, y: 33, width: 756, height: 435))
        // Out of the way.
        #expect(rig.island.requests == ["close"])
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.context.resources.isEmpty)
    }

    /// A window that's too wide for its zone is moved back on screen.
    @Test func keepsStubbornWindowsOnScreen() async throws {
        // Two windows.
        let rig = try await makeRig()
        // The stubborn one.
        let window = try #require(rig.windows.windows.last)
        // The right third of the external display is 853 wide; it needs 1000.
        let result = await WindowSnapper(windows: rig.windows).snap(
            window, to: try zone("rightThird"), on: Self.external, gap: 0, strips: [])
        // Flush with the right edge instead of hanging off it.
        #expect(result == .success(CGRect(x: 3072, y: -176, width: 1000, height: 1416)))
        // Full-screen windows are left alone.
        let full = ControlledWindow(id: 1, processID: 70, frame: Self.laptop.frame, isFullScreen: true)
        // Refused.
        #expect(
            await WindowSnapper(windows: rig.windows).snap(
                full, to: try zone("full"), on: Self.laptop, gap: 0, strips: []) == .failure(.fullScreen))
        // Stopped.
        await rig.feature.stop()
    }

    /// Sends drag events and waits until they're handled.
    /// - Parameters:
    ///   - rig: The feature.
    ///   - type: The event's kind.
    ///   - point: The pointer.
    private func send(_ rig: Rig, _ type: CGEventType, _ point: CGPoint) async {
        // Through the tap.
        rig.tap.deliver(TapEvent(type: type, location: point))
        // Let the main actor collect it.
        for _ in 0..<5 { await Task.yield() }
        // Handled even if the hop hasn't run yet.
        rig.feature.collectNews()
        // Done.
        await rig.feature.dragWork?.value
    }

    /// Dragging a window to the notch opens the tiles; dropping it on one snaps it.
    @Test func dragToTheNotch() async throws {
        // Started.
        let rig = try await makeRig()
        // A tile on screen.
        rig.feature.model.fixedTiles = [SnapZones.rightHalf: CGRect(x: 700, y: 80, width: 90, height: 60)]
        // Grab the title bar.
        await send(rig, .leftMouseDown, CGPoint(x: 600, y: 310))
        // Drag.
        await send(rig, .leftMouseDragged, CGPoint(x: 615, y: 300))
        // The window follows, stopping below the menu bar.
        rig.windows.windows[0].frame.origin = CGPoint(x: 541, y: 33)
        // At the notch.
        await send(rig, .leftMouseDragged, CGPoint(x: 756, y: 5))
        // The tiles opened.
        #expect(rig.feature.model.isDragging && rig.island.requests == ["open windowSnapping"])
        // Over the tile.
        await send(rig, .leftMouseDragged, CGPoint(x: 740, y: 100))
        // Lit, with an outline of the right half.
        #expect(rig.feature.model.highlighted == SnapZones.rightHalf)
        // The outline.
        #expect(rig.preview.frames.last == CGRect(x: 756, y: 33, width: 756, height: 870))
        // Dropped.
        await send(rig, .leftMouseUp, CGPoint(x: 740, y: 100))
        // Snapped.
        #expect(rig.windows.windows.first?.frame == CGRect(x: 756, y: 33, width: 756, height: 870))
        // All put away.
        #expect(!rig.feature.model.isDragging && rig.feature.model.highlighted == nil)
        // The outline too.
        #expect(rig.preview.frames.last == .some(nil) && rig.island.requests.last == "close")
        // Stopped.
        await rig.feature.stop()
    }

    /// Selecting text up into the menu bar never opens the tiles, and dropping a window away from
    /// the tiles leaves it where it is.
    @Test func otherDragsDoNothing() async throws {
        // Started.
        let rig = try await makeRig()
        // Selecting text in a window that stays put.
        await send(rig, .leftMouseDown, CGPoint(x: 700, y: 500))
        // Past the threshold.
        await send(rig, .leftMouseDragged, CGPoint(x: 720, y: 480))
        // Up to the notch.
        await send(rig, .leftMouseDragged, CGPoint(x: 756, y: 5))
        // Nothing.
        #expect(!rig.feature.model.isDragging && rig.island.requests.isEmpty)
        // Released.
        await send(rig, .leftMouseUp, CGPoint(x: 756, y: 5))
        // Nothing moved.
        #expect(rig.windows.changes == 0)
        // Now a window, dropped beside the tiles.
        rig.feature.model.fixedTiles = [:]
        // Grab it.
        await send(rig, .leftMouseDown, CGPoint(x: 600, y: 310))
        // Drag.
        await send(rig, .leftMouseDragged, CGPoint(x: 615, y: 300))
        // It follows.
        rig.windows.windows[0].frame.origin = CGPoint(x: 541, y: 33)
        // At the notch.
        await send(rig, .leftMouseDragged, CGPoint(x: 756, y: 5))
        // Dropped on nothing.
        await send(rig, .leftMouseUp, CGPoint(x: 300, y: 600))
        // Left alone, and the island closed.
        #expect(rig.windows.changes == 0 && rig.island.requests.last == "close")
        // Stopped.
        await rig.feature.stop()
    }

    /// Without Accessibility nothing listens and the user is told; granting it starts everything.
    @Test func needsAccessibility() async throws {
        // Not granted.
        let rig = try await makeRig(granted: false)
        // No tap.
        #expect(rig.tap.wanted == nil && !rig.feature.model.isAllowed)
        // Trying anyway.
        rig.feature.snapFront(toZone: SnapZones.full)
        // Explained, and nothing moved.
        #expect(rig.popups.popups.count == 1 && rig.windows.changes == 0)
        // Granted.
        rig.answers.set(.accessibility, granted: true)
        // Noticed.
        await rig.context.permissions.refresh()
        // Listening to drags only, without filtering.
        #expect(rig.tap.wanted?.mask == .drags && rig.tap.wanted?.filters == false && rig.feature.model.isAllowed)
        // Turned off in Settings.
        rig.context.settings[WindowSnappingSettings.dragToNotch] = false
        // No tap again.
        #expect(rig.tap.wanted == nil)
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.context.resources.isEmpty)
    }

    // MARK: Below the island

    /// With both features on, a snapped window moves once: Keep Windows Below finds nothing to do.
    @Test func movesOnceWhileWindowsAreKeptBelow() async throws {
        // Snapping, with the other feature's switch on.
        let rig = try await makeRig(strips: [Self.bareMonitor], keptBelow: true)
        // The other feature's services.
        let harness = FeatureHarness(
            WindowsBelowFeature.id, permissions: await rig.answers.center(knowing: [.accessibility]))
        // Tells it that a window changed.
        let changes = MemoryWindowChanges()
        // The other feature itself, moving the same windows.
        let below = WindowsBelowFeature(
            context: harness.context,
            environment: WindowsBelowEnvironment(
                windows: rig.windows, changes: changes, ownWindows: { [] }, strips: { [Self.bareMonitor] },
                apps: { [OtherApp(processID: 70, name: "Editor")] },
                frontApp: { OtherApp(processID: 70, name: "Editor") }, isDragging: { false },
                settleDelay: .milliseconds(5), retryDelay: .milliseconds(5)))
        // Started.
        try await below.start()
        // It watches the app in front.
        #expect(await harness.eventually { await changes.watched == 70 })
        // It has looked at the window…
        await below.work?.value
        // …and left it alone, far from the top.
        #expect(rig.windows.changes == 0)
        // ⌃⌥⌘←.
        rig.feature.snapFront(toZone: SnapZones.leftHalf)
        // Done.
        await rig.feature.snapWork?.value
        // Below the island at once, down to the bottom.
        #expect(rig.windows.windows.first?.frame == CGRect(x: 0, y: 26, width: 960, height: 1054))
        // The other feature hears of it.
        await changes.change()
        // And has looked.
        await below.work?.value
        // Still where the snap put it, after a single move.
        #expect(rig.windows.windows.first?.frame == CGRect(x: 0, y: 26, width: 960, height: 1054))
        // Only one.
        #expect(rig.windows.changes == 1)
        // Stopped.
        await below.stop()
        // The other too.
        await rig.feature.stop()
    }

    /// Every zone at the top starts below the island and keeps its lower edge; the others stay.
    @Test(arguments: [
        // Everything.
        ("full", 0.0, CGRect(x: 0, y: 26, width: 1920, height: 1054)),
        // Half of it, with space around the windows.
        ("leftHalf", 10, CGRect(x: 10, y: 26, width: 945, height: 1044)),
        // An upper quarter ends where the lower one begins.
        ("topRight", 0, CGRect(x: 960, y: 26, width: 960, height: 514)),
        // The lower one is far from the island.
        ("bottomRight", 0, CGRect(x: 960, y: 540, width: 960, height: 540)),
        // Enough space around the windows already.
        ("full", 28, CGRect(x: 28, y: 28, width: 1864, height: 1024)),
    ])
    func zonesStartBelowTheIsland(id: String, gap: Double, expected: CGRect) async throws {
        // On the monitor.
        let rig = try await makeRig(strips: [Self.bareMonitor], keptBelow: true)
        // The space between windows.
        rig.context.settings[WindowSnappingSettings.gap] = gap
        // Its tile.
        rig.feature.model.snap(try zone(id))
        // Done.
        await rig.feature.snapWork?.value
        // There, in one move.
        #expect(rig.windows.windows.first?.frame == expected && rig.windows.changes == 1)
        // Stopped.
        await rig.feature.stop()
    }

    /// The outline and the dropped window agree, both below the island.
    @Test func dropsBelowTheIsland() async throws {
        // On the monitor.
        let rig = try await makeRig(strips: [Self.bareMonitor], keptBelow: true)
        // A tile on screen.
        rig.feature.model.fixedTiles = [SnapZones.rightHalf: CGRect(x: 900, y: 80, width: 90, height: 60)]
        // Grab the title bar.
        await send(rig, .leftMouseDown, CGPoint(x: 600, y: 310))
        // Drag.
        await send(rig, .leftMouseDragged, CGPoint(x: 615, y: 300))
        // The window follows.
        rig.windows.windows[0].frame.origin = CGPoint(x: 745, y: 5)
        // At the pill.
        await send(rig, .leftMouseDragged, CGPoint(x: 960, y: 5))
        // Over the tile.
        await send(rig, .leftMouseDragged, CGPoint(x: 940, y: 100))
        // The outline of the right half.
        #expect(rig.preview.frames.last == CGRect(x: 960, y: 26, width: 960, height: 1054))
        // Dropped.
        await send(rig, .leftMouseUp, CGPoint(x: 940, y: 100))
        // Snapped to the same place, in one move.
        #expect(rig.windows.windows.first?.frame == CGRect(x: 960, y: 26, width: 960, height: 1054))
        // Only one.
        #expect(rig.windows.changes == 1)
        // Stopped.
        await rig.feature.stop()
    }

    /// Where nothing is kept free by this app, a zone still starts at the top of the usable area.
    @Test(arguments: [
        // Keep Windows Below is off.
        (bareMonitor, false, CGRect(x: 0, y: 0, width: 960, height: 1080)),
        // The display has no island.
        (
            TopStrip(area: bareMonitor.area, islandBottom: 0, gap: 0), true,
            CGRect(x: 0, y: 0, width: 960, height: 1080)
        ),
        // The menu bar shows, and ends a point above where windows would be kept.
        (
            TopStrip(
                area: ScreenArea(
                    displayID: 3, frame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                    visibleFrame: CGRect(x: 0, y: 25, width: 1920, height: 1055)),
                islandBottom: 22, gap: 4), true, CGRect(x: 0, y: 25, width: 960, height: 1055)
        ),
        // The built-in screen, whose notch keeps the room free.
        (TopStrip(area: laptop, islandBottom: 32, gap: 0), true, CGRect(x: 0, y: 33, width: 756, height: 870)),
    ])
    func otherwiseNothingChanges(strip: TopStrip, keptBelow: Bool, expected: CGRect) async throws {
        // On that display.
        let rig = try await makeRig(strips: [strip], keptBelow: keptBelow)
        // ⌃⌥⌘←.
        rig.feature.snapFront(toZone: SnapZones.leftHalf)
        // Done.
        await rig.feature.snapWork?.value
        // As before.
        #expect(rig.windows.windows.first?.frame == expected)
        // Stopped.
        await rig.feature.stop()
    }

    /// Windows that refuse their zone's size stay out of the strip too, and those that wouldn't
    /// reach it stay centered on the display.
    @Test(arguments: [
        // Taller than the room below the island: its lower end hangs over instead.
        (CGSize(width: 960, height: 1070), CGRect(x: 0, y: 26, width: 960, height: 1070)),
        // A small window of a fixed size.
        (CGSize(width: 600, height: 540), CGRect(x: 0, y: 270, width: 600, height: 540)),
    ])
    func refusedSizesStayBelowTheIsland(size: CGSize, expected: CGRect) async throws {
        // A window that keeps its size.
        let window = ControlledWindow(
            id: 1, processID: 70, frame: CGRect(origin: CGPoint(x: 400, y: 200), size: size), isResizable: false)
        // Snapped to the left half.
        let result = await WindowSnapper(windows: MemoryWindowController(windows: [window])).snap(
            window, to: try zone("leftHalf"), on: Self.bareMonitor.area, gap: 0, strips: [Self.bareMonitor])
        // There.
        #expect(result == .success(expected))
    }
}
