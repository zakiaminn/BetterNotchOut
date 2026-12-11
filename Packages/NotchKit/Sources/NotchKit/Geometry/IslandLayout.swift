// CoreGraphics provides CGRect and CGSize.
import CoreGraphics
// NotchUI provides IslandMetrics.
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

/// Sizes, corners and window frames for every presentation on one display. Pure value type.
public struct IslandLayout: Equatable, Sendable {
    /// Where the notch is.
    public var geometry: NotchGeometry
    /// The size and corner constants.
    public var metrics: IslandMetrics

    /// Creates a layout.
    /// - Parameters:
    ///   - geometry: The display's notch geometry.
    ///   - metrics: The size constants.
    public init(geometry: NotchGeometry, metrics: IslandMetrics = .standard) {
        // Store the geometry.
        self.geometry = geometry
        // Store the metrics.
        self.metrics = metrics
    }

    /// Size of the island's body (the part between the top flares).
    /// - Parameter presentation: What the island shows.
    public func bodySize(for presentation: IslandPresentation) -> CGSize {
        // The notch's own size is the starting point for every presentation.
        let notch = geometry.notchRect.size
        // Pick the size for this presentation.
        let size: CGSize
        // Each presentation grows from the notch differently.
        switch presentation {
        // Hidden collapses to the notch while it fades, so nothing jumps.
        case .hidden, .closed:
            // Exactly the notch.
            size = notch
        case .peek:
            // The notch plus the hover growth.
            size = CGSize(
                width: notch.width + metrics.peekGrowth.width, height: notch.height + metrics.peekGrowth.height)
        case .popup:
            // Wings beside the notch and a strip below it.
            size = CGSize(width: notch.width + metrics.popupExtraWidth, height: notch.height + metrics.popupStripHeight)
        case .open:
            // At least the configured width, and always wide enough to leave room beside the notch.
            size = CGSize(
                width: max(metrics.openWidth, notch.width + 240), height: notch.height + metrics.openContentHeight)
        }
        // Even whole points keep the island centered on the notch without half-point blur.
        return CGSize(width: Self.evenCeiling(size.width), height: Self.evenCeiling(size.height))
    }

    /// Radius of the top flares for a presentation.
    /// - Parameter presentation: What the island shows.
    public func topRadius(for presentation: IslandPresentation) -> CGFloat {
        // Open uses the larger flare; everything else the closed one.
        presentation == .open ? metrics.openTopRadius : metrics.closedTopRadius
    }

    /// Radius of the bottom corners for a presentation.
    /// - Parameter presentation: What the island shows.
    public func bottomRadius(for presentation: IslandPresentation) -> CGFloat {
        // Pick the rounding per presentation.
        switch presentation {
        // Open is the roundest.
        case .open: metrics.openBottomRadius
        // Popups sit between closed and open.
        case .popup: (metrics.closedBottomRadius + metrics.openBottomRadius) / 2
        // Closed, peek and hidden match the hardware notch.
        case .hidden, .closed, .peek: metrics.closedBottomRadius
        }
    }

    /// Full size of the outline, flares included.
    /// - Parameter presentation: What the island shows.
    public func shapeSize(for presentation: IslandPresentation) -> CGSize {
        // The body plus one flare on each side.
        let body = bodySize(for: presentation)
        // Flares add width only; they sit on the top edge.
        return CGSize(width: body.width + 2 * topRadius(for: presentation), height: body.height)
    }

    /// The window frame that exactly contains the island, in screen coordinates.
    ///
    /// The panel is resized to this frame once a transition settles, so clicks outside the island
    /// fall through to whatever is underneath.
    /// - Parameter presentation: What the island shows.
    public func windowFrame(for presentation: IslandPresentation) -> CGRect {
        // The outline's size.
        let size = shapeSize(for: presentation)
        // Centered on the notch, hanging from the very top of the display.
        return CGRect(
            x: geometry.notchRect.midX - size.width / 2,
            y: geometry.screenFrame.maxY - size.height,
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
