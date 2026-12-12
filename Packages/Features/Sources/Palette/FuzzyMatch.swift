// Foundation folds case and accents.
import Foundation

/// How well something typed matches a name. Pure, so it's unit-tested.
///
/// From best to worst: the whole name, its start, the start of a later word, the first letters of
/// its words ("vsc" for "Visual Studio Code"), text inside it, and letters in order anywhere.
enum FuzzyMatch {
    /// Text as it's compared: no case, no accents, no width differences.
    /// - Parameter text: The text.
    static func folded(_ text: String) -> String {
        // The user's language decides (Turkish "i").
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    /// A score from 0 to 1, or nil when it doesn't match.
    /// - Parameters:
    ///   - query: What was typed, folded.
    ///   - name: The name, folded.
    static func score(_ query: String, in name: String) -> Double? {
        // Nothing typed or nothing to match.
        guard !query.isEmpty, !name.isEmpty else { return nil }
        // Exactly it.
        if query == name { return 1 }
        // A shorter name is a closer match.
        let closeness = Double(query.count) / Double(max(name.count, query.count)) * 0.05
        // Its start.
        if name.hasPrefix(query) { return 0.9 + closeness }
        // Its words.
        let words = name.split { !$0.isLetter && !$0.isNumber }
        // A later word's start, and whatever follows ("studio co").
        if let range = name.range(of: query), words.contains(where: { $0.startIndex == range.lowerBound }) {
            // Good.
            return 0.8 + closeness
        }
        // Several words typed, each starting a word of the name ("vis code").
        let typed = query.split(separator: " ")
        // In any order.
        if typed.count > 1, typed.allSatisfy({ part in words.contains { $0.hasPrefix(part) } }) {
            // Nearly as good.
            return 0.75 + closeness
        }
        // First letters.
        if query.count > 1, String(words.compactMap(\.first)).hasPrefix(query) { return 0.7 + closeness }
        // Inside a word.
        if name.contains(query) { return 0.5 + closeness }
        // Letters in order, only for longer queries: two letters match nearly everything.
        guard query.count > 2, let spread = spread(of: query, in: name) else { return nil }
        // Closer together is better; far apart isn't a match at all.
        return spread <= query.count * 2 ? 0.2 + 0.2 * Double(query.count) / Double(spread) + closeness : nil
    }

    /// How many characters of the name the letters typed stretch over, or nil when they aren't all
    /// there in order. The first letter must start a word, so "ote" doesn't find "Voice Memos".
    /// - Parameters:
    ///   - query: The letters.
    ///   - name: The name.
    private static func spread(of query: String, in name: String) -> Int? {
        // Indexable.
        let letters = Array(query)
        // Indexable.
        let characters = Array(name)
        // The shortest stretch.
        var best: Int?
        // From each word's start.
        for start in characters.indices where characters[start] == letters[0] {
            // Not in the middle of a word.
            guard start == 0 || !(characters[start - 1].isLetter || characters[start - 1].isNumber) else { continue }
            // The next letter to find.
            var next = 1
            // Along the name.
            var index = start + 1
            // Until it ends or all are found.
            while index < characters.count, next < letters.count {
                // Found one.
                if characters[index] == letters[next] { next += 1 }
                // On.
                index += 1
            }
            // All there.
            if next == letters.count { best = min(best ?? .max, index - start) }
        }
        // The shortest.
        return best
    }
}
