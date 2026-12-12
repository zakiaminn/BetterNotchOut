import CoreGraphics
import Foundation

/// A color for markup, as sRGB components from 0 to 1.
struct MarkupColor: Equatable, Hashable, Sendable {
    /// Red.
    var red: Double
    /// Green.
    var green: Double
    /// Blue.
    var blue: Double
    /// Opacity.
    var alpha: Double = 1

    /// The Core Graphics color.
    var cgColor: CGColor {
        // In sRGB.
        CGColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
    }

    /// The same color at another opacity.
    /// - Parameter alpha: The opacity.
    func opacity(_ alpha: Double) -> MarkupColor {
        // A copy.
        var copy = self
        // With the new opacity.
        copy.alpha = alpha
        // Done.
        return copy
    }

    /// Red, the default for arrows and boxes.
    static let red = MarkupColor(red: 1, green: 0.23, blue: 0.19)
    /// Yellow, the highlighter's.
    static let yellow = MarkupColor(red: 1, green: 0.84, blue: 0.04)
    /// Blue.
    static let blue = MarkupColor(red: 0.04, green: 0.52, blue: 1)
    /// Green.
    static let green = MarkupColor(red: 0.2, green: 0.78, blue: 0.35)
    /// White.
    static let white = MarkupColor(red: 1, green: 1, blue: 1)
    /// Black, also what redaction paints.
    static let black = MarkupColor(red: 0, green: 0, blue: 0)
    /// The swatches the editor offers.
    static let swatches: [MarkupColor] = [.red, .yellow, .blue, .green, .white, .black]
}

/// One mark on a screenshot. Geometry is in the picture's pixels, origin at the top left.
enum MarkupItem: Equatable, Sendable {
    /// An arrow from one point to another, the head at the end.
    case arrow(from: CGPoint, to: CGPoint, color: MarkupColor, width: CGFloat)
    /// A rectangle outline.
    case box(CGRect, color: MarkupColor, width: CGFloat)
    /// A see-through highlighter stroke over a rectangle.
    case highlight(CGRect, color: MarkupColor)
    /// Text with its top left at a point.
    case text(String, at: CGPoint, color: MarkupColor, size: CGFloat)
    /// A redaction: the pixels underneath are replaced with solid black.
    case redaction(CGRect)

    /// Whether it removes pixels (drawn into the base picture before anything else).
    var isRedaction: Bool {
        // Only redactions.
        if case .redaction = self { return true }
        // Everything else draws on top.
        return false
    }
}

/// What goes behind a screenshot when it's framed.
enum MarkupBackground: String, CaseIterable, Sendable {
    /// No frame: the picture as it is.
    case none
    /// Plain white.
    case white
    /// A soft blue-to-purple gradient.
    case dusk
    /// A warm orange-to-pink gradient.
    case sunset
    /// A light gray.
    case mist

    /// The two gradient colors, top-left to bottom-right (equal for a plain color).
    var colors: (MarkupColor, MarkupColor)? {
        // Each choice's colors.
        switch self {
        // No frame.
        case .none: nil
        // Plain white.
        case .white: (.white, .white)
        // Blue to purple.
        case .dusk: (MarkupColor(red: 0.29, green: 0.47, blue: 0.98), MarkupColor(red: 0.62, green: 0.33, blue: 0.93))
        // Orange to pink.
        case .sunset: (MarkupColor(red: 1, green: 0.62, blue: 0.27), MarkupColor(red: 0.96, green: 0.3, blue: 0.55))
        // Light grays.
        case .mist: (MarkupColor(red: 0.93, green: 0.94, blue: 0.96), MarkupColor(red: 0.82, green: 0.84, blue: 0.88))
        }
    }
}

/// How a screenshot is framed: padding, background, rounded corners and a shadow.
struct MarkupFrame: Equatable, Sendable {
    /// The background; `none` leaves the picture unframed.
    var background: MarkupBackground = .none
    /// The space around the picture, in pixels.
    var padding: CGFloat = 64
    /// The picture's corner radius, in pixels.
    var cornerRadius: CGFloat = 12
    /// Whether the picture casts a shadow on the background.
    var shadow = true

    /// Whether any frame is drawn.
    var isFramed: Bool {
        // Only with a background.
        background != .none
    }
}

/// Where a watermark sits, on a three-by-three grid.
enum WatermarkPosition: String, CaseIterable, Sendable {
    /// Top left.
    case topLeading
    /// Top middle.
    case top
    /// Top right.
    case topTrailing
    /// Middle left.
    case leading
    /// Center.
    case center
    /// Middle right.
    case trailing
    /// Bottom left.
    case bottomLeading
    /// Bottom middle.
    case bottom
    /// Bottom right.
    case bottomTrailing

    /// The horizontal and vertical fractions across the picture (0 left/top, 1 right/bottom).
    var fractions: (x: CGFloat, y: CGFloat) {
        // Each cell.
        switch self {
        // Top row.
        case .topLeading: (0, 0)
        // Top middle.
        case .top: (0.5, 0)
        // Top right.
        case .topTrailing: (1, 0)
        // Middle row.
        case .leading: (0, 0.5)
        // Center.
        case .center: (0.5, 0.5)
        // Middle right.
        case .trailing: (1, 0.5)
        // Bottom row.
        case .bottomLeading: (0, 1)
        // Bottom middle.
        case .bottom: (0.5, 1)
        // Bottom right.
        case .bottomTrailing: (1, 1)
        }
    }
}

/// A text or image watermark.
struct Watermark: Equatable, Sendable {
    /// What the watermark shows.
    enum Content: Equatable, Sendable {
        /// No watermark.
        case none
        /// Text.
        case text(String)
        /// An image file.
        case image(URL)
    }

    /// What it shows.
    var content: Content = .none
    /// Where it sits.
    var position: WatermarkPosition = .bottomTrailing
    /// Its width as a share of the picture's width (text is sized to match).
    var size: CGFloat = 0.2
    /// Its opacity.
    var opacity: CGFloat = 0.5
    /// Its rotation in degrees, counterclockwise.
    var rotation: CGFloat = 0
}

/// A screenshot with its marks, frame and watermark: everything the renderer needs.
struct MarkupDocument: Sendable {
    /// The original picture.
    let image: CGImage
    /// The marks, in drawing order.
    var items: [MarkupItem] = []
    /// The frame.
    var frame = MarkupFrame()
    /// The watermark.
    var watermark = Watermark()

    /// The picture's size in pixels.
    var imageSize: CGSize {
        // From the picture.
        CGSize(width: image.width, height: image.height)
    }

    /// The finished picture's size: the picture plus padding when framed.
    var outputSize: CGSize {
        // Unframed: the picture's own size.
        guard frame.isFramed else { return imageSize }
        // Padding on every side.
        return CGSize(width: imageSize.width + frame.padding * 2, height: imageSize.height + frame.padding * 2)
    }
}
