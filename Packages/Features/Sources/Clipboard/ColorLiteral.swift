// Foundation provides scanning helpers.
import Foundation

/// A color written as text: `#f80`, `#ff8800`, `#ff8800cc`, `rgb(255, 136, 0)`, `rgba(…)`,
/// `hsl(32, 100%, 50%)` or `hsla(…)` (CLIP-07).
struct ColorLiteral: Sendable, Equatable {
    /// Red, 0–1.
    var red: Double
    /// Green, 0–1.
    var green: Double
    /// Blue, 0–1.
    var blue: Double
    /// Opacity, 0–1.
    var alpha: Double

    /// Parses a color literal, or returns nil.
    /// - Parameter text: The text, already trimmed.
    static func parse(_ text: String) -> ColorLiteral? {
        // Case doesn't matter.
        let lower = text.lowercased()
        // Hex form.
        if lower.hasPrefix("#") { return parseHex(String(lower.dropFirst())) }
        // Functional forms.
        for prefix in ["rgba(", "rgb(", "hsla(", "hsl("] where lower.hasPrefix(prefix) && lower.hasSuffix(")") {
            // The arguments between the parentheses.
            let inner = lower.dropFirst(prefix.count).dropLast()
            // Split on commas, spaces and slashes (CSS allows `rgb(255 0 0 / 50%)`).
            let parts = inner.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "/" }).map(String.init)
            // RGB or HSL.
            return prefix.hasPrefix("rgb") ? parseRGB(parts) : parseHSL(parts)
        }
        // Not a color.
        return nil
    }

    /// Parses 3, 4, 6 or 8 hex digits.
    /// - Parameter digits: The digits without `#`.
    private static func parseHex(_ digits: String) -> ColorLiteral? {
        // Only hex digits.
        guard digits.allSatisfy(\.isHexDigit) else { return nil }
        // Expand short forms (f80 → ff8800).
        let full: String
        // By length.
        switch digits.count {
        // #rgb and #rgba: double each digit.
        case 3, 4: full = digits.map { "\($0)\($0)" }.joined()
        // #rrggbb and #rrggbbaa: as is.
        case 6, 8: full = digits
        // Anything else isn't a color.
        default: return nil
        }
        // The packed value.
        guard let value = UInt64(full, radix: 16) else { return nil }
        // Whether alpha is present.
        let hasAlpha = full.count == 8
        // Shift so RGB sits in the low 24 bits plus optional alpha.
        let rgb = hasAlpha ? value >> 8 : value
        // Channel helper.
        func channel(_ shift: UInt64) -> Double { Double((rgb >> shift) & 0xff) / 255 }
        // Build it.
        return ColorLiteral(
            red: channel(16), green: channel(8), blue: channel(0), alpha: hasAlpha ? Double(value & 0xff) / 255 : 1)
    }

    /// Parses `rgb()` arguments.
    /// - Parameter parts: The arguments.
    private static func parseRGB(_ parts: [String]) -> ColorLiteral? {
        // Three channels and an optional alpha.
        guard parts.count == 3 || parts.count == 4 else { return nil }
        // Each channel is 0–255 or a percentage.
        let channels = parts.prefix(3).map { part -> Double? in
            // Percent form.
            if part.hasSuffix("%") { return Double(part.dropLast()).map { $0 / 100 } }
            // Number form.
            return Double(part).map { $0 / 255 }
        }
        // All must parse and be in range.
        guard channels.allSatisfy({ $0.map { (0...1).contains($0) } ?? false }) else { return nil }
        // Alpha, if present.
        let alpha = parts.count == 4 ? parseAlpha(parts[3]) : 1
        // Must parse.
        guard let alpha else { return nil }
        // Build it (the guard above proved each channel non-nil).
        return ColorLiteral(red: channels[0] ?? 0, green: channels[1] ?? 0, blue: channels[2] ?? 0, alpha: alpha)
    }

    /// Parses `hsl()` arguments.
    /// - Parameter parts: The arguments.
    private static func parseHSL(_ parts: [String]) -> ColorLiteral? {
        // Hue, saturation, lightness and an optional alpha.
        guard parts.count == 3 || parts.count == 4 else { return nil }
        // Hue in degrees (an optional "deg" suffix).
        guard let hue = Double(parts[0].replacingOccurrences(of: "deg", with: "")) else { return nil }
        // Saturation and lightness are percentages.
        guard parts[1].hasSuffix("%"), parts[2].hasSuffix("%"),
            let saturation = Double(parts[1].dropLast()), let lightness = Double(parts[2].dropLast()),
            (0...100).contains(saturation), (0...100).contains(lightness)
        else { return nil }
        // Alpha, if present.
        guard let alpha = parts.count == 4 ? parseAlpha(parts[3]) : 1 else { return nil }
        // HSL → RGB (CSS Color 4 algorithm).
        let s = saturation / 100
        // Lightness as a fraction.
        let l = lightness / 100
        // Chroma helper for each channel.
        func f(_ n: Double) -> Double {
            // Position on the hue wheel for this channel.
            let k = (n + hue / 30).truncatingRemainder(dividingBy: 12)
            // Amplitude.
            let a = s * min(l, 1 - l)
            // The channel value.
            return l - a * max(-1, min(k - 3, 9 - k, 1))
        }
        // Build it.
        return ColorLiteral(red: f(0), green: f(8), blue: f(4), alpha: alpha)
    }

    /// Parses an alpha value (0–1 or a percentage).
    /// - Parameter part: The text.
    private static func parseAlpha(_ part: String) -> Double? {
        // Percent or plain.
        let value = part.hasSuffix("%") ? Double(part.dropLast()).map { $0 / 100 } : Double(part)
        // In range only.
        guard let value, (0...1).contains(value) else { return nil }
        // Valid.
        return value
    }

    /// `#RRGGBB` (or `#RRGGBBAA` when translucent), uppercase.
    var hex: String {
        // Channel to two hex digits.
        func byte(_ value: Double) -> String { String(format: "%02X", Int((value * 255).rounded())) }
        // Join the channels.
        let rgb = "#" + byte(red) + byte(green) + byte(blue)
        // Add alpha only when it matters.
        return alpha < 1 ? rgb + byte(alpha) : rgb
    }

    /// `rgb(r, g, b)` or `rgba(r, g, b, a)`.
    var rgbString: String {
        // Channel to 0–255.
        func byte(_ value: Double) -> Int { Int((value * 255).rounded()) }
        // Opaque form.
        if alpha >= 1 { return "rgb(\(byte(red)), \(byte(green)), \(byte(blue)))" }
        // Translucent form.
        return "rgba(\(byte(red)), \(byte(green)), \(byte(blue)), \(String(format: "%.2g", alpha)))"
    }

    /// `hsl(h, s%, l%)`.
    var hslString: String {
        // Largest channel.
        let maxValue = max(red, green, blue)
        // Smallest channel.
        let minValue = min(red, green, blue)
        // Lightness.
        let lightness = (maxValue + minValue) / 2
        // Spread between them.
        let delta = maxValue - minValue
        // Saturation (zero for greys).
        let saturation = delta == 0 ? 0 : delta / (1 - abs(2 * lightness - 1))
        // Hue in degrees.
        var hue: Double
        // Depends on the largest channel.
        if delta == 0 {
            // Grey: no hue.
            hue = 0
        } else if maxValue == red {
            // Red sector.
            hue = 60 * ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        } else if maxValue == green {
            // Green sector.
            hue = 60 * ((blue - red) / delta + 2)
        } else {
            // Blue sector.
            hue = 60 * ((red - green) / delta + 4)
        }
        // Keep it positive.
        if hue < 0 { hue += 360 }
        // Format it.
        return "hsl(\(Int(hue.rounded())), \(Int((saturation * 100).rounded()))%, \(Int((lightness * 100).rounded()))%)"
    }
}
