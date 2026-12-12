// Foundation provides string trimming.
import Foundation

/// Builds the AppleScript that saves a quick note to Apple Notes (CAL-09).
///
/// The note's text is turned into the HTML Notes keeps its bodies in (each line a `<div>`), then
/// escaped for an AppleScript string, so no typed character can end the string or change the
/// script.
enum NotesScript {
    /// The folder used when the setting is blank.
    static let defaultFolder = "Notes"

    /// The script that adds a note to a folder of the default Notes account, making the folder if
    /// it doesn't exist.
    /// - Parameters:
    ///   - text: The note's text; its first line becomes the note's title.
    ///   - folder: The folder's name; blank means "Notes".
    static func make(text: String, folder: String) -> String {
        // The folder's name, or the default.
        let trimmedFolder = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        // As an AppleScript string literal.
        let folderLiteral = quoted(trimmedFolder.isEmpty ? defaultFolder : trimmedFolder)
        // The body as Notes HTML, as an AppleScript string literal.
        let bodyLiteral = quoted(htmlBody(text))
        // The script: find or make the folder, then add the note to it.
        return """
            tell application "Notes"
            tell default account
            if not (exists folder \(folderLiteral)) then make new folder with properties {name:\(folderLiteral)}
            make new note at folder \(folderLiteral) with properties {body:\(bodyLiteral)}
            end tell
            end tell
            """
    }

    /// The text as Notes HTML: `&`, `<` and `>` escaped, each line in its own `<div>`, blank lines
    /// as `<div><br></div>`, and surrounding blank lines dropped.
    /// - Parameter text: The note's text.
    static func htmlBody(_ text: String) -> String {
        // Drop blank lines and spaces around the whole note.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Split on every kind of line break (\n, \r\n, \r, U+2028…).
        let lines = trimmed.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        // One div per line.
        return lines.map { line in
            // Blank lines keep their height with a line break.
            line.isEmpty ? "<div><br></div>" : "<div>\(escapingHTML(String(line)))</div>"
        }.joined()
    }

    /// Escapes the characters HTML treats as markup.
    /// - Parameter text: Plain text.
    static func escapingHTML(_ text: String) -> String {
        // Ampersands first, so the entities added below aren't escaped again.
        text.replacingOccurrences(of: "&", with: "&amp;")
            // Tags can't start.
            .replacingOccurrences(of: "<", with: "&lt;")
            // Or end.
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    /// The text as an AppleScript string literal, quotes included: backslashes and double quotes
    /// are escaped, and line breaks and tabs become `\n`, `\r` and `\t`, so the literal is always
    /// one line.
    /// - Parameter text: Any text.
    static func quoted(_ text: String) -> String {
        // The escaped characters so far.
        var result = "\""
        // One character at a time.
        for character in text {
            // Pick the escape, if it needs one.
            switch character {
            // A backslash would start an escape.
            case "\\": result += "\\\\"
            // A quote would end the string.
            case "\"": result += "\\\""
            // A tab.
            case "\t": result += "\\t"
            // A carriage return on its own.
            case "\r": result += "\\r"
            // Any other line break (\n, \r\n, U+2028…) becomes a line feed.
            case _ where character.isNewline: result += "\\n"
            // Everything else is safe as it is.
            default: result.append(character)
            }
        }
        // Close the string.
        return result + "\""
    }
}
