// Foundation provides Data and URL.
import Foundation

/// Why the Obsidian card can't show or change a note (HOME-05).
enum ObsidianError: Error, Equatable, Sendable {
    /// No vault or no note chosen yet.
    case notConfigured
    /// The note's path leads outside the vault (a "../" path or a link elsewhere).
    case outsideVault
    /// The chosen file isn't a Markdown note.
    case notMarkdown
    /// The note isn't there any more.
    case missing
    /// The note couldn't be read (permissions, a folder in its place).
    case unreadable
    /// The note is too large to show on a card.
    case tooLarge
    /// The checkbox's line changed since the card read it, so nothing was written.
    case lineChanged
    /// Writing the note failed.
    case writeFailed

    /// A short sentence for the card.
    var message: String {
        // One sentence per case.
        switch self {
        // Not set up.
        case .notConfigured: String(localized: "Choose a vault and a note in Settings → Obsidian.", bundle: .module)
        // Escapes the vault.
        case .outsideVault: String(localized: "The note isn't inside the vault.", bundle: .module)
        // Not Markdown.
        case .notMarkdown: String(localized: "Choose a Markdown (.md) note.", bundle: .module)
        // Gone.
        case .missing: String(localized: "The note isn't there any more.", bundle: .module)
        // Can't read.
        case .unreadable: String(localized: "The note couldn't be read.", bundle: .module)
        // Too big.
        case .tooLarge: String(localized: "The note is too large for a card.", bundle: .module)
        // Changed underneath.
        case .lineChanged:
            String(localized: "That line changed in the meantime, so it was left alone. Try again.", bundle: .module)
        // Write failed.
        case .writeFailed: String(localized: "The note couldn't be saved.", bundle: .module)
        }
    }
}

/// One `- [ ]` or `- [x]` line of a note.
struct ObsidianTask: Equatable, Identifiable, Sendable {
    /// The line's index in the note, from 0.
    let line: Int
    /// The line's bytes as read, without its line feed (a Windows "\r" stays), so a change made
    /// meanwhile can be noticed before writing.
    let original: [UInt8]
    /// Where the mark (" ", "x" or "X") sits in the line, in bytes.
    let markOffset: Int
    /// Whether the box is ticked.
    let isDone: Bool
    /// The words after the box.
    let text: String
    /// How deeply it's nested under other tasks, from 0.
    let depth: Int

    /// The line index identifies a task within one reading of the note.
    var id: Int {
        // Unique per line.
        line
    }
}

/// Finds the checkboxes in a note and ticks them, one byte at a time.
///
/// Works on the raw bytes so every other byte of the file, line endings and odd encodings
/// included, is written back exactly as it was read.
enum ObsidianNote {
    /// A line feed.
    private static let newline: UInt8 = 0x0A
    /// A carriage return, left at the end of lines in Windows files.
    private static let carriageReturn: UInt8 = 0x0D
    /// A space.
    private static let space: UInt8 = 0x20
    /// A tab.
    private static let tab: UInt8 = 0x09
    /// The mark written for a ticked box.
    private static let tickedMark = UInt8(ascii: "x")

    /// The byte ranges of every line, without their line feeds.
    /// - Parameter bytes: The note.
    static func lineRanges(_ bytes: [UInt8]) -> [Range<Int>] {
        // Ranges so far.
        var ranges: [Range<Int>] = []
        // Where the current line starts.
        var start = 0
        // Every byte.
        for index in bytes.indices where bytes[index] == newline {
            // A line ends here.
            ranges.append(start..<index)
            // The next starts after the line feed.
            start = index + 1
        }
        // The last line, which may be empty after a final line feed.
        ranges.append(start..<bytes.count)
        // Every line.
        return ranges
    }

