// CoreGraphics provides the rectangles.
import CoreGraphics
// NotchKit provides the screens.
import NotchKit
// SystemBridge moves the windows.
import SystemBridge

/// Why a window couldn't be snapped.
enum SnapProblem: Error, Equatable {
    /// The front app has no window we can use.
    case noWindow
    /// The window fills its own full-screen Space.
    case fullScreen
    /// The window disappeared or its app didn't answer.
    case refused
}

/// Puts windows into zones (WIN-01, WIN-02).
///
/// Apps have the last word on their windows' sizes: one that refuses to get that small is placed
/// against its zone's edges instead of hanging off the screen.
struct WindowSnapper: Sendable {
    /// Moves the windows.
    let windows: any WindowControlling

    /// Snaps an app's focused window on the screen it's on.
    /// - Parameters:
    ///   - processID: The app.
    ///   - zone: Where.
    ///   - areas: The screens.
    ///   - gap: The space between windows.
    func snapFocused(
        of processID: pid_t, to zone: SnapZone, areas: [ScreenArea], gap: CGFloat
    ) async -> Result<CGRect, SnapProblem> {
        // Its window.
        guard let window = await windows.focusedWindow(of: processID) else { return .failure(.noWindow) }
        // Its screen.
        guard let area = ScreenMap.area(for: window.frame, in: areas) else { return .failure(.noWindow) }
        // Snapped.
        return await snap(window, to: zone, on: area, gap: gap)
    }

    /// Snaps a window on a screen.
    /// - Parameters:
    ///   - window: The window.
    ///   - zone: Where.
    ///   - area: The screen.
    ///   - gap: The space between windows.
    /// - Returns: Where it ended up.
    func snap(
        _ window: ControlledWindow, to zone: SnapZone, on area: ScreenArea, gap: CGFloat
    ) async -> Result<CGRect, SnapProblem> {
        // A full-screen window can't move.
        guard !window.isFullScreen else { return .failure(.fullScreen) }
        // Where it should go.
        let target = SnapGeometry.frame(of: zone, in: area.visibleFrame, gap: gap)
        // Moved and resized.
        guard let result = await windows.setFrame(target, of: window.id) else { return .failure(.refused) }
        // The app took the size, give or take a terminal's character grid.
        guard abs(result.width - target.width) > 1 || abs(result.height - target.height) > 1 else {
            // Done.
            return .success(result)
        }
        // It didn't: line it up with the zone's edges.
        let origin = SnapGeometry.anchored(result.size, to: zone, target: target, in: area.visibleFrame)
        // Only when that changes something.
        if origin != result.origin { await windows.move(window.id, to: origin) }
        // Where it is.
        return .success(CGRect(origin: origin, size: result.size))
    }
}
