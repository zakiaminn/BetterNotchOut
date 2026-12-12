// Foundation provides String.
import Foundation

/// A snippet that replaces an abbreviation as it's typed (CLIP-10).
struct Expansion: Sendable, Equatable {
    /// What the user types, e.g. ";addr".
    var abbreviation: String
    /// What replaces it.
    var text: String
}

/// Watches typed characters and spots abbreviations (CLIP-10). Pure, so it's easy to test.
///
/// It keeps only the last few typed characters (never a log of what was typed), and forgets them on
/// any key that moves the caret or changes apps.
struct ExpansionMatcher: Sendable {
    /// The snippets, longest abbreviation first so ";addr2" wins over ";addr".
    private(set) var expansions: [Expansion] = []
    /// The recent characters.
    private var buffer: [Character] = []
    /// How many characters to keep: the longest abbreviation.
    private var capacity = 0

    /// Creates a matcher.
    /// - Parameter expansions: The snippets with abbreviations.
    init(expansions: [Expansion] = []) {
        // Install them.
        setExpansions(expansions)
    }

    /// Replaces the snippets.
    /// - Parameter expansions: The snippets; ones without an abbreviation are ignored.
    mutating func setExpansions(_ expansions: [Expansion]) {
        // Drop empty abbreviations and sort longest first.
        self.expansions = expansions.filter { !$0.abbreviation.isEmpty }.sorted {
            $0.abbreviation.count > $1.abbreviation.count
        }
        // Keep just enough history.
        capacity = self.expansions.first?.abbreviation.count ?? 0
        // Trim what's there.
        trim()
    }

    /// Forgets the typed characters (caret moved, app changed, secure input started).
    mutating func reset() {
        // Empty.
        buffer.removeAll()
    }

    /// Records typed text and returns the snippet to expand, if an abbreviation just completed.
    ///
    /// An abbreviation matches only at the start of a word: the character before it must be a
    /// space, punctuation or nothing, so "xaddr" doesn't expand ";addr"-style abbreviations that
    /// start with a letter.
    /// - Parameter characters: What the key produced.
    mutating func type(_ characters: String) -> Expansion? {
        // Nothing to do without snippets.
        guard capacity > 0 else { return nil }
        // Append and keep one extra character for the word-boundary check.
        buffer.append(contentsOf: characters)
        // Bound the memory.
        trim()
        // Check each snippet, longest first.
        for expansion in expansions {
            // The abbreviation's characters.
            let abbreviation = Array(expansion.abbreviation)
            // Long enough history?
            guard buffer.count >= abbreviation.count else { continue }
            // The tail must match.
            guard Array(buffer.suffix(abbreviation.count)) == abbreviation else { continue }
            // The character before, if any, must end a word.
            let beforeIndex = buffer.count - abbreviation.count - 1
            // Word-boundary check (only matters when the abbreviation starts with a letter or digit).
            if beforeIndex >= 0, let first = abbreviation.first, first.isLetter || first.isNumber {
                // A letter or digit before means we're inside a word.
                let before = buffer[beforeIndex]
                // Skip.
                if before.isLetter || before.isNumber { continue }
            }
            // Matched: forget the buffer so the replacement isn't matched again.
            buffer.removeAll()
            // Expand.
            return expansion
        }
        // No match.
        return nil
    }

    /// Records a backspace.
    mutating func deleteBackward() {
        // Drop the last character, if any.
        if !buffer.isEmpty { buffer.removeLast() }
    }

    /// Drops characters beyond the capacity (plus one for the boundary check).
    private mutating func trim() {
        // Too long?
        let excess = buffer.count - (capacity + 1)
        // Drop from the front.
        if excess > 0 { buffer.removeFirst(excess) }
    }
}