    /// Every checkbox in a note, skipping front matter and fenced code blocks.
    /// - Parameter data: The note's contents.
    static func tasks(in data: Data) -> [ObsidianTask] {
        // The raw bytes.
        let bytes = [UInt8](data)
        // Found so far.
        var tasks: [ObsidianTask] = []
        // The open code fence's character and length, while inside one.
        var fence: (character: UInt8, length: Int)?
        // Whether reading is inside the YAML front matter.
        var inFrontMatter = false
        // The indents of the tasks that enclose the current line, for nesting.
        var indents: [Int] = []
        // Line by line.
        for (index, range) in lineRanges(bytes).enumerated() {
            // The line without a trailing "\r".
            let content = trimmingCarriageReturn(bytes[range])
            // A note that starts with "---" has front matter until the next "---" or "...".
            if index == 0, isLine(content, "---") {
                // Inside it.
                inFrontMatter = true
                // Next line.
                continue
            }
            // Within the front matter.
            if inFrontMatter {
                // Its end.
                if isLine(content, "---") || isLine(content, "...") { inFrontMatter = false }
                // Nothing in it is a task.
                continue
            }
            // A fence line opens or closes a code block.
            if let marker = fenceMarker(content) {
                // Inside one already?
                if let open = fence {
                    // Only a bare fence of the same kind, at least as long, closes it.
                    if marker.character == open.character, marker.length >= open.length, marker.isBare { fence = nil }
                } else {
                    // Opens one.
                    fence = (marker.character, marker.length)
                }
                // A fence line isn't a task.
                continue
            }
            // Code isn't tasks.
            if fence != nil { continue }
            // A task line?
            guard let found = task(in: content, lineStart: range.lowerBound) else {
                // A line at the margin ends any nesting; indented lines and blank lines don't.
                if let first = content.first, first != space, first != tab { indents.removeAll() }
                // Next line.
                continue
            }
            // Drop enclosing tasks this one isn't indented under.
            while let last = indents.last, last >= found.indent { indents.removeLast() }
            // The task.
            tasks.append(
                ObsidianTask(
                    line: index, original: Array(bytes[range]), markOffset: found.markOffset, isDone: found.isDone,
                    text: found.text, depth: indents.count))
            // It may enclose the next ones.
            indents.append(found.indent)
        }
        // Every task, in order.
        return tasks
    }

    /// The note with one task's box flipped, after checking its line is unchanged.
    /// - Parameters:
    ///   - task: The task, as read earlier.
    ///   - data: The note as it is now.
    /// - Returns: The new contents; only the mark byte differs.
    static func toggling(_ task: ObsidianTask, in data: Data) throws(ObsidianError) -> Data {
        // The raw bytes.
        var bytes = [UInt8](data)
        // Every line now.
        let ranges = lineRanges(bytes)
        // The line must still exist.
        guard task.line < ranges.count else { throw .lineChanged }
        // Where it is now.
        let range = ranges[task.line]
        // And read exactly as before.
        guard Array(bytes[range]) == task.original else { throw .lineChanged }
        // The mark's position in the file.
        let position = range.lowerBound + task.markOffset
        // Still inside the line (it always is when the line matched).
        guard range.contains(position) else { throw .lineChanged }
        // Ticked becomes a space; a space becomes "x".
        bytes[position] = task.isDone ? space : tickedMark
        // The new contents.
        return Data(bytes)
    }

    /// A line's bytes without a trailing carriage return.
    /// - Parameter line: The line.
    private static func trimmingCarriageReturn(_ line: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        // Drop one "\r" at the end.
        line.last == carriageReturn ? line.dropLast() : line
    }

    /// Whether a line is exactly some ASCII text, ignoring spaces after it.
    /// - Parameters:
    ///   - line: The line.
    ///   - text: The text, such as "---".
    private static func isLine(_ line: ArraySlice<UInt8>, _ text: String) -> Bool {
        // Trailing spaces and tabs don't count.
        var trimmed = line
        // Drop them one at a time.
        while let last = trimmed.last, last == space || last == tab { trimmed = trimmed.dropLast() }
        // Compare the rest.
        return Array(trimmed) == Array(text.utf8)
    }

