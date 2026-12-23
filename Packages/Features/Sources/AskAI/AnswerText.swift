// Foundation reads Markdown.
import Foundation

/// A part of an answer.
struct AnswerPart: Equatable, Identifiable {
    /// Its place.
    let id: Int
    /// The text.
    let text: String
    /// Whether it's code, to be shown as it is.
    let isCode: Bool
}

/// Takes an answer apart for showing.
enum AnswerText {
    /// Splits an answer into words and blocks of code. Works on half an answer as well.
    /// - Parameter answer: The answer.
    static func parts(of answer: String) -> [AnswerPart] {
        // What's found.
        var parts: [AnswerPart] = []
        // The part under way.
        var lines: [Substring] = []
        // The marks around the code we're in; nil outside.
        var fence: Substring?
        /// Ends a part.
        func close() {
            // Together again.
            let text = lines.joined(separator: "\n")
            // Code keeps its spaces.
            let trimmed = fence == nil ? text.trimmingCharacters(in: .whitespacesAndNewlines) : text
            // Nothing in it.
            if !trimmed.isEmpty { parts.append(AnswerPart(id: parts.count, text: trimmed, isCode: fence != nil)) }
            // The next one.
            lines = []
        }
        // Line by line.
        for line in answer.split(separator: "\n", omittingEmptySubsequences: false) {
            // The marks it begins with.
            let marks = line.drop { $0 == " " }.prefix { $0 == "`" }
            // Code begins.
            if fence == nil, marks.count >= 3 {
                // What came before.
                close()
                // Until as many come again; the language after them isn't shown.
                fence = marks
            } else if let open = fence, marks.count >= open.count, line.allSatisfy({ $0 == "`" || $0.isWhitespace }) {
                // Code ends.
                close()
                // Outside again.
                fence = nil
            } else {
                // More of the same.
                lines.append(line)
            }
        }
        // The last one.
        close()
        // All.
        return parts
    }

    /// Words with bold, code and links.
    /// - Parameter text: The Markdown.
    static func styled(_ text: String) -> AttributedString {
        // Line breaks stay; anything it can't read is shown as it is.
        (try? AttributedString(
            markdown: text,
            options: .init(
                interpretedSyntax: .inlineOnlyPreservingWhitespace, failurePolicy: .returnPartiallyParsedIfPossible)))
            ?? AttributedString(text)
    }

    /// Whether a link in an answer may be opened: only to the web.
    /// - Parameter url: The link.
    static func isAllowed(_ url: URL) -> Bool {
        // Nothing that starts an app or opens a file.
        ["https", "http"].contains(url.scheme?.lowercased() ?? "") && url.host()?.isEmpty == false
    }
}
