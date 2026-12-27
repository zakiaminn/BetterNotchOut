// CoreGraphics provides CGRect and CGSize.
import CoreGraphics
// NotchUI provides IslandMetrics and IslandOutline.
import NotchUI

/// What the island is showing, which decides its size and corners.
///
/// This combines the state machine's state with the popup slot: a popup shows while the island is
/// closed or peeking, and the open panel always wins over a popup.
public enum IslandPresentation: String, Sendable, CaseIterable {
    /// Not on screen.
    case hidden
    /// Resting on the notch.
    case closed
    /// Grown slightly under the pointer, about to open.
    case peek
    /// A transient popup (HUD, notification) beside and below the notch.
    case popup
    /// The full panel with tabs.
    case open
}

/// The island's resolved outline style on one display (LOOK-01).
public enum IslandShapeStyle: String, Sendable, CaseIterable {
    /// Hangs from the top edge with outward flares.
    case notch
    /// Floats as a rounded pill.
    case pill
}

/// Sizes, corners and window frames for every presentation on one display. Pure value type.
///
/// Everything the user can resize (LOOK-02 pill size, LOOK-06 panel size, CORE-07 per-tab size,
/// LOOK-10 minimal scale) arrives here as plain numbers, already resolved from settings.
public struct IslandLayout: Equatable, Sendable {
    /// Where the notch is.
    public var geometry: NotchGeometry
    /// The size and corner constants.
    public var metrics: IslandMetrics
    /// Notch-hugging or floating pill.
    public var style: IslandShapeStyle
    /// The closed island's size as a fraction of the notch (LOOK-02).
    public var closedScale: CGFloat
    /// Points added to the closed island's height (LOOK-02).
    public var closedExtraHeight: CGFloat
    /// The open panel's body width (LOOK-06, CORE-07).
    public var openWidth: CGFloat
    /// The open panel's content height below the notch row and tab bar (LOOK-06, CORE-07).
    public var openContentHeight: CGFloat
    /// Height of a tab bar row added under the notch row or along the bottom (CORE-07).
    public var tabBarRowHeight: CGFloat
    /// Width added on each side of the closed island for status items (CORE-10) and live
    /// activities (CORE-09); 0 when none.
    public var statusWingWidth: CGFloat
    /// The hover view's size while an activity shows its details on hover (CORE-09): the body's
    /// width and the height below the notch row, already scaled. Nil for a plain peek.
    public var expandedPeek: CGSize?
    /// Height of the top activity's strip under the notch row on the closed island, already
    /// scaled; 0 without one. Added to the closed height, below the wings.
    public var activityBelowHeight: CGFloat
    /// The size of the popup card on screen (body width, height below the notch row), already
    /// scaled; nil for plain popups. The island sets it with the popup, not from settings.
    public var popupCard: CGSize?

    /// Creates a layout.
    /// - Parameters:
    ///   - geometry: The display's notch geometry.
    ///   - metrics: The size constants.
    ///   - style: Notch-hugging or floating pill.
    ///   - closedScale: The closed island's scale.
    ///   - closedExtraHeight: Points added to the closed island's height.
    ///   - openWidth: The panel's width; nil uses the metrics' default.
    ///   - openContentHeight: The panel's content height; nil uses the metrics' default.
    ///   - tabBarRowHeight: Height of an extra tab bar row.
    ///   - statusWingWidth: Width of each status wing.
    ///   - expandedPeek: The activity hover view's size, if one shows on hover.
    ///   - activityBelowHeight: The activity strip's height under the notch row.
    public init(
        geometry: NotchGeometry,
        metrics: IslandMetrics = .standard,
        style: IslandShapeStyle = .notch,
        closedScale: CGFloat = 1,
        closedExtraHeight: CGFloat = 0,
        openWidth: CGFloat? = nil,
        openContentHeight: CGFloat? = nil,
        tabBarRowHeight: CGFloat = 0,
        statusWingWidth: CGFloat = 0,
        expandedPeek: CGSize? = nil,
        activityBelowHeight: CGFloat = 0
    ) {
        // Store the geometry.
        self.geometry = geometry
        // Store the metrics.
        self.metrics = metrics
        // Store the style.
        self.style = style
        // Store the closed scale.
        self.closedScale = closedScale
        // Store the extra height.
        self.closedExtraHeight = closedExtraHeight
        // The panel width, or the default.
        self.openWidth = openWidth ?? metrics.openWidth
        // The content height, or the default.
        self.openContentHeight = openContentHeight ?? metrics.openContentHeight
        // Store the tab bar row.
        self.tabBarRowHeight = tabBarRowHeight
        // Store the wing width.
        self.statusWingWidth = statusWingWidth
        // Store the hover view's size.
        self.expandedPeek = expandedPeek
        // Store the strip's height.
        self.activityBelowHeight = max(0, activityBelowHeight)
    }

