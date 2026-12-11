// AppKit provides NSColor, used to convert colors to and from hex strings.
import AppKit
// SwiftUI provides Color, Font and the environment.
import SwiftUI

/// A color stored as red, green, blue and alpha components in 0…1, so it can be saved as text.
public struct RGBAColor: Equatable, Hashable, Sendable {
    /// Red, 0…1.
    public var red: Double
    /// Green, 0…1.
    public var green: Double
    /// Blue, 0…1.
    public var blue: Double
    /// Alpha, 0…1.
    public var alpha: Double

    /// Creates a color from components; each is clamped to 0…1.
    /// - Parameters:
    ///   - red: Red, 0…1.
    ///   - green: Green, 0…1.
    ///   - blue: Blue, 0…1.
    ///   - alpha: Alpha, 0…1.
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
        // Clamp red.
        self.red = min(max(red, 0), 1)
        // Clamp green.
        self.green = min(max(green, 0), 1)
        // Clamp blue.
        self.blue = min(max(blue, 0), 1)
        // Clamp alpha.
        self.alpha = min(max(alpha, 0), 1)
    }

    /// Parses "#RRGGBB" or "#RRGGBBAA" (the "#" is optional); returns nil for anything else.
    /// - Parameter hex: The text to parse.
    public init?(hex: String) {
        // Drop surrounding spaces and a leading "#".
        let digits = hex.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "#", with: "")
        // Only 6 or 8 hex digits are understood.
        guard digits.count == 6 || digits.count == 8, let value = UInt64(digits, radix: 16) else { return nil }
        // Without an alpha pair, treat the color as opaque by appending FF.
        let rgba = digits.count == 6 ? (value << 8) | 0xFF : value
        // Red is the top byte.
        self.init(
            red: Double((rgba >> 24) & 0xFF) / 255,
            // Green is the second byte.
            green: Double((rgba >> 16) & 0xFF) / 255,
            // Blue is the third byte.
            blue: Double((rgba >> 8) & 0xFF) / 255,
            // Alpha is the last byte.
            alpha: Double(rgba & 0xFF) / 255)
    }

    /// Reads a SwiftUI color's components in sRGB; nil if it can't be converted.
    /// - Parameter color: Any SwiftUI color.
    public init?(_ color: Color) {
        // Resolve through AppKit into the sRGB space.
        guard let srgb = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        // Copy the components.
        self.init(
            red: srgb.redComponent, green: srgb.greenComponent, blue: srgb.blueComponent, alpha: srgb.alphaComponent)
    }

    /// "#RRGGBB", or "#RRGGBBAA" when not fully opaque.
    public var hex: String {
        // Converts one 0…1 component to a 0…255 byte.
        func byte(_ component: Double) -> Int {
            // Round to the nearest byte value.
            Int((component * 255).rounded())
        }
        // The opaque form.
        let rgb = String(format: "#%02X%02X%02X", byte(red), byte(green), byte(blue))
        // Append alpha only when it matters.
        return alpha >= 1 ? rgb : rgb + String(format: "%02X", byte(alpha))
    }

    /// The SwiftUI color.
    public var color: Color {
        // sRGB components straight through.
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    /// Pure black, the island's classic look.
    public static let black = RGBAColor(red: 0, green: 0, blue: 0)
}

/// How the island's body is filled (LOOK-04).
public enum IslandFillStyle: String, CaseIterable, Sendable {
    /// Plain black, matching the hardware notch.
    case black
    /// One custom color.
    case color
    /// A straight gradient between two colors at an angle.
    case linearGradient
    /// A gradient from the center outward.
    case radialGradient
}

/// What the island is made of (LOOK-03).
public enum IslandMaterial: String, CaseIterable, Sendable {
    /// An opaque fill.
    case solid
    /// Liquid Glass on macOS 26, a blur of what's behind on older systems.
    case glass
}

/// The typeface family used inside the island (LOOK-08).
public enum IslandFontDesign: String, CaseIterable, Sendable {
    /// San Francisco.
    case system
    /// SF Rounded.
    case rounded
    /// New York.
    case serif
    /// SF Mono.
    case monospaced