    /// A code fence (three or more backticks or tildes after at most three spaces), if the line is one.
    /// - Parameter line: The line.
    private static func fenceMarker(_ line: ArraySlice<UInt8>) -> (character: UInt8, length: Int, isBare: Bool)? {
        // Where reading is.
        var index = line.startIndex
        // Up to three spaces of indent.
        var indent = 0
        // Skip them.
        while index < line.endIndex, line[index] == space, indent < 3 {
            // One more.
            index += 1
            // Counted.
            indent += 1
        }
        // A backtick or a tilde.
        guard index < line.endIndex, line[index] == UInt8(ascii: "`") || line[index] == UInt8(ascii: "~") else {
            // Not a fence.
            return nil
        }
        // Which one.
        let character = line[index]
        // How many in a row.
        var length = 0
        // Count them.
        while index < line.endIndex, line[index] == character {
            // One more.
            length += 1
            // Next.
            index += 1
        }
        // Fewer than three is inline code, not a fence.
        guard length >= 3 else { return nil }
        // A closing fence has nothing but spaces after it.
        let isBare = line[index...].allSatisfy { $0 == space || $0 == tab }
        // The marker.
        return (character, length, isBare)
    }

    /// Reads a task line: indent, "-", "*" or "+", spaces, "[ ]" / "[x]" / "[X]", then the words.
    /// - Parameters:
    ///   - line: The line without its "\r".
    ///   - lineStart: The line's first byte in the file, to turn indices into offsets.
    private static func task(
        in line: ArraySlice<UInt8>, lineStart: Int
    ) -> (indent: Int, markOffset: Int, isDone: Bool, text: String)? {
        // Where reading is.
        var index = line.startIndex
        // The indent in columns, tabs counting to the next multiple of four.
        var indent = 0
        // Skip the indent.
        while index < line.endIndex, line[index] == space || line[index] == tab {
            // Tabs jump to the next stop.
            indent += line[index] == tab ? 4 - indent % 4 : 1
            // Next.
            index += 1
        }
        // A list bullet.
        guard index < line.endIndex, [UInt8(ascii: "-"), UInt8(ascii: "*"), UInt8(ascii: "+")].contains(line[index])
        else { return nil }
        // Past it.
        index += 1
        // At least one space after the bullet.
        guard index < line.endIndex, line[index] == space || line[index] == tab else { return nil }
        // Skip every space.
        while index < line.endIndex, line[index] == space || line[index] == tab { index += 1 }
        // "[", the mark and "]".
        guard index + 2 < line.endIndex, line[index] == UInt8(ascii: "["), line[index + 2] == UInt8(ascii: "]") else {
            // Not a checkbox.
            return nil
        }
        // The mark.
        let mark = line[index + 1]
        // Only a space, "x" or "X"; other marks some themes use are left alone.
        guard mark == space || mark == UInt8(ascii: "x") || mark == UInt8(ascii: "X") else { return nil }
        // Just past the "]".
        let after = index + 3
        // The box ends the line or is followed by a space ("- [ ]x" isn't a task).
        guard after == line.endIndex || line[after] == space || line[after] == tab else { return nil }
        // The words, decoded as UTF-8 and trimmed.
        let text = String(decoding: line[after...], as: UTF8.self).trimmingCharacters(in: .whitespaces)
        // Offsets count from the line's start.
        return (indent, index + 1 - lineStart, mark != space, text)
    }
}

/// Where a note lives, checked so the card never reads or writes outside the vault.
enum ObsidianPaths {
    /// The note's file, with links resolved, refusing anything outside the vault.
    /// - Parameters:
    ///   - vaultPath: The vault folder's absolute path.
    ///   - notePath: The note's path inside the vault.
    static func noteURL(vaultPath: String, notePath: String) throws(ObsidianError) -> URL {
        // Both must be chosen.
        guard !vaultPath.isEmpty, !notePath.isEmpty else { throw .notConfigured }
        // The vault with links resolved (/var becomes /private/var, for example).
        let vault = URL(fileURLWithPath: vaultPath, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        // The note, with "..", "." and links resolved the same way.
        let note = vault.appendingPathComponent(notePath).standardizedFileURL.resolvingSymlinksInPath()
        // Strictly inside the vault.
        guard note.path.hasPrefix(vault.path + "/") else { throw .outsideVault }
        // A Markdown note.
        guard note.pathExtension.lowercased() == "md" else { throw .notMarkdown }
        // Safe to read and write.
        return note
    }

    /// A note's name for the card: its file name without ".md".
    /// - Parameter notePath: The note's path inside the vault.
    static func displayName(_ notePath: String) -> String {
        // The last component, without its extension.
        URL(fileURLWithPath: notePath).deletingPathExtension().lastPathComponent
    }
}
