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

    /// Space between header buttons.
    static let headerButtonSpacing: CGFloat = 2
    /// A header button's width, at 100 %.
    static let headerButtonWidth: CGFloat = 28

    /// Where the bar sits.
    public let placement: TabBarPlacement
    /// One tab button's width.
    public let buttonWidth: CGFloat
    /// Width of each wing of the notch row (left of the notch gap, and right of it).
    public let wingWidth: CGFloat
    /// The width the tab bar may use.
    public let barWidth: CGFloat
    /// How many header buttons fit in the right wing. The narrowest panel has room for three.
    let headerCapacity: Int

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
        // n header buttons need n widths and n-1 gaps.
        headerCapacity = Int(
            ((wingWidth + Self.headerButtonSpacing) / (Self.headerButtonWidth * scale + Self.headerButtonSpacing))
                .rounded(.down))
    }

    /// How many header buttons show by themselves. When there are more than fit, the last place goes to a menu with
    /// the rest, so none ends up behind the camera or on top of the tabs.
    /// - Parameter count: How many the user chose.
    func headerButtonsShown(of count: Int) -> Int {
        // All of them, or all but the menu's place.
        count <= headerCapacity ? count : max(0, headerCapacity - 1)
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