    /// The gap above a floating pill: none where a hardware notch fills the top edge.
    public var topMargin: CGFloat {
        // Only floating pills on notch-less displays leave a gap.
        style == .pill && !geometry.hasHardwareNotch ? metrics.pillTopMargin : 0
    }

    /// How far each wing reaches behind the camera housing. A closed island set smaller than the notch starts its
    /// wings there, and nobody sees what's drawn in that part; 0 without a housing.
    public var coveredWingWidth: CGFloat {
        // Only a real housing covers anything.
        guard geometry.hasHardwareNotch else { return 0 }
        // Half of what the housing is wider than the island's middle.
        return max(0, geometry.notchRect.width * (1 - closedScale) / 2)
    }

    /// Height of the notch row: the notch itself, less the pill's margins on notch-less displays.
    public var notchRowHeight: CGFloat {
        // The notch's own height.
        let notch = geometry.notchRect.height
        // A floating pill sits inside the menu bar with a margin above and below.
        return max(18, notch - 2 * topMargin)
    }

    /// Size of the island's body (the part between the top flares, if any).
    /// - Parameter presentation: What the island shows.
    public func bodySize(for presentation: IslandPresentation) -> CGSize {
        // The notch's width is the starting point for every presentation.
        let notchWidth = geometry.notchRect.width
        // The closed size: scaled, plus status wings, plus the extra height.
        let closed = closedSize()
        // Pick the size for this presentation.
        let size: CGSize
        // Each presentation grows from the notch differently.
        switch presentation {
        // Hidden collapses to the resting size while it fades, so nothing jumps.
        case .hidden, .closed:
            // The resting size.
            size = closed
        case .peek:
            // The resting size plus the hover growth.
            let grown = CGSize(
                width: closed.width + metrics.peekGrowth.width, height: closed.height + metrics.peekGrowth.height)
            // An activity's hover view makes it as wide as the view and tall enough to hold it.
            if let expanded = expandedPeek {
                // The wider of the two, and the notch row plus the view.
                size = CGSize(width: max(grown.width, expanded.width), height: notchRowHeight + expanded.height)
            } else {
                // A plain peek.
                size = grown
            }
        case .popup:
            // A plain popup: wings beside the notch and a strip below it.
            let plain = CGSize(
                width: max(closed.width, notchWidth) + metrics.popupExtraWidth,
                height: notchRowHeight + metrics.popupStripHeight)
            // A card is at least as wide, and as tall as it asks for.
            size =
                popupCard.map { CGSize(width: max(plain.width, $0.width), height: notchRowHeight + $0.height) } ?? plain
        case .open:
            // At least the configured width, and always wide enough to leave room beside the notch.
            size = CGSize(
                width: max(openWidth, notchWidth + 240),
                height: notchRowHeight + tabBarRowHeight + openContentHeight)
        }
        // Never wider or taller than the display allows.
        let clamped = CGSize(
            width: min(size.width, geometry.screenFrame.width - 16),
            height: min(size.height, geometry.screenFrame.height * 0.85))
        // Even whole points keep the island centered on the notch without half-point blur.
        return CGSize(width: Self.evenCeiling(clamped.width), height: Self.evenCeiling(clamped.height))
    }

