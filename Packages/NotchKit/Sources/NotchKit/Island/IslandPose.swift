// CoreGraphics provides CGFloat and CGSize.
import CoreGraphics
// NotchUI provides IslandOutline and FrameAnimatable.
import NotchUI

/// Everything about the island that moves during a transition: its outline, how much of each
/// presentation's content shows, and whether it's on screen at all.
///
/// The island animates one pose toward another on the display link, so the outline and the content
/// fades follow the same clock and no SwiftUI animation runs while it opens or closes. Each weight
/// is 1 for the presentation on screen and 0 for the others; in between while moving, and briefly
/// a little past either end while a spring overshoots.
public struct IslandPose: FrameAnimatable {
    /// Size and corners.
    public var outline: IslandOutline
    /// How much of the resting (closed) content shows.
    public var closed: Double
    /// How much of the peeking content shows (the same wings, grown).
    public var peek: Double
    /// How much of the open panel shows.
    public var open: Double
    /// How much of the popup shows.
    public var popup: Double
    /// 1 on screen, 0 hidden.
    public var visibility: Double

    /// Weights below this remove a leaving view; high enough that a bouncy spring's second
    /// overshoot (under 2 %) never brings a removed view back.
    static let presenceThreshold = 0.02

    /// Creates a pose from its parts.
    /// - Parameters:
    ///   - outline: Size and corners.
    ///   - closed: The resting content's weight.
    ///   - peek: The peeking content's weight.
    ///   - open: The open panel's weight.
    ///   - popup: The popup's weight.
    ///   - visibility: 1 on screen, 0 hidden.
    public init(
        outline: IslandOutline, closed: Double, peek: Double, open: Double, popup: Double, visibility: Double
    ) {
        // Store the outline.
        self.outline = outline
        // Store the resting weight.
        self.closed = closed
        // Store the peeking weight.
        self.peek = peek
        // Store the panel's weight.
        self.open = open
        // Store the popup's weight.
        self.popup = popup
        // Store the visibility.
        self.visibility = visibility
    }

    /// The resting pose of a presentation in a layout.
    /// - Parameters:
    ///   - layout: Sizes and corners for the display.
    ///   - presentation: What the island shows.
    public init(layout: IslandLayout, presentation: IslandPresentation) {
        // The presentation's outline, with only its own content showing.
        self.init(
            outline: layout.outline(for: presentation), closed: presentation == .closed ? 1 : 0,
            peek: presentation == .peek ? 1 : 0, open: presentation == .open ? 1 : 0,
            popup: presentation == .popup ? 1 : 0, visibility: presentation == .hidden ? 0 : 1)
    }

    /// How much of the resting wings show: closed and peek share them.
    var wings: Double {
        // Both weights, as an opacity.
        Self.opacity(closed + peek)
    }

    /// How far the background has moved toward the panel's look: the panel and popups use it.
    var expansion: Double {
        // Both weights, clamped.
        Self.opacity(open + popup)
    }

    /// The size of the island's body (inside any top flares) at this pose.
    /// - Parameter style: Notch-hugging (with flares) or a floating pill.
    func bodySize(style: IslandShapeStyle) -> CGSize {
        // Flares sit either side of a notch-hugging body.
        let flare = flareWidth(style: style)
        // The outline less both flares; never negative.
        return CGSize(width: max(0, outline.width - 2 * flare), height: outline.height)
    }

    /// The width of each top flare at this pose.
    /// - Parameter style: Notch-hugging (with flares) or a floating pill.
    func flareWidth(style: IslandShapeStyle) -> CGFloat {
        // A pill has none; a notch-hugging island flares by its top radius.
        style == .notch ? outline.topRadius : 0
    }

    /// Whether a weight is high enough to keep its view on screen.
    /// - Parameter weight: A content weight.
    static func isPresent(_ weight: Double) -> Bool {
        // Above the removal threshold.
        weight > presenceThreshold
    }

    /// A weight as an opacity: springs may overshoot past 0 or 1.
    /// - Parameter weight: A content weight.
    static func opacity(_ weight: Double) -> Double {
        // Clamp to the valid range.
        min(1, max(0, weight))
    }

    /// The largest component in points; weights count a change of 1 as 100 points.
    public var largestMagnitude: Double {
        // The outline is already in points.
        let outlinePart = outline.largestMagnitude
        // The weights, scaled so landing on them is as strict as landing within a quarter point.
        let weightPart = 100 * Swift.max(abs(closed), abs(peek), abs(open), abs(popup), abs(visibility))
        // The larger of the two.
        return Swift.max(outlinePart, weightPart)
    }

    /// Every part at zero.
    public static var zero: IslandPose {
        // A zero outline with no content and no visibility.
        IslandPose(outline: .zero, closed: 0, peek: 0, open: 0, popup: 0, visibility: 0)
    }

    /// Adds two poses part by part.
    /// - Parameters:
    ///   - lhs: The first pose.
    ///   - rhs: The second pose.
    public static func + (lhs: IslandPose, rhs: IslandPose) -> IslandPose {
        // Component-wise sum.
        IslandPose(
            outline: lhs.outline + rhs.outline, closed: lhs.closed + rhs.closed, peek: lhs.peek + rhs.peek,
            open: lhs.open + rhs.open, popup: lhs.popup + rhs.popup, visibility: lhs.visibility + rhs.visibility)
    }

    /// Subtracts one pose from another part by part.
    /// - Parameters:
    ///   - lhs: The pose to subtract from.
    ///   - rhs: The pose to subtract.
    public static func - (lhs: IslandPose, rhs: IslandPose) -> IslandPose {
        // Component-wise difference.
        IslandPose(
            outline: lhs.outline - rhs.outline, closed: lhs.closed - rhs.closed, peek: lhs.peek - rhs.peek,
            open: lhs.open - rhs.open, popup: lhs.popup - rhs.popup, visibility: lhs.visibility - rhs.visibility)
    }

    /// Multiplies every part by a factor.
    /// - Parameter rhs: The factor.
    public mutating func scale(by rhs: Double) {
        // The outline.
        outline.scale(by: rhs)
        // The resting weight.
        closed *= rhs
        // The peeking weight.
        peek *= rhs
        // The panel's weight.
        open *= rhs
        // The popup's weight.
        popup *= rhs
        // The visibility.
        visibility *= rhs
    }

    /// The sum of the squares of every part.
    public var magnitudeSquared: Double {
        // The outline's share.
        let outlinePart = outline.magnitudeSquared
        // The weights' share.
        let weightPart = closed * closed + peek * peek + open * open + popup * popup + visibility * visibility
        // Together.
        return outlinePart + weightPart
    }
}
