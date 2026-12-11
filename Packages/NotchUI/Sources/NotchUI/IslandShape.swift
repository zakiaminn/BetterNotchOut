// SwiftUI provides Shape, Path and Animatable.
import SwiftUI

/// The island's outline: a body hanging from the top edge of the screen, with rounded bottom
/// corners and small outward flares where it meets the top edge.
///
/// The flares let the island blend into the screen edge instead of looking like a box glued on.
/// Both radii are animatable, so the outline morphs smoothly as the island opens and closes.
public struct IslandShape: Shape {
    /// Radius of the outward flare at each top corner.
    public var topCornerRadius: CGFloat
    /// Radius of each rounded bottom corner.
    public var bottomCornerRadius: CGFloat

    /// Creates an island outline.
    /// - Parameters:
    ///   - topCornerRadius: Radius of the outward flares at the top corners.
    ///   - bottomCornerRadius: Radius of the rounded bottom corners.
    public init(topCornerRadius: CGFloat, bottomCornerRadius: CGFloat) {
        // Store the flare radius.
        self.topCornerRadius = topCornerRadius
        // Store the bottom radius.
        self.bottomCornerRadius = bottomCornerRadius
    }

    /// Lets SwiftUI interpolate both radii during an animation.
    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        // Expose the two radii as one animatable pair.
        get { AnimatablePair(topCornerRadius, bottomCornerRadius) }
        // Write interpolated values back during each animation frame.
        set {
            // The first element is the top flare radius.
            topCornerRadius = newValue.first
            // The second element is the bottom corner radius.
            bottomCornerRadius = newValue.second
        }
    }

    /// Builds the outline inside `rect` (SwiftUI coordinates: origin top-left, y grows down).
    /// - Parameter rect: The frame the shape fills; its full width includes both flares.
    public func path(in rect: CGRect) -> Path {
        // Clamp the flare so it never exceeds a quarter of the width or half the height.
        let flare = max(0, min(topCornerRadius, rect.width / 4, rect.height / 2))
        // The body is the part between the two flares.
        let bodyMinX = rect.minX + flare
        // Right edge of the body.
        let bodyMaxX = rect.maxX - flare
        // Clamp the bottom radius to what fits in the body.
        let bottom = max(0, min(bottomCornerRadius, (bodyMaxX - bodyMinX) / 2, rect.height - flare))
        // Start drawing the outline.
        var path = Path()
        // Begin at the top-left corner, on the screen's top edge.
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        // Curve inward and down into the body's left edge: the left flare.
        path.addArc(
            tangent1End: CGPoint(x: bodyMinX, y: rect.minY),
            tangent2End: CGPoint(x: bodyMinX, y: rect.minY + flare),
            radius: flare)
        // Run down the body's left side to where the bottom corner starts.
        path.addLine(to: CGPoint(x: bodyMinX, y: rect.maxY - bottom))
        // Round the bottom-left corner.
        path.addArc(
            tangent1End: CGPoint(x: bodyMinX, y: rect.maxY),
            tangent2End: CGPoint(x: bodyMinX + bottom, y: rect.maxY),
            radius: bottom)
        // Run along the bottom edge to the bottom-right corner.
        path.addLine(to: CGPoint(x: bodyMaxX - bottom, y: rect.maxY))
        // Round the bottom-right corner.
        path.addArc(
            tangent1End: CGPoint(x: bodyMaxX, y: rect.maxY),
            tangent2End: CGPoint(x: bodyMaxX, y: rect.maxY - bottom),
            radius: bottom)
        // Run up the body's right side to where the right flare starts.
        path.addLine(to: CGPoint(x: bodyMaxX, y: rect.minY + flare))
        // Curve outward to the top-right corner: the right flare.
        path.addArc(
            tangent1End: CGPoint(x: bodyMaxX, y: rect.minY),
            tangent2End: CGPoint(x: rect.maxX, y: rect.minY),
            radius: flare)
        // Close along the top edge back to the start.
        path.closeSubpath()
        // Hand the finished outline to SwiftUI.
        return path
    }
}
