// Foundation provides NSDataDetector and JSONSerialization.
import Foundation

/// Something useful to do with a copied piece of text (CLIP-07).
enum SmartAction: Sendable, Equatable, Hashable {
    /// Call a phone number (opens FaceTime or the user's phone handler).
    case call(number: String)
    /// Write an email to an address.
    case email(address: String)
    /// Copy a pretty-printed version of JSON.
    case formatJSON(formatted: String)
    /// Copy the result of an arithmetic expression.
    case calculate(result: String)
    /// Copy a color in another notation.
    case convertColor(hex: String, rgb: String, hsl: String)
    /// Copy a link without tracking parameters (CLIP-05).
    case cleanLink(cleaned: String)
    /// Open a link.
    case openLink(url: String)

    /// The URL the action opens, for the ones that open something.
    var url: URL? {
        // Depends on the action.
        switch self {
        // tel: URL without spaces.
        case .call(let number): return URL(string: "tel:" + number.filter { !$0.isWhitespace })
        // mailto: URL.
        case .email(let address): return URL(string: "mailto:" + address)
        // The link itself.
        case .openLink(let url): return URL(string: url)
        // The rest copy text instead.
        default: return nil
        }
    }

    /// The text the action copies, for the ones that copy something.
    var copiedText: String? {
        // Depends on the action.
        switch self {
        // Formatted JSON.
        case .formatJSON(let formatted): return formatted
        // The result.
        case .calculate(let result): return result
        // The cleaned link.
        case .cleanLink(let cleaned): return cleaned
        // The rest open URLs instead (colors pick a format in the menu).
        default: return nil
        }
    }
}

/// Finds the smart actions for a piece of text (CLIP-07). Pure, so it's easy to test.
enum SmartActions {
    /// Longest text inspected; bigger copies get no smart actions.
    static let maxLength = 100_000

    /// Actions for `text`, most specific first.
    /// - Parameter text: The copied text.
    static func actions(for text: String) -> [SmartAction] {
        // Very large copies: skip the work.
        guard text.count <= maxLength else { return [] }
        // Without surrounding whitespace.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing to do with empty text.
        guard !trimmed.isEmpty else { return [] }
        // Collected actions.
        var result: [SmartAction] = []
        // Links: open, and clean if there's tracking.
        if ClipClassifier.isLink(trimmed) {
            // Mail links become an email action.
            if trimmed.lowercased().hasPrefix("mailto:") {
                // The address part.
                result.append(.email(address: String(trimmed.dropFirst("mailto:".count))))
            } else {
                // Open it.
                result.append(.openLink(url: trimmed))
            }
            // Offer the clean version.
            if let cleaned = LinkCleaner.clean(trimmed) { result.append(.cleanLink(cleaned: cleaned)) }
            // A link is nothing else.
            return result
        }
        // A color literal.
        if let color = ColorLiteral.parse(trimmed) {
            // Every notation.
            return [.convertColor(hex: color.hex, rgb: color.rgbString, hsl: color.hslString)]
        }
        // JSON objects and arrays.
        if let formatted = formattedJSON(trimmed) { result.append(.formatJSON(formatted: formatted)) }
        // Arithmetic.
        if let value = MathEvaluator.evaluate(trimmed) {
            result.append(.calculate(result: MathEvaluator.format(value)))
        }
        // A lone email address.
        if isEmailAddress(trimmed) { result.append(.email(address: trimmed)) }
        // A lone phone number.
        if let number = phoneNumber(trimmed) { result.append(.call(number: number)) }
        // Done.
        return result
    }

    /// Pretty-printed JSON, or nil when the text isn't a JSON object or array.
    /// - Parameter text: Trimmed text.
    static func formattedJSON(_ text: String) -> String? {
        // Objects and arrays only (a bare number is not worth formatting).
        guard let first = text.first, first == "{" || first == "[" else { return nil }
        // Parse.
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])
        else { return nil }
        // Re-serialize with indentation and stable key order.
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
            let formatted = String(data: data, encoding: .utf8)
        else { return nil }
        // Only offer it if it changes something.
        return formatted == text ? nil : formatted
    }

    /// Whether the text is exactly one email address.
    /// - Parameter text: Trimmed text.
    static func isEmailAddress(_ text: String) -> Bool {
        // One "@" with something on both sides, a dot in the domain, no spaces.
        let parts = text.split(separator: "@", omittingEmptySubsequences: false)
        // Exactly two parts.
        guard parts.count == 2, !parts[0].isEmpty, !text.contains(where: \.isWhitespace) else { return false }
        // The domain.
        let domain = parts[1]
        // A dot that isn't first or last.
        guard let dot = domain.lastIndex(of: "."), dot != domain.startIndex, domain.index(after: dot) != domain.endIndex
        else { return false }
        // Looks like an address.
        return true
    }

    /// The phone number when the whole text is one, using the system's data detector.
    /// - Parameter text: Trimmed text.
    static func phoneNumber(_ text: String) -> String? {
        // Phone numbers are short.
        guard text.count <= 32, text.filter(\.isNumber).count >= 6 else { return nil }
        // The system detector.
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
        else { return nil }
        // The whole range.
        let range = NSRange(text.startIndex..., in: text)
        // One match covering all of it.
        guard let match = detector.firstMatch(in: text, options: [], range: range), match.range == range else {
            return nil
        }
        // The number as written.
        return match.phoneNumber
    }
}
