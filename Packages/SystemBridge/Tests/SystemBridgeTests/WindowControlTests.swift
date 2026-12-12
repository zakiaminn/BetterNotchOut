// CoreGraphics provides the window server's keys.
import CoreGraphics
// Foundation provides NSDictionary.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import SystemBridge

/// Reading the window server's list, matching frames, and the window double. Nothing here moves a
/// real window.
@Suite("Window control")
struct WindowControlTests {
    /// One entry of the window server's list.
    /// - Parameters:
    ///   - number: The window's number.
    ///   - owner: Its process.
    ///   - frame: Its frame.
    ///   - layer: Its layer (0 is normal).
    ///   - alpha: Its opacity.
    private func entry(
        _ number: CGWindowID, owner: pid_t, frame: CGRect, layer: Int = 0, alpha: Double = 1
    ) -> [String: Any] {
        // The keys the parser reads.
        [
            kCGWindowNumber as String: number, kCGWindowOwnerPID as String: owner, kCGWindowLayer as String: layer,
            kCGWindowAlpha as String: alpha,
            kCGWindowBounds as String: frame.dictionaryRepresentation as NSDictionary,
        ]
    }

    /// Only normal, visible windows of other apps count, in stack order.
    @Test func parsesTheList() {
        // A usual window.
        let frame = CGRect(x: 10, y: 40, width: 800, height: 600)
        // The list.
        let list = [
            // A menu bar item.
            entry(1, owner: 50, frame: frame, layer: 25),
            // Ours.
            entry(2, owner: 99, frame: frame),
            // An app's window.
            entry(3, owner: 50, frame: frame),
            // Invisible.
            entry(4, owner: 51, frame: frame, alpha: 0),
            // Tiny.
            entry(5, owner: 51, frame: CGRect(x: 0, y: 0, width: 1, height: 1)),
            // Another app's window.
            entry(6, owner: 51, frame: frame),
        ]
        // Parsed as process 99.
        let windows = WindowControlBridge.parse(list, ownProcess: 99)
        // The two real ones, front first.
        #expect(windows.map(\.number) == [3, 6] && windows.map(\.order) == [2, 5])
    }

    /// Frames match within a couple of points; a missing frame matches nothing.
    @Test func matchesFrames() {
        // A frame.
        let frame = CGRect(x: 10, y: 40, width: 800, height: 600)
        // A point off on each edge.
        #expect(WindowControlBridge.matches(frame, frame.insetBy(dx: -1, dy: 1)))
        // Ten points lower.
        #expect(!WindowControlBridge.matches(frame, frame.offsetBy(dx: 0, dy: 10)))
        // No frame at all.
        #expect(!WindowControlBridge.matches(.null, .null))
    }

    /// The double respects minimum sizes and fixed-size windows, like real apps do.
    @Test func doubleRefusesSizes() async {
        // Two windows.
        let controller = MemoryWindowController(
            windows: [
                ControlledWindow(id: 1, processID: 5, frame: CGRect(x: 0, y: 0, width: 900, height: 700)),
                ControlledWindow(
                    id: 2, processID: 6, frame: CGRect(x: 0, y: 0, width: 300, height: 200), isResizable: false),
            ], minimums: [1: CGSize(width: 600, height: 400)])
        // Too narrow for the first.
        let first = await controller.setFrame(CGRect(x: 10, y: 20, width: 400, height: 500), of: 1)
        // Widened to its minimum.
        #expect(first == CGRect(x: 10, y: 20, width: 600, height: 500))
        // The second moves but keeps its size.
        let second = await controller.setFrame(CGRect(x: 10, y: 20, width: 400, height: 500), of: 2)
        // Same size.
        #expect(second == CGRect(x: 10, y: 20, width: 300, height: 200))
        // An unknown window.
        #expect(await controller.setFrame(.zero, of: 9) == nil)
    }

    /// Focusing brings a window to the front, out of the Dock.
    @Test func doubleFocuses() async {
        // One in front, one in the Dock.
        let controller = MemoryWindowController(windows: [
            ControlledWindow(id: 1, processID: 5, frame: CGRect(x: 0, y: 0, width: 900, height: 700)),
            ControlledWindow(
                id: 2, processID: 5, frame: CGRect(x: 0, y: 0, width: 300, height: 200), isMinimized: true),
        ])
        // The Dock's last.
        #expect(await controller.windows(of: [5]).map(\.id) == [1, 2])
        // Brought back.
        #expect(await controller.focus(2))
        // In front now.
        #expect(await controller.focusedWindow(of: 5)?.id == 2)
        // Nothing to focus.
        #expect(await controller.focus(9) == false)
    }
}