    /// The resting island's size before rounding.
    private func closedSize() -> CGSize {
        // The notch's size.
        let notch = geometry.notchRect.size
        // A hardware notch keeps its height (plus the extra); a virtual one scales both ways.
        let height =
            (geometry.hasHardwareNotch ? notch.height : notchRowHeight * closedScale) + closedExtraHeight
            + activityBelowHeight
        // Width scales in both cases, plus a status wing on each side.
        let width = notch.width * closedScale + 2 * statusWingWidth
        // Combine.
        return CGSize(width: width, height: height)
    }

    /// Radius of the top corners for a presentation: outward flares, or the pill's rounding.
    /// - Parameter presentation: What the island shows.
    public func topRadius(for presentation: IslandPresentation) -> CGFloat {
        // A pill rounds its top corners like its bottom ones.
        if style == .pill { return bottomRadius(for: presentation) }
        // Open uses the larger flare; everything else the closed one.
        return presentation == .open ? metrics.openTopRadius : metrics.closedTopRadius
    }

    /// Radius of the bottom corners for a presentation.
    /// - Parameter presentation: What the island shows.
    public func bottomRadius(for presentation: IslandPresentation) -> CGFloat {
        // A pill is fully rounded until it opens.
        if style == .pill {
            // Half the body height makes a capsule.
            let capsule = bodySize(for: presentation).height / 2
            // The open panel and popup cards use the open radius; everything else is a capsule.
            let isTall = presentation == .open || (presentation == .popup && popupCard != nil)
            // Never more than a capsule.
            return isTall ? min(metrics.openBottomRadius, capsule) : capsule
        }
        // Pick the rounding per presentation.
        switch presentation {
        // Open is the roundest.
        case .open: return metrics.openBottomRadius
        // Popups sit between closed and open.
        case .popup: return (metrics.closedBottomRadius + metrics.openBottomRadius) / 2
        // An activity's hover view rounds like a popup; a plain peek like the notch.
        case .peek:
            // Pick by whether the hover view shows.
            return expandedPeek == nil
                ? metrics.closedBottomRadius : (metrics.closedBottomRadius + metrics.openBottomRadius) / 2
        // Closed and hidden match the hardware notch.
        case .hidden, .closed: return metrics.closedBottomRadius
        }
    }

    /// The outline for a presentation.
    /// - Parameter presentation: What the island shows.
    public func shape(for presentation: IslandPresentation) -> IslandShape {
        // Radii and style together.
        IslandShape(
            topCornerRadius: topRadius(for: presentation), bottomCornerRadius: bottomRadius(for: presentation),
            flaresTop: style == .notch)
    }

    /// Full size of the outline, flares included.
    /// - Parameter presentation: What the island shows.
    public func shapeSize(for presentation: IslandPresentation) -> CGSize {
        // The body.
        let body = bodySize(for: presentation)
        // A pill has no flares.
        guard style == .notch else { return body }
        // Flares add width only; they sit on the top edge.
        return CGSize(width: body.width + 2 * topRadius(for: presentation), height: body.height)
    }

    /// The outline's size and corners together, as the outline animator moves them.
    /// - Parameter presentation: What the island shows.
    public func outline(for presentation: IslandPresentation) -> IslandOutline {
        // The full size, flares included.
        let size = shapeSize(for: presentation)
        // Size plus both radii.
        return IslandOutline(
            width: size.width, height: size.height, topRadius: topRadius(for: presentation),
            bottomRadius: bottomRadius(for: presentation))
    }

    /// The window frame that exactly contains the island, in screen coordinates.
    ///
    /// The panel is resized to this frame once a transition settles, so clicks outside the island
    /// fall through to whatever is underneath.
    /// - Parameter presentation: What the island shows.
    public func windowFrame(for presentation: IslandPresentation) -> CGRect {
        // The outline's size.
        let size = shapeSize(for: presentation)
        // Centered on the notch, hanging from the top of the display (less a pill's margin).
        return CGRect(
            x: geometry.notchRect.midX - size.width / 2,
            y: geometry.screenFrame.maxY - topMargin - size.height,
            width: size.width,
            height: size.height)
    }

    /// Rounds up to the next even whole number.
    /// - Parameter value: Any length in points.
    static func evenCeiling(_ value: CGFloat) -> CGFloat {
        // Halve, round up, double.
        (value / 2).rounded(.up) * 2
    }
}