    /// The matching SwiftUI design.
    public var design: Font.Design {
        // One-to-one mapping.
        switch self {
        // Default design.
        case .system: .default
        // Rounded design.
        case .rounded: .rounded
        // Serif design.
        case .serif: .serif
        // Monospaced design.
        case .monospaced: .monospaced
        }
    }
}

/// How large text inside the island is (LOOK-08).
public enum IslandTextSize: String, CaseIterable, Sendable {
    /// 90 %.
    case small
    /// 100 %.
    case standard
    /// 112 %.
    case large
    /// 125 %.
    case extraLarge

    /// The multiplier applied to every type style.
    public var scale: CGFloat {
        // Fixed steps, so layouts can be checked at each size.
        switch self {
        // A little smaller.
        case .small: 0.9
        // The base size.
        case .standard: 1
        // A little larger.
        case .large: 1.12
        // Clearly larger.
        case .extraLarge: 1.25
        }
    }
}

/// The text roles used inside the island.
public enum IslandTextRole: Sendable {
    /// Tab labels and buttons in the header row.
    case header
    /// Body text in the panel.
    case body
    /// Small explanatory text.
    case caption
    /// The clock and other glanceable text on the closed pill.
    case pill

    /// The size at 100 %, in points.
    var baseSize: CGFloat {
        // Our own scale.
        switch self {
        // Header labels.
        case .header: 12
        // Panel body.
        case .body: 13
        // Captions.
        case .caption: 11
        // Pill text.
        case .pill: 12
        }
    }

    /// The default weight for the role.
    var weight: Font.Weight {
        // Headers and pill text are a little heavier.
        switch self {
        // Semibold headers.
        case .header: .semibold
        // Regular body.
        case .body: .regular
        // Regular captions.
        case .caption: .regular
        // Medium pill text reads well at small sizes.
        case .pill: .medium
        }
    }
}

/// The fill settings in one value (LOOK-04).
public struct IslandFill: Equatable, Sendable {
    /// Black, one color or a gradient.
    public var style: IslandFillStyle
    /// The color, or the gradient's first color.
    public var primary: RGBAColor
    /// The gradient's second color.
    public var secondary: RGBAColor
    /// The linear gradient's direction in degrees; 90 runs top to bottom.
    public var angle: Double
    /// The fill's opacity, 0…1.
    public var opacity: Double
    /// Fades the fill out toward the bottom edge.
    public var fadesBottomEdge: Bool

    /// Creates a fill.
    /// - Parameters:
    ///   - style: Black, one color or a gradient.
    ///   - primary: The color, or the gradient's first color.
    ///   - secondary: The gradient's second color.
    ///   - angle: The linear gradient's direction in degrees.
    ///   - opacity: The fill's opacity.
    ///   - fadesBottomEdge: Fade toward the bottom edge.
    public init(
        style: IslandFillStyle = .black,
        primary: RGBAColor = RGBAColor(red: 0.17, green: 0.2, blue: 0.32),
        secondary: RGBAColor = RGBAColor(red: 0.05, green: 0.05, blue: 0.08),
        angle: Double = 90,
        opacity: Double = 1,
        fadesBottomEdge: Bool = false
    ) {
        // Store the style.
        self.style = style
        // Store the first color.
        self.primary = primary
        // Store the second color.
        self.secondary = secondary
        // Store the angle.
        self.angle = angle
        // Clamp the opacity.
        self.opacity = min(max(opacity, 0), 1)
        // Store the fade.
        self.fadesBottomEdge = fadesBottomEdge
    }

    /// Plain opaque black.
    public static let black = IslandFill()

    /// The gradient's start and end points for the linear style, from the angle.
    public var linearPoints: (start: UnitPoint, end: UnitPoint) {
        // Degrees to radians.
        let radians = angle * .pi / 180
        // Direction vector; y grows down in SwiftUI, so 90° runs top to bottom.
        let dx = cos(radians) / 2
        // Vertical part of the direction.
        let dy = sin(radians) / 2
        // Opposite points around the center.
        return (UnitPoint(x: 0.5 - dx, y: 0.5 - dy), UnitPoint(x: 0.5 + dx, y: 0.5 + dy))
    }
}

