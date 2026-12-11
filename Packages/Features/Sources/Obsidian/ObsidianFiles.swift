// Foundation provides FileManager and Data.
import Foundation

/// The notes found in a vault, for the Settings picker.
struct ObsidianNoteList: Equatable, Sendable {
    /// Paths inside the vault, such as "Daily/2026-12-11.md", sorted like Finder sorts.
    var paths: [String]
    /// Whether the vault had more notes than were listed.
    var isTruncated: Bool
}

/// Reads, lists and writes notes off the main actor (HOME-05).
actor ObsidianFileStore {
    /// The largest note the card reads, in bytes; task lists are far smaller.
    static let maximumNoteSize = 2_000_000
    /// The most notes the Settings picker lists.
    static let maximumListed = 5_000

    /// The Markdown notes in a vault, skipping hidden folders such as `.obsidian` and `.trash`.
    /// - Parameter vaultPath: The vault folder's absolute path.
    func markdownFiles(inVault vaultPath: String) -> ObsidianNoteList {
        // Nothing chosen.
        guard !vaultPath.isEmpty else { return ObsidianNoteList(paths: [], isTruncated: false) }
        // The vault, links resolved, as the prefix every note path starts with.
        let vault = URL(fileURLWithPath: vaultPath, isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
        // Its path with a trailing slash.
        let prefix = vault.path + "/"
        // Walks the folder tree; hidden files and package contents are skipped.
        guard
            let walker = FileManager.default.enumerator(
                at: vault, includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else {
            // An unreadable folder has no notes.
            return ObsidianNoteList(paths: [], isTruncated: false)
        }
        // Found so far.
        var paths: [String] = []
        // Whether the limit cut the list short.
        var isTruncated = false
        // Every item in the tree.
        for case let url as URL in walker {
            // Markdown files only.
            guard url.pathExtension.lowercased() == "md" else { continue }
            // Regular files only, not folders named "x.md".
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            // Its full path, standardized like the vault's.
            let path = url.standardizedFileURL.path
            // Inside the vault (always, unless a link leads out).
            guard path.hasPrefix(prefix) else { continue }
            // Stop at the limit.
            guard paths.count < Self.maximumListed else {
                // Say the list is cut short.
                isTruncated = true
                // Done.
                break
            }
            // The path inside the vault.
            paths.append(String(path.dropFirst(prefix.count)))
        }
        // Sorted like Finder: "Note 2" before "Note 10".
        paths.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        // The list.
        return ObsidianNoteList(paths: paths, isTruncated: isTruncated)
    }

    /// Reads a note.
    /// - Parameter url: The note, from `ObsidianPaths.noteURL`.
    func read(_ url: URL) throws(ObsidianError) -> Data {
        // Its size and type, which also says whether it exists.
        let values: URLResourceValues
        // Look it up.
        do {
            // Size and whether it's a plain file.
            values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        } catch {
            // Most often the note was deleted or renamed.
            throw FileManager.default.fileExists(atPath: url.path) ? .unreadable : .missing
        }
        // A folder or a device isn't a note.
        guard values.isRegularFile == true else { throw .unreadable }
        // Too large for a card.
        guard (values.fileSize ?? 0) <= Self.maximumNoteSize else { throw .tooLarge }
        // Read it.
        do {
            // The bytes.
            return try Data(contentsOf: url)
        } catch {
            // Permissions or a race with a delete.
            throw .unreadable
        }
    }

    /// Ticks or unticks one task: reads the note again, refuses if the task's line changed, and
    /// writes the result atomically so the note is never half-written.
    /// - Parameters:
    ///   - task: The task as the card read it.
    ///   - url: The note.
    /// - Returns: The note's new contents.
    func toggle(_ task: ObsidianTask, in url: URL) throws(ObsidianError) -> Data {
        // The note as it is now, not as the card last saw it.
        let current = try read(url)
        // The same bytes with one mark flipped, or an error if the line moved or changed.
        let updated = try ObsidianNote.toggling(task, in: current)
        // Write it.
        try replace(url, with: updated)
        // What's on disk now.
        return updated
    }

    /// Replaces a file's contents atomically, keeping its creation date and permissions.
    ///
    /// The new contents go to a temporary file on the same volume, which then takes the note's
    /// place in one step; readers see either the old note or the new one, never a mix.
    /// - Parameters:
    ///   - url: The file.
    ///   - data: Its new contents.
    private func replace(_ url: URL, with data: Data) throws(ObsidianError) {
        // Shorthand.
        let files = FileManager.default
        // A private folder on the note's volume, made for exactly this.
        let folder: URL
        // Make it.
        do {
            // Same volume, so the swap is atomic.
            folder = try files.url(
                for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true)
        } catch {
            // Can't write anywhere near the note.
            throw .writeFailed
        }
        // The folder goes away however this ends.
        defer {
            // Best effort; macOS cleans these folders up eventually anyway.
            try? files.removeItem(at: folder)
        }
        // The new file, named like the note.
        let temporary = folder.appendingPathComponent(url.lastPathComponent)
        // Write and swap.
        do {
            // The new contents in full.
            try data.write(to: temporary)
            // Into the note's place, keeping the original's metadata.
            _ = try files.replaceItemAt(url, withItemAt: temporary)
        } catch {
            // The note is untouched.
            throw .writeFailed
        }
    }
}
