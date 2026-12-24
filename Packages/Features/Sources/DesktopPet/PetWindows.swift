// AppKit provides events and screens.
import AppKit
// NotchKit provides display IDs.
import NotchKit
// SystemBridge knows the windows on the screen.
import SystemBridge

/// Finds windows a pet can stand on.
protocol PetWindowFinding: Sendable {
    /// The topmost window with its title bar on a display.
    /// - Parameter bounds: The display, measured from the top left corner of the main one.
    func top(in bounds: CGRect) async -> (id: CGWindowID, frame: CGRect)?
    /// Where a window is now; nil if it's gone.
    func frame(of id: CGWindowID) async -> CGRect?
}

/// The windows on the screen.
struct ScreenWindows: PetWindowFinding {
    /// The topmost window of another app.
    func top(in bounds: CGRect) async -> (id: CGWindowID, frame: CGRect)? {
        // Never one of ours.
        await WindowListBridge.shared.topWindow(in: bounds, ignoringPID: ProcessInfo.processInfo.processIdentifier)
    }

    /// Where a window is now.
    func frame(of id: CGWindowID) async -> CGRect? {
        // Only this one.
        await WindowListBridge.shared.frame(of: id)
    }
}

/// A display a pet can walk on.
struct PetScreen: Equatable, Sendable {
    /// Its lasting ID.
    let id: String
    /// Its place among the displays, in AppKit's coordinates.
    let frame: CGRect
    /// The part without the menu bar and the Dock.
    let visibleFrame: CGRect

    /// The displays there are, the one with the menu bar first.
    @MainActor static func current() -> [PetScreen] {
        // Each one that has a number.
        NSScreen.screens.compactMap { screen in
            // Its number.
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            // None: it's just going away.
            guard let number = screen.deviceDescription[key] as? NSNumber else { return nil }
            // With the ID that survives restarts.
            return PetScreen(
                id: DisplayIdentity.key(for: number.uint32Value), frame: screen.frame,
                visibleFrame: screen.visibleFrame)
        }
    }

    /// Its lower edge, above the Dock.
    var floor: PetGround {
        // As wide as the display.
        PetGround(kind: .floor(id), x: visibleFrame.minX, y: visibleFrame.minY, width: visibleFrame.width)
    }

    /// The upper edge of a window, if a pet fits on it below the menu bar.
    /// - Parameters:
    ///   - id: The window.
    ///   - frame: Its frame, measured from the top left corner of the main display.
    ///   - mainHeight: The height of the main display.
    ///   - petHeight: How high the pet is.
    func perch(id: CGWindowID, frame: CGRect, mainHeight: CGFloat, petHeight: CGFloat) -> PetGround? {
        // The part of the edge that's on this display.
        let left = max(frame.minX, visibleFrame.minX)
        // And its other end.
        let right = min(frame.maxX, visibleFrame.maxX)
        // AppKit counts from below.
        let y = mainHeight - frame.minY
        // Wide enough, and with room above.
        guard right - left > 160, y > visibleFrame.minY + 80, y + petHeight < visibleFrame.maxY else { return nil }
        // Up there.
        return PetGround(kind: .window(id), x: left, y: y, width: right - left)
    }
}
