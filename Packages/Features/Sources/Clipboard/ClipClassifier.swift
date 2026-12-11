// Foundation provides URL and string handling.
import Foundation

/// Decides a capture's kind and the short text shown for it in lists.
enum ClipClassifier {
    /// Longest preview stored, in characters; the full text is kept separately.
    static let previewLength = 300

    /// The kind of a capture.
    /// - Parameter capture: The capture.
    static func kind(of capture: ClipCapture) -> ClipKind {
        // Files win: Finder also puts the names on the pasteboard as text.
        if !capture.fileURLs.isEmpty { return .file }
        // Text decides between link, color and text.
        if let text = capture.plainText {
            // Without surrounding whitespace.
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            // A single link.
            if isLink(trimmed) { return .link }
            // A color literal.
            if ColorLiteral.parse(trimmed) != nil { return .color }
            // Plain text (images that also carry text, like a spreadsheet range, stay text).
            return .text
        }
        // A bare URL type without text.
        if capture.representations.contains(where: { $0.type == ClipTypes.url }) { return .link }
        // Otherwise it's a picture (the watcher only keeps known types).
        return .image
    }

    /// Whether text is exactly one web or mail link.
    /// - Parameter text: Trimmed text.
    static func isLink(_ text: String) -> Bool {
        // Links have no whitespace inside.
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return false }
        // Must parse.
        guard let url = URL(string: text), let scheme = url.scheme?.lowercased() else { return false }
        // Web links need a host.
        if scheme == "http" || scheme == "https" { return url.host?.isEmpty == false }
        // Mail links need an address.
        if scheme == "mailto" { return text.count > "mailto:".count }
        // Other schemes don't count as links here.
        return false
    }

    /// The list text for a capture.
    /// - Parameters:
    ///   - capture: The capture.
    ///   - kind: Its kind.
    static func preview(of capture: ClipCapture, kind: ClipKind) -> String {
        // Depends on the kind.
        switch kind {
        // Files: their names, comma-separated.
        case .file:
            // Last path components.
            return capture.fileURLs.map(\.lastPathComponent).joined(separator: ", ")
        // Images: no text; the list shows a thumbnail.
        case .image:
            // Empty preview.
            return ""
        // Text-like kinds: the text, tidied.
        case .text, .link, .color:
            // The text, or a URL type's string.
            let text =
                capture.plainText
                ?? capture.representations.first { $0.type == ClipTypes.url }.flatMap {
                    String(data: $0.data, encoding: .utf8)
                } ?? ""
            // Tidied and shortened.
            return tidy(text)
        }
    }

    /// Collapses whitespace runs and shortens text for one or two list lines.
    /// - Parameter text: The text.
    static func tidy(_ text: String) -> String {
        // Only the first part matters for a preview.
        let head = text.prefix(previewLength * 4)
        // Split on any whitespace, dropping empties, and rejoin with single spaces.
        let collapsed = head.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        // Short enough already.
        guard collapsed.count > previewLength else { return collapsed }
        // Cut and mark the cut.
        return String(collapsed.prefix(previewLength)) + "…"
    }
}
