// Foundation trims text.
import Foundation

/// Puts a recognizer's pieces together into what was said (INP-10).
///
/// Recognizers first guess, then settle: the guesses for the latest words keep changing until
/// they're final.
struct Transcript: Equatable, Sendable {
    /// Words that won't change any more.
    private(set) var settled = ""
    /// The latest guess for what comes after them.
    private(set) var guess = ""

    /// Everything so far.
    var text: String {
        // Both, with one space between.
        Self.join(settled, guess)
    }

    /// Takes a piece.
    /// - Parameters:
    ///   - piece: The words, for the part after what's settled.
    ///   - isFinal: Whether they won't change any more.
    mutating func add(_ piece: String, isFinal: Bool) {
        // Some recognizers repeat everything from the start, others only what's new.
        let new = Self.trim(piece.hasPrefix(settled) ? String(piece.dropFirst(settled.count)) : piece)
        // Still a guess.
        guard isFinal else {
            // Replaces the last one.
            guess = new
            // Not settled.
            return
        }
        // Settled; an empty final piece keeps the guess, since something was heard.
        settled = Self.join(settled, new.isEmpty ? guess : new)
        // Nothing open.
        guess = ""
    }

    /// Joins two pieces with one space.
    /// - Parameters:
    ///   - first: The first.
    ///   - second: The second.
    private static func join(_ first: String, _ second: String) -> String {
        // Without spaces of their own, and without empty ones.
        [trim(first), trim(second)].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Text without spaces around it.
    /// - Parameter text: The text.
    private static func trim(_ text: String) -> String {
        // Both ends.
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
