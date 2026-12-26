// CoreGraphics provides the rectangles.
import CoreGraphics
// NotchKit provides the displays.
import NotchKit

/// The strip at the top of a display that the closed island sits in.
///
/// Where the menu bar always shows, or the display has a notch, macOS keeps windows out of it. Where
/// the menu bar hides itself on a display without a notch, nothing does.
package struct TopStrip: Equatable, Sendable {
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

// For this feature, and for others that place windows themselves.
extension TopStrip {
    /// Every display's strip as it is now, also of those without an island, so a window there isn't
    /// taken for another display's.
    /// - Parameter settings: The island's settings, which decide its size.
    @MainActor package static func current(settings: SettingsStore) -> [TopStrip] {
        // The islands, by display.
        let islands = ScreenMap.restingIslands(settings: settings)
        // Each display.
        return ScreenMap.current().map { area in
            // Its island, if any.
            let island = islands[area.displayID]
            // Put together.
            return TopStrip(area: area, islandBottom: island?.bottom ?? 0, gap: island?.gap ?? 0)
        }
    }

    /// Whether windows are kept out of the strips: while Keep Windows Below is on.
    /// - Parameter settings: Where the feature's switch is.
    @MainActor package static func isKeptFree(in settings: SettingsStore) -> Bool {
        // The user's choice.
        settings[FeatureRegistry.enabledKey(for: WindowsBelowFeature.self)]
    }
}

extension [TopStrip] {
    /// Where a window put somewhere on a display comes to rest: below the island if it would reach
    /// into the strip, otherwise right there.
    /// - Parameters:
    ///   - frame: Where it's put, in global top-left points.
    ///   - area: The display.
    package func settled(_ frame: CGRect, on area: ScreenArea) -> CGRect {
        // The display's strip knows; without one nothing changes.
        first { $0.area.displayID == area.displayID }?.target(for: frame, isResizable: true) ?? frame
    }
}
