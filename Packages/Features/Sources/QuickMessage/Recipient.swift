// Foundation provides string trimming and regular expressions.
import Foundation

/// Who a quick message goes to, as typed (HOME-11).
enum Recipient: Equatable, Sendable {
    /// A phone number: digits, with a leading "+" when one was typed.
    case phone(String)
    /// An email address.
    case email(String)
    /// Anything else, looked up as a contact's name.
    case name(String)

    /// The fewest and most digits a phone number can have (short codes up to E.164's limit).
    static let digitRange = 3...15
    /// Characters people type in phone numbers besides digits.
    static let phonePunctuation = CharacterSet(charactersIn: " -().\u{00A0}")

    /// Reads typed text; nil when it's blank.
    /// - Parameter text: What the user typed in the "To" field.
    static func parse(_ text: String) -> Recipient? {
        // Drop surrounding spaces.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing typed.
        guard !trimmed.isEmpty else { return nil }
        // An email: something@something.something, no spaces.
        if trimmed.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil {
            // Addresses are case-insensitive; Messages matches them lowercased.
            return .email(trimmed.lowercased())
        }
        // A phone number, if it reads as one.
        if let phone = normalizedPhone(trimmed) {
            // Digits only.
            return .phone(phone)
        }
        // Otherwise it's a name to look up.
        return .name(trimmed)
    }

    /// The number with punctuation removed ("+1 (555) 010-9999" → "+15550109999"), or nil when
    /// the text isn't a phone number.
    /// - Parameter text: Trimmed text.
    static func normalizedPhone(_ text: String) -> String? {
        // A leading plus marks an international number.
        let hasPlus = text.hasPrefix("+")
        // The rest after the plus.
        let body = hasPlus ? text.dropFirst() : Substring(text)
        // Only digits and phone punctuation are allowed.
        let allowed = CharacterSet.decimalDigits.union(phonePunctuation)
        // Anything else (letters, a second plus) means it's not a number.
        guard body.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        // The ASCII digits.
        let digits = body.filter { $0.isASCII && $0.isNumber }
        // Every digit must be ASCII, and the count must be plausible.
        guard digits.count == body.filter(\.isNumber).count, digitRange.contains(digits.count) else { return nil }
        // Plus and digits.
        return (hasPlus ? "+" : "") + digits
    }

    /// The phone number or email to send to, or nil for a name that still needs looking up.
    var handle: String? {
        // Pick by kind.
        switch self {
        // A number.
        case .phone(let number): number
        // An address.
        case .email(let address): address
        // A name has no handle of its own.
        case .name: nil
        }
    }
}
