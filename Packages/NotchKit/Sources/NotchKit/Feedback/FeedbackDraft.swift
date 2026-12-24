// Foundation builds the link.
import Foundation
// Observation lets the page's rows share the draft.
import Observation

/// An issue the user is writing (APP-09).
///
/// It ends as a link to GitHub's own form with the text already in it. The user reads it there once more and
/// decides whether to submit it, with their own account.
@MainActor
@Observable
final class FeedbackDraft {
    /// What it's about.
    enum Kind: String, CaseIterable {
        /// Something doesn't work.
        case problem
        /// Something's missing.
        case idea
    }

    /// Where issues go.
    nonisolated static let form = "https://github.com/zakiaminn/BetterNotchOut/issues/new"
    /// The longest link GitHub takes is about 8,000 characters.
    nonisolated static let longestLink = 7_500

    /// What it's about.
    var kind = Kind.problem
    /// The title.
    var title = ""
    /// What happened, or what should be there.
    var details = ""
    /// Whether the report about this Mac goes with it.
    var hasDiagnostics = true

    /// Whether there's enough to open the form.
    var isReady: Bool {
        // A title is all GitHub needs.
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// The whole text of the issue.
    /// - Parameter diagnostics: The report about this Mac.
    func text(diagnostics: String) -> String {
        // What the user wrote.
        var parts = [details.trimmingCharacters(in: .whitespacesAndNewlines)]
        // The report, folded away under it; an idea doesn't need one.
        if hasDiagnostics, kind == .problem {
            // As GitHub's Markdown.
            parts.append(
                "<details>\n<summary>Diagnostics</summary>\n\n```text\n\(diagnostics)\n```\n\n</details>")
        }
        // A blank line between them.
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    /// The link to GitHub's form.
    /// - Parameter text: The issue's text.
    /// - Returns: The link, and whether the text was too long for it and has to be pasted.
    func link(text: String) -> (url: URL, needsPaste: Bool)? {
        // With everything in it.
        if let whole = Self.link(title: title, text: text), whole.absoluteString.count <= Self.longestLink {
            // Fits.
            return (whole, false)
        }
        // With the title only.
        return Self.link(title: String(title.prefix(200)), text: "").map { ($0, true) }
    }

    /// A link to the form with a title and a text.
    /// - Parameters:
    ///   - title: The title.
    ///   - text: The text.
    private static func link(title: String, text: String) -> URL? {
        // GitHub's form.
        var parts = URLComponents(string: form)
        // What it's filled with.
        parts?.queryItems = [
            // One line.
            URLQueryItem(name: "title", value: title.trimmingCharacters(in: .whitespacesAndNewlines))
        ]
        // The text, if it goes along.
        if !text.isEmpty { parts?.queryItems?.append(URLQueryItem(name: "body", value: text)) }
        // As it goes into the link.
        let query = parts?.percentEncodedQuery
        // A plus sign would arrive as a space.
        parts?.percentEncodedQuery = query?.replacingOccurrences(of: "+", with: "%2B")
        // Ready.
        return parts?.url
    }
}