/// Every Appearance setting that changes how the island draws, in one value (LOOK-03…08).
///
/// The app builds one from settings and passes it down the SwiftUI environment, so features read
/// `@Environment(\.islandTheme)` instead of hard-coding colors and fonts.
public struct IslandTheme: Equatable, Sendable {
    /// The fill.
    public var fill: IslandFill
    /// Solid or glass.
    public var material: IslandMaterial
    /// How much of what's behind shows through glass, 0…1.
    public var translucency: Double
    /// Draws a thin light edge around the island.
    public var highlightsEdge: Bool
    /// The closed pill uses the same fill as the panel instead of plain black.
    public var pillMatchesPanel: Bool
    /// White-only interface: no accent color, no colored levels.
    public var monochrome: Bool
    /// Levels (battery, usage) are tinted red, amber or green.
    public var colorCodedLevels: Bool
    /// The typeface family.
    public var fontDesign: IslandFontDesign
    /// The text size.
    public var textSize: IslandTextSize
    /// An extra multiplier for every type size (the minimal layout's scale).
    public var layoutScale: CGFloat

    /// Creates a theme; every parameter has the app's default.
    public init(
        fill: IslandFill = .black,
        material: IslandMaterial = .solid,
        translucency: Double = 0.5,
        highlightsEdge: Bool = false,
        pillMatchesPanel: Bool = false,
        monochrome: Bool = false,
        colorCodedLevels: Bool = true,
        fontDesign: IslandFontDesign = .system,
        textSize: IslandTextSize = .standard,
        layoutScale: CGFloat = 1
    ) {
        // Store the fill.
        self.fill = fill
        // Store the material.
        self.material = material
        // Clamp the translucency.
        self.translucency = min(max(translucency, 0), 1)
        // Store the edge switch.
        self.highlightsEdge = highlightsEdge
        // Store the pill switch.
        self.pillMatchesPanel = pillMatchesPanel
        // Store the monochrome switch.
        self.monochrome = monochrome
        // Store the levels switch.
        self.colorCodedLevels = colorCodedLevels
        // Store the typeface.
        self.fontDesign = fontDesign
        // Store the text size.
        self.textSize = textSize
        // Store the layout scale.
        self.layoutScale = layoutScale
    }

    /// The defaults: black, solid, system type at 100 %.
    public static let standard = IslandTheme()

    /// The font for a text role, with the typeface, text size and layout scale applied.
    /// - Parameter role: Which kind of text.
    public func font(_ role: IslandTextRole) -> Font {
        // The scaled size.
        let size = (role.baseSize * textSize.scale * layoutScale).rounded()
        // The system font in the chosen design.
        return Font.system(size: size, weight: role.weight, design: fontDesign.design)
    }

    /// Main text and icons.
    public var primary: Color {
        // Always white on the dark island.
        IslandPalette.primary
    }

    /// Labels, hints and inactive tabs.
    public var secondary: Color {
        // Dimmed white.
        IslandPalette.secondary
    }

    /// Hairlines and the selected-tab capsule.
    public var subtle: Color {
        // Faint white.
        IslandPalette.subtle
    }

    /// The accent for selection and active buttons: the system accent, or white in monochrome.
    public var accent: Color {
        // Monochrome keeps everything white.
        monochrome ? IslandPalette.primary : Color.accentColor
    }

    /// The color for a level such as a battery charge or a usage limit (LOOK-07).
    /// - Parameters:
    ///   - fraction: The level, 0…1.
    ///   - higherIsBetter: True for charge (low is bad), false for usage (high is bad).
    public func levelColor(_ fraction: Double, higherIsBetter: Bool = true) -> Color {
        // Without color coding (or in monochrome) levels are plain white.
        guard colorCodedLevels && !monochrome else { return IslandPalette.primary }
        // Turn it into "how good", 0…1.
        let goodness = higherIsBetter ? fraction : 1 - fraction
        // Under 20 % good is red.
        if goodness < 0.2 { return IslandPalette.levelLow }
        // Under 50 % good is amber.
        if goodness < 0.5 { return IslandPalette.levelMedium }
        // Otherwise green.
        return IslandPalette.levelHigh
    }
}

extension EnvironmentValues {
    /// The island's theme; island views and feature tabs read it.
    @Entry public var islandTheme: IslandTheme = .standard
}
