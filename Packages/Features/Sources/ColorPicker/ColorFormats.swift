import Foundation

/// A color picked from the screen, in sRGB with 8-bit channels (what the screen shows).
struct PickedColor: Equatable, Hashable, Sendable, Identifiable {
    /// Red, 0…255.
    var red: Int
    /// Green, 0…255.
    var green: Int
    /// Blue, 0…255.
    var blue: Int

    /// Creates a color from 8-bit channels, clamped to 0…255.
    /// - Parameters:
    ///   - red: Red.
    ///   - green: Green.
    ///   - blue: Blue.
    init(red: Int, green: Int, blue: Int) {
        // Clamped red.
        self.red = min(255, max(0, red))
        // Clamped green.
        self.green = min(255, max(0, green))
        // Clamped blue.
        self.blue = min(255, max(0, blue))
    }

    /// Creates a color from 0…1 channels (values outside the range, from wide-gamut displays, are clamped).
    /// - Parameters:
    ///   - red: Red.
    ///   - green: Green.
    ///   - blue: Blue.
    init(unitRed red: Double, green: Double, blue: Double) {
        // Rounded to the nearest 8-bit step.
        self.init(
            red: Int((red * 255).rounded()), green: Int((green * 255).rounded()), blue: Int((blue * 255).rounded()))
    }

    /// Reads "#RRGGBB" (or "RRGGBB").
    /// - Parameter hex: The text.
    init?(hex: String) {
        // Without the hash.
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        // Six hex digits.
        guard digits.count == 6, let value = Int(digits, radix: 16) else { return nil }
        // Split into channels.
        self.init(red: (value >> 16) & 0xFF, green: (value >> 8) & 0xFF, blue: value & 0xFF)
    }

    /// "#RRGGBB".
    var hex: String { String(format: "#%02X%02X%02X", red, green, blue) }
    /// A stable identity for lists.
    var id: String { hex }
    /// Red, 0…1.
    var unitRed: Double { Double(red) / 255 }
    /// Green, 0…1.
    var unitGreen: Double { Double(green) / 255 }
    /// Blue, 0…1.
    var unitBlue: Double { Double(blue) / 255 }
    /// Whether dark text reads better on it than light text.
    var isLight: Bool { 0.299 * unitRed + 0.587 * unitGreen + 0.114 * unitBlue > 0.6 }
}

/// The ways a color can be copied.
enum ColorFormat: String, CaseIterable, Sendable {
    /// "#1E90FF".
    case hex
    /// "rgb(30, 144, 255)".
    case rgb
    /// "hsl(210, 100%, 56%)".
    case hsl
    /// "oklch(0.652 0.180 250.1)", CSS's perceptual space.
    case oklch
    /// "Color(red: 0.118, green: 0.565, blue: 1.000)".
    case swiftUI
    /// "NSColor(srgbRed: …)".
    case appKit
    /// "UIColor(red: …)".
    case uiKit

    /// The name in menus.
    var label: String {
        // Each format.
        switch self {
        // Hex.
        case .hex: "Hex"
        // RGB.
        case .rgb: "CSS rgb()"
        // HSL.
        case .hsl: "CSS hsl()"
        // OKLCH.
        case .oklch: "CSS oklch()"
        // SwiftUI.
        case .swiftUI: "SwiftUI"
        // AppKit.
        case .appKit: "NSColor"
        // UIKit.
        case .uiKit: "UIColor"
        }
    }

    /// The color written in this format.
    /// - Parameter color: The color.
    func text(for color: PickedColor) -> String {
        // Three decimals for code formats.
        let r = String(format: "%.3f", color.unitRed)
        // Green.
        let g = String(format: "%.3f", color.unitGreen)
        // Blue.
        let b = String(format: "%.3f", color.unitBlue)
        // Each format.
        switch self {
        // Hex.
        case .hex: return color.hex
        // RGB.
        case .rgb: return "rgb(\(color.red), \(color.green), \(color.blue))"
        // HSL.
        case .hsl:
            // Hue, saturation, lightness.
            let (hue, saturation, lightness) = Self.hsl(color)
            // Rounded.
            return
                "hsl(\(Int(hue.rounded())), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%)"
        // OKLCH.
        case .oklch:
            // Lightness, chroma, hue.
            let (lightness, chroma, hue) = Self.oklch(color)
            // CSS's order and precision.
            return String(format: "oklch(%.3f %.3f %.1f)", lightness, chroma, hue)
        // SwiftUI.
        case .swiftUI: return "Color(red: \(r), green: \(g), blue: \(b))"
        // AppKit.
        case .appKit: return "NSColor(srgbRed: \(r), green: \(g), blue: \(b), alpha: 1)"
        // UIKit.
        case .uiKit: return "UIColor(red: \(r), green: \(g), blue: \(b), alpha: 1)"
        }
    }

    /// Hue (0…360), saturation and lightness (0…1).
    /// - Parameter color: The color.
    static func hsl(_ color: PickedColor) -> (Double, Double, Double) {
        // Channels.
        let (r, g, b) = (color.unitRed, color.unitGreen, color.unitBlue)
        // Extremes.
        let high = max(r, g, b)
        // Lowest.
        let low = min(r, g, b)
        // Lightness is their middle.
        let lightness = (high + low) / 2
        // The spread.
        let delta = high - low
        // Gray has no hue or saturation.
        guard delta > 0 else { return (0, 0, lightness) }
        // Saturation.
        let saturation = delta / (1 - abs(2 * lightness - 1))
        // Hue by which channel is highest.
        var hue: Double
        // Red highest.
        if high == r {
            // Between yellow and magenta.
            hue = 60 * ((g - b) / delta).truncatingRemainder(dividingBy: 6)
        } else if high == g {
            // Between cyan and yellow.
            hue = 60 * ((b - r) / delta + 2)
        } else {
            // Between magenta and cyan.
            hue = 60 * ((r - g) / delta + 4)
        }
        // Kept in 0…360.
        if hue < 0 { hue += 360 }
        // Done.
        return (hue, saturation, lightness)
    }

    /// OKLCH lightness (0…1), chroma and hue (0…360), from sRGB.
    /// - Parameter color: The color.
    static func oklch(_ color: PickedColor) -> (Double, Double, Double) {
        // sRGB's curve removed.
        func linear(_ value: Double) -> Double {
            // The standard transfer function.
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        // Linear channels.
        let (r, g, b) = (linear(color.unitRed), linear(color.unitGreen), linear(color.unitBlue))
        // Cone responses, cube-rooted (OKLab's published matrices).
        let l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
        // Medium.
        let m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
        // Short.
        let s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
        // Lightness.
        let lightness = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
        // Green–red axis.
        let a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
        // Blue–yellow axis.
        let bAxis = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        // Chroma.
        let chroma = (a * a + bAxis * bAxis).squareRoot()
        // Grays have no meaningful hue.
        guard chroma >= 0.0005 else { return (lightness, 0, 0) }
        // Hue in degrees.
        var hue = atan2(bAxis, a) * 180 / .pi
        // Kept in 0…360.
        if hue < 0 { hue += 360 }
        // Done.
        return (lightness, chroma, hue)
    }
}

/// The recent colors: newest first, each once, at most twelve.
enum ColorHistory {
    /// How many are kept.
    static let limit = 12

    /// The list with a color added at the front.
    /// - Parameters:
    ///   - color: The new color.
    ///   - list: The list, newest first.
    static func adding(_ color: PickedColor, to list: [PickedColor]) -> [PickedColor] {
        // At the front, without its older copy, cut to the limit.
        Array(([color] + list.filter { $0 != color }).prefix(limit))
    }
}
