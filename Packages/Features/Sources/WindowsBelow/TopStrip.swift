// CoreGraphics provides the rectangles.
import CoreGraphics
// NotchKit provides the displays.
import NotchKit

/// The strip at the top of a display that the closed island sits in.
///
/// Where the menu bar always shows, or the display has a notch, macOS keeps windows out of it. Where
/// the menu bar hides itself on a display without a notch, nothing does.
struct TopStrip: Equatable, Sendable {
    /// The display.
    let area: ScreenArea
    /// How far down the closed island reaches.
    let islandBottom: CGFloat
    /// The space to keep under it.
    let gap: CGFloat

    /// How close an edge must be to count as touching.
    static let tolerance: CGFloat = 12

    /// Where windows may start.
    var limit: CGFloat {
        // Below the island.
        area.frame.minY + islandBottom + gap
    }

    /// Whether macOS already keeps windows below the island here.
    var isReserved: Bool {
        // The menu bar or notch is at least as tall as the island.
        area.visibleFrame.minY - area.frame.minY >= islandBottom
    }

    /// Where a window should go, or nil when it's fine where it is.
    /// - Parameters:
    ///   - window: Its frame in global top-left points.
    ///   - isResizable: Whether its size can change.
    func target(for window: CGRect, isResizable: Bool) -> CGRect? {
        // Nothing to do on this display.
        guard !isReserved else { return nil }
        // Already below, give or take half a point.
        guard window.minY < limit - 0.5 else { return nil }
        // Hanging over from a display above: being dragged across, so left alone.
        guard window.minY >= area.frame.minY - 2 else { return nil }
        // How far it moves.
        let shift = limit - window.minY
        // The lowest point windows may use.
        let floor = area.visibleFrame.maxY
        // A window filling the height, or its upper half, was put there on purpose: its bottom stays.
        let keepsBottom =
            abs(window.maxY - floor) <= Self.tolerance
            || abs(window.maxY - area.visibleFrame.midY) <= Self.tolerance
        // Shorter by the shift, or the same height as long as it fits.
        let height = keepsBottom ? window.height - shift : min(window.height, floor - limit)
        // Only the height can change.
        return CGRect(x: window.minX, y: limit, width: window.width, height: isResizable ? height : window.height)
    }
}
