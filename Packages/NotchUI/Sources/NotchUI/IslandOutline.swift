// SwiftUI provides CGFloat, CGSize and VectorArithmetic.
import SwiftUI

/// The island's outline in points: its size and its corner radii.
///
/// It's a vector, so one spring moves all four numbers together.
public struct IslandOutline: FrameAnimatable {
    /// Full width, flares included.
    public var width: CGFloat
    /// Height from the top edge.
    public var height: CGFloat
    /// Radius of the top corners: the flares, or a pill's rounding.
    public var topRadius: CGFloat
    /// Radius of the bottom corners.
    public var bottomRadius: CGFloat

    /// Creates an outline.
    /// - Parameters:
    ///   - width: Full width, flares included.
    ///   - height: Height from the top edge.
    ///   - topRadius: Radius of the top corners.
    ///   - bottomRadius: Radius of the bottom corners.
    public init(width: CGFloat, height: CGFloat, topRadius: CGFloat, bottomRadius: CGFloat) {
        // Store the width.
        self.width = width
        // Store the height.
        self.height = height
        // Store the top radius.
        self.topRadius = topRadius
        // Store the bottom radius.
        self.bottomRadius = bottomRadius
    }

    /// The width and height together.
    public var size: CGSize {
        // Just the first two numbers.
        CGSize(width: width, height: height)
    }

    /// The largest of the four numbers, ignoring sign; used to tell when a movement has landed.
    public var largestMagnitude: Double {
        // Compare the absolute values.
        Double(Swift.max(abs(width), abs(height), abs(topRadius), abs(bottomRadius)))
    }

    /// All four numbers at zero.
    public static var zero: IslandOutline {
        // A zero-sized, square outline.
        IslandOutline(width: 0, height: 0, topRadius: 0, bottomRadius: 0)
    }

    /// Adds two outlines number by number.
    /// - Parameters:
    ///   - lhs: The first outline.
    ///   - rhs: The second outline.
    public static func + (lhs: IslandOutline, rhs: IslandOutline) -> IslandOutline {
        // Component-wise sum.
        IslandOutline(
            width: lhs.width + rhs.width, height: lhs.height + rhs.height, topRadius: lhs.topRadius + rhs.topRadius,
            bottomRadius: lhs.bottomRadius + rhs.bottomRadius)
    }

    /// Subtracts one outline from another number by number.
    /// - Parameters:
    ///   - lhs: The outline to subtract from.
    ///   - rhs: The outline to subtract.
    public static func - (lhs: IslandOutline, rhs: IslandOutline) -> IslandOutline {
        // Component-wise difference.
        IslandOutline(
            width: lhs.width - rhs.width, height: lhs.height - rhs.height, topRadius: lhs.topRadius - rhs.topRadius,
            bottomRadius: lhs.bottomRadius - rhs.bottomRadius)
    }

    /// Multiplies every number by a factor.
    /// - Parameter rhs: The factor.
    public mutating func scale(by rhs: Double) {
        // The factor as a CGFloat.
        let factor = CGFloat(rhs)
        // Scale the width.
        width *= factor
        // Scale the height.
        height *= factor
        // Scale the top radius.
        topRadius *= factor
        // Scale the bottom radius.
        bottomRadius *= factor
    }

    /// The sum of the squares of the four numbers.
    public var magnitudeSquared: Double {
        // Dot product with itself.
        Double(width * width + height * height + topRadius * topRadius + bottomRadius * bottomRadius)
    }
}
