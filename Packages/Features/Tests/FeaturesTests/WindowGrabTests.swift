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
@testable import WindowGrab

/// Moving and resizing windows with modifiers: which events are ours, the arithmetic, and the
/// feature with windows that exist only here.
@MainActor
@Suite("Window grab")
struct WindowGrabTests {
    /// ⌃⌥.
    private static let keys: CGEventFlags = [.maskControl, .maskAlternate]

    /// Only exact modifiers grab, the app never sees a grab, and everything else passes.
    @Test func swallowsOnlyGrabs() {
        // ⌃⌥, one ignored app.
        let watcher = GrabWatcher()
        // Its process is 9.
        watcher.setRules(GrabRules(modifiers: Self.keys, ignored: [9]))
        // A plain click.
        #expect(watcher.record(TapEvent(type: .leftMouseDown)).decision == .pass)
        // Its drag and release.
        #expect(watcher.record(TapEvent(type: .leftMouseDragged)).decision == .pass)
        // Released.
        #expect(watcher.record(TapEvent(type: .leftMouseUp)).decision == .pass)
        // One modifier too many.
        #expect(watcher.record(TapEvent(type: .leftMouseDown, flags: [Self.keys, .maskShift])).decision == .pass)
        // An ignored app.
        #expect(
            watcher.record(TapEvent(type: .leftMouseDown, flags: Self.keys, targetProcessID: 9)).decision == .pass)
        // Nothing to report.
        #expect(watcher.drain().isEmpty)
        // Caps Lock doesn't matter.
        let down = watcher.record(
            TapEvent(type: .leftMouseDown, flags: [Self.keys, .maskAlphaShift], location: CGPoint(x: 5, y: 5)))
        // Ours.
        #expect(down.decision == .swallow && down.wakes)
        // The modifiers may come up first; the drag is still ours.
        #expect(
            watcher.record(TapEvent(type: .leftMouseDragged, location: CGPoint(x: 6, y: 5))).decision == .swallow)
        // Two moves, one report.
        _ = watcher.record(TapEvent(type: .leftMouseDragged, location: CGPoint(x: 9, y: 5)))
        // The right button isn't part of it.
        #expect(watcher.record(TapEvent(type: .rightMouseUp)).decision == .pass)
        // Released.
        #expect(watcher.record(TapEvent(type: .leftMouseUp)).decision == .swallow)
        // The whole story.
        #expect(watcher.drain() == [.began(.move, CGPoint(x: 5, y: 5)), .moved(CGPoint(x: 9, y: 5)), .ended])
    }

    /// Moving without a click starts after a few points and ends with the modifiers.
    @Test func movesWithoutClicking() {
        // Turned on.
        let watcher = GrabWatcher()
        // ⌃⌥.
        watcher.setRules(GrabRules(modifiers: Self.keys, movesWithoutClick: true))
        // Held.
        _ = watcher.record(TapEvent(type: .flagsChanged, flags: Self.keys))
        // The first move only measures.
        _ = watcher.record(TapEvent(type: .mouseMoved, location: CGPoint(x: 100, y: 100)))
        // A wobble.
        _ = watcher.record(TapEvent(type: .mouseMoved, location: CGPoint(x: 102, y: 100)))
        // No window yet.
        #expect(watcher.drain() == [.held(true)])
        // On purpose.
        _ = watcher.record(TapEvent(type: .mouseMoved, location: CGPoint(x: 110, y: 100)))
        // And on.
        #expect(watcher.record(TapEvent(type: .mouseMoved, location: CGPoint(x: 150, y: 100))).decision == .pass)
        // Another modifier joins: that's a shortcut.
        _ = watcher.record(TapEvent(type: .flagsChanged, flags: [Self.keys, .maskCommand]))
        // Moved, then let go.
        #expect(
            watcher.drain() == [
                .began(.move, CGPoint(x: 110, y: 100)), .moved(CGPoint(x: 150, y: 100)), .ended, .held(false),
            ])
    }

    /// The nearest corner follows the pointer and the opposite one stays put.
    @Test func resizesFromTheNearestCorner() {
        // A window.
        let start = CGRect(x: 100, y: 100, width: 400, height: 300)
        // Grabbed near the bottom right.
        let bottomRight = GrabGeometry(kind: .resize, start: start, pointer: CGPoint(x: 450, y: 380))
        // 50 right, 20 up.
        #expect(
            bottomRight.frame(at: CGPoint(x: 500, y: 360)) == CGRect(x: 100, y: 100, width: 450, height: 280))
        // Grabbed near the top left.
        let topLeft = GrabGeometry(kind: .resize, start: start, pointer: CGPoint(x: 120, y: 110))
        // 50 right, 20 up: narrower and taller, with the bottom right corner still.
        #expect(topLeft.frame(at: CGPoint(x: 170, y: 90)) == CGRect(x: 150, y: 80, width: 350, height: 320))
        // Never smaller than the minimum, and still anchored.
        #expect(
            topLeft.frame(at: CGPoint(x: 900, y: 900))
                == CGRect(x: 380, y: 320, width: GrabGeometry.smallest.width, height: GrabGeometry.smallest.height))
        // Moving keeps the size.
        #expect(
            GrabGeometry(kind: .move, start: start, pointer: CGPoint(x: 200, y: 200)).frame(
                at: CGPoint(x: 190, y: 260)) == CGRect(x: 90, y: 160, width: 400, height: 300))
    }

    /// The whole feature: grab, move, resize against a minimum, and let go.
    @Test func movesAndResizes() async throws {
        // One window that won't get narrower than 350.
        let windows = MemoryWindowController(
            windows: [ControlledWindow(id: 1, processID: 70, frame: CGRect(x: 100, y: 100, width: 400, height: 300))],
            minimums: [1: CGSize(width: 350, height: 100)])
        // A tap that isn't real.
        let tap = EventTapCenter.detached()
        // Granted.
        let permissions = await TestPermissions(granted: [.accessibility]).center(knowing: [.accessibility])
        // The context.
        let context = FeatureContext(
            featureID: WindowGrabFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: permissions, tabs: TabRegistry())
        // The feature.
        let feature = WindowGrabFeature(
            context: context,
            environment: WindowGrabEnvironment(windows: windows, tapCenter: tap, apps: { [] }, holdDelay: .zero))
        // Started.
        try await feature.start()
        // Filtering clicks only; not every pointer move.
        #expect(tap.wanted?.mask == .drags && tap.wanted?.filters == true)
        // Grabbed in the middle.
        await send(feature, tap, .leftMouseDown, CGPoint(x: 300, y: 250))
        // Dragged.
        await send(feature, tap, .leftMouseDragged, CGPoint(x: 360, y: 280))
        // Let go.
        await send(feature, tap, .leftMouseUp, CGPoint(x: 360, y: 280))
        // Moved and raised.
        #expect(windows.windows.first?.frame == CGRect(x: 160, y: 130, width: 400, height: 300))
        // To the front.
        #expect(windows.focused == [1])
        // Resized from the top left, past what the app allows.
        await send(feature, tap, .rightMouseDown, CGPoint(x: 170, y: 140))
        // 200 right, 10 down.
        await send(feature, tap, .rightMouseDragged, CGPoint(x: 370, y: 150))
        // Let go.
        await send(feature, tap, .rightMouseUp, CGPoint(x: 370, y: 150))
        // As narrow as it gets, with the bottom right corner where it was.
        #expect(windows.windows.first?.frame == CGRect(x: 210, y: 140, width: 350, height: 290))
        // Moving without clicking also listens to modifiers.
        context.settings[WindowGrabSettings.movesWithoutClick] = true
        // Both.
        #expect(tap.wanted?.mask == TapEventMask.drags.union(TapEventMask([.flagsChanged])))
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty && tap.wanted == nil)
    }

    /// Sends an event with ⌃⌥ held and waits until it's handled.
    /// - Parameters:
    ///   - feature: The feature.
    ///   - tap: The tap.
    ///   - type: The event's kind.
    ///   - point: The pointer.
    private func send(
        _ feature: WindowGrabFeature, _ tap: EventTapCenter, _ type: CGEventType, _ point: CGPoint
    ) async {
        // Through the tap.
        tap.deliver(TapEvent(type: type, flags: Self.keys, location: point))
        // Handled even if the hop hasn't run yet.
        feature.collectNews()
        // Done.
        await feature.work?.value
    }
}
