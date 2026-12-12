// Foundation provides the locale.
import Foundation
// Translate knows the languages' names.
import Translate

/// "translate good morning to french": text and the language wanted.
struct TranslationQuery: Equatable, Sendable {
    /// The text to translate.
    var text: String
    /// The language's identifier, or nil for the usual one.
    var target: String?

    /// Reads a line of text, or gives nil when it doesn't ask for a translation.
    ///
    /// Either it starts with "translate", or it ends in "to French" or "in French".
    /// - Parameters:
    ///   - text: What was typed.
    ///   - locale: The user's locale, for language names.
    init?(_ text: String, locale: Locale = .current) {
        // Without spaces around it.
        var text = text.trimmingCharacters(in: .whitespaces)
        // The command's word, in English and in the user's language.
        let words = ["translate", String(localized: "translate", bundle: .module).lowercased()]
        // Asked for by name.
        let asked = words.first { text.lowercased().hasPrefix($0 + " ") }
        // Without that word.
        if let asked { text = String(text.dropFirst(asked.count)).trimmingCharacters(in: .whitespaces) }
        // "… to French".
        if let (rest, target) = Self.target(in: text, locale: locale) {
            // Both known.
            self.text = rest
            // The language.
            self.target = target
        } else if asked != nil, !text.isEmpty {
            // Into the usual language.
            self.text = text
            // Not named.
            target = nil
        } else {
            // Something else.
            return nil
        }
    }

    /// Splits "good morning to french" into its text and language.
    /// - Parameters:
    ///   - text: What was typed.
    ///   - locale: The user's locale.
    private static func target(in text: String, locale: Locale) -> (String, String)? {
        // The last joiner with something before it.
        for joiner in [" to ", " in ", " into "] {
            // Where it is.
            guard let range = text.range(of: joiner, options: [.backwards, .caseInsensitive]),
                range.lowerBound > text.startIndex,
                let language = TextTranslation.language(named: String(text[range.upperBound...]), locale: locale)
            else { continue }
            // Both parts.
            return (String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces), language)
        }
        // No language named.
        return nil
    }
}
