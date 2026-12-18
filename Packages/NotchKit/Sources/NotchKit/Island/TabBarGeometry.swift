// CoreGraphics provides CGFloat.
import CoreGraphics

/// How the open island's header row and tab bar divide their width (CORE-07).
///
/// Pure, so the number of tabs that fit, which ⌘1–9 and the arrows also use, is unit-tested.
public struct TabBarGeometry: Equatable, Sendable {
    /// Space between tab buttons.
    public static let spacing: CGFloat = 4
    /// Inner padding on both sides of the panel body.
    public static let sidePadding: CGFloat = 18
    /// The space below a tab's content, above the panel's bottom edge.
    public static let bottomPadding: CGFloat = 14
    /// The space below the dock, when the tabs sit along the bottom.
    static let dockPadding: CGFloat = 6
    /// A tab button's width with an icon only, at 100 %.
    public static let iconButtonWidth: CGFloat = 30
    /// A tab button's width with an icon and a label, at 100 %.
    public static let labelButtonWidth: CGFloat = 86

    /// Where the bar sits.
    public let placement: TabBarPlacement
    /// One tab button's width.
    public let buttonWidth: CGFloat
    /// Width of each wing of the notch row (left of the notch gap, and right of it).
    public let wingWidth: CGFloat
    /// The width the tab bar may use.
    public let barWidth: CGFloat

    /// Works out the widths for an island.
    /// - Parameters:
    ///   - layout: The island's layout.
    ///   - placement: Where the bar sits.
    ///   - showLabels: Whether tabs show their names.
    ///   - scale: The minimal layout's scale (1 when off).
    public init(layout: IslandLayout, placement: TabBarPlacement, showLabels: Bool, scale: CGFloat) {
        // Store the placement.
        self.placement = placement
        // The button width at this scale.
        buttonWidth = ((showLabels ? Self.labelButtonWidth : Self.iconButtonWidth) * scale).rounded()
        // The panel body's width (inside the flares).
        let body = layout.bodySize(for: .open).width
        // What's left for the two wings after padding and the notch gap.
        wingWidth = max(0, (body - 2 * Self.sidePadding - layout.headerGap) / 2)
        // Beside the notch the bar gets the left wing; in its own row it gets the full width.
        barWidth = placement == .besideNotch ? wingWidth : max(0, body - 2 * Self.sidePadding)
    }

    /// How many tab buttons fit, never fewer than one.
    public var capacity: Int {
        // n buttons need n widths and n-1 gaps.
        max(1, Int(((barWidth + Self.spacing) / (buttonWidth + Self.spacing)).rounded(.down)))
    }
}

extension IslandLayout {
    /// The gap the notch row keeps clear in the middle: the camera housing plus a margin, or a
    /// small gap on displays without one.
    public var headerGap: CGFloat {
        // Only real housings need clearing.
        geometry.hasHardwareNotch ? geometry.notchRect.width + 24 : 24
    }
}
