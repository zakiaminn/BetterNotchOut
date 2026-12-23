// Darwin provides copyfile and rename.
import Darwin
// Foundation provides files.
import Foundation

/// Adds something of ours to another program's settings file and takes it out again.
///
/// The file belongs to the user. It's copied before the first change, replaced in one step so nobody ever
/// reads half of it, and put back byte for byte when our part goes, unless someone else changed it in
/// between; then only our part is taken out. A link to a file somewhere else (a dotfiles folder) stays a
/// link. What a file looks like inside is up to the caller.
public struct ConfigFileEditor: Sendable {
    /// Why a file was left alone.
    public enum Problem: Error, Equatable {
        /// It can't be read, or the link leads nowhere.
        case unreadable
        /// It or its folder can't be written.
        case readOnly
        /// Another program kept changing it.
        case busy
        /// It isn't shaped the way it should be, so nothing was touched.
        case malformed

        /// What to say about it.
        /// - Parameter file: The file, as the user knows it.
        public func message(file: String) -> String {
            // Each one.
            switch self {
            // Unreadable.
            case .unreadable: String(localized: "\(file) can't be read, so nothing was changed.", bundle: .module)
            // Read-only.
            case .readOnly: String(localized: "\(file) can't be changed: it's read-only.", bundle: .module)
            // Busy.
            case .busy: String(localized: "Another program is changing \(file). Try again.", bundle: .module)
            // Malformed.
            case .malformed:
                String(
                    localized: "\(file) has a mistake in it, so nothing was changed. Fix it and try again.",
                    bundle: .module)
            }
        }
    }

    /// Takes our part out of some content.
    ///
    /// Gets the content and what the file held before we first changed it (nil if there was no file).
    /// Returns the content without our part, the same content if our part isn't in it, or nil if the file
    /// was ours alone and should go.
    public typealias Undo = (_ content: Data, _ original: Data?) throws -> Data?

    /// The largest file we touch; settings are far smaller.
    static let largest = 8 * 1024 * 1024

    /// The file, as the user knows it.
    public let file: URL
    /// What the file held before our change: also the user's backup.
    public let backup: URL
    /// What it held right after our change. While this exists, our part is in the file.
    let written: URL
    /// Says that there was no file before our change. Without it, a missing backup is just missing.
    let nothing: URL

    /// Describes a file; nothing is read or changed yet.
    /// - Parameters:
    ///   - file: The file, as the user knows it.
    ///   - folder: Our own folder, for the backup.
    public init(file: URL, folder: URL) {
        // Kept.
        self.file = file
        // One folder can hold several backups, and names repeat ("settings.json").
        let name = file.deletingLastPathComponent().lastPathComponent + "-" + file.lastPathComponent
        // Without the dot, so the user sees it.
        let visible = name.replacingOccurrences(of: ".", with: "", options: .anchored)
        // The original.
        backup = folder.appendingPathComponent(visible + ".backup")
        // Ours.
        written = folder.appendingPathComponent(visible + ".written")
        // A note.
        nothing = folder.appendingPathComponent(visible + ".nothing")
    }

    /// Whether we changed the file and haven't taken it back.
    public var isInstalled: Bool {
        // The note about it.
        FileManager.default.fileExists(atPath: written.path)
    }

    /// Puts our part in, in place of an older one of ours.
    /// - Parameters:
    ///   - edit: Gets the content without our part (nil if there's no file) and returns it with our part.
    ///   - undo: Takes our part out.
    public func install(_ edit: (Data?) throws -> Data, undo: Undo) throws {
        // Another program may write at the same moment.
        try retrying {
            // What's there now.
            let current = try read()
            // What was there without us.
            let before = try withoutUs(current, undo: undo)
            // What should be there.
            let after = try edit(before)
            // What we did is written down first, so that a crash in between can still be undone.
            try remember(original: before, written: after)
            // It's there already.
            guard after != current else { return true }
            // In place of what we read.
            return try replace(current, with: after)
        }
    }

    /// Takes our part out again.
    /// - Parameter undo: Takes our part out.
    public func uninstall(undo: Undo) throws {
        // Another program may write at the same moment.
        try retrying {
            // What's there now.
            let current = try read()
            // What was there without us.
            let after = try withoutUs(current, undo: undo)
            // Unless it's gone from there already.
            if after != current, try !replace(current, with: after) { return false }
            // Our part is out. The backup stays, in case it's ever needed.
            try? FileManager.default.removeItem(at: written)
            // Says nothing any more.
            try? FileManager.default.removeItem(at: nothing)
            // Done.
            return true
        }
    }

    // MARK: Steps

    /// The content without our part.
    /// - Parameters:
    ///   - current: What the file holds; nil if there's none.
    ///   - undo: Takes our part out.
    private func withoutUs(_ current: Data?, undo: Undo) throws -> Data? {
        // No file, nothing in it.
        guard let current else { return nil }
        // What was there before us.
        let original = try? Data(contentsOf: backup)
        // Only our own note says that there was nothing. If the backup is gone as well, the file is someone's.
        let wasNothing = original == nil && FileManager.default.fileExists(atPath: nothing.path)
        // Nobody touched it since we did: exactly what was there before.
        if original != nil || wasNothing, let ours = try? Data(contentsOf: written), ours == current {
            // Byte for byte.
            return original
        }
        // Someone did, we never changed it, or the backup is lost: only our part.
        return try undo(current, !isInstalled ? current : wasNothing ? nil : original ?? current)
    }

    /// Tries a few times.
    /// - Parameter attempt: Returns whether it worked.
    private func retrying(_ attempt: () throws -> Bool) throws {
        // Three tries are plenty for files that change by hand.
        for _ in 0..<3 where try attempt() { return }
        // Someone else is at it.
        throw Problem.busy
    }

    /// Writes down what was there and what we make of it.
    /// - Parameters:
    ///   - original: The content without us; nil if there was no file.
    ///   - after: The content with our part.
    private func remember(original: Data?, written after: Data) throws {
        // Ours, and nobody else's business: settings can hold secrets.
        try Self.makePrivateFolder(backup.deletingLastPathComponent())
        // The backup.
        if let original {
            // Saved.
            try Self.writePrivately(original, to: backup)
            // There was something.
            try? FileManager.default.removeItem(at: nothing)
        } else {
            // There was nothing.
            try Self.writePrivately(Data(), to: nothing)
            // An older one.
            try? FileManager.default.removeItem(at: backup)
        }
        // What we're about to write.
        try Self.writePrivately(after, to: written)
    }

    /// Reads the file.
    /// - Returns: Its content, or nil if there's no file.
    private func read() throws -> Data? {
        // Where it really is.
        let target = try target
        // Not there.
        guard FileManager.default.fileExists(atPath: target.path) else { return nil }
        // Its content.
        guard let data = try? Data(contentsOf: target), data.count <= Self.largest else { throw Problem.unreadable }
        // Read.
        return data
    }

    /// The file itself, behind any links.
    private var target: URL {
        // Links are followed, or it's no use going on.
        get throws {
            // Followed all the way.
            let resolved = file.resolvingSymlinksInPath()
            // A link to nothing: writing would put a file where the user has a link.
            let isLink = (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil
            // Leave it.
            if isLink, !FileManager.default.fileExists(atPath: resolved.path) { throw Problem.unreadable }
            // There.
            return resolved
        }
    }

    /// Swaps the whole file for a new one, or removes it.
    /// - Parameters:
    ///   - expected: What was read before; nil if there was no file.
    ///   - content: The new content; nil to remove the file.
    /// - Returns: False if someone changed the file since it was read.
    private func replace(_ expected: Data?, with content: Data?) throws -> Bool {
        // Where it really is.
        let target = try target
        // Its folder.
        let folder = target.deletingLastPathComponent()
        // Shorthand.
        let files = FileManager.default
        // A read-only file is read-only on purpose.
        if files.fileExists(atPath: target.path), !files.isWritableFile(atPath: target.path) { throw Problem.readOnly }
        // The folder takes the new file.
        guard files.isWritableFile(atPath: folder.path) else { throw Problem.readOnly }
        // Gone altogether.
        guard let content else {
            // Unless it changed.
            guard try read() == expected else { return false }
            // Removed.
            try files.removeItem(at: target)
            // Done.
            return true
        }
        // The new file, next to the old one so that swapping is one step.
        let fresh = folder.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString)")
        // Never left behind.
        defer { try? files.removeItem(at: fresh) }
        // Its owner, permissions and labels are the old one's.
        if expected != nil {
            // Copied with the content, which is replaced below.
            guard copyfile(target.path, fresh.path, nil, copyfile_flags_t(COPYFILE_ALL)) == 0 else {
                // The disk is full, or something odd.
                throw Problem.readOnly
            }
        } else {
            // A new file, for the user alone.
            guard files.createFile(atPath: fresh.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                // The folder doesn't take it.
                throw Problem.readOnly
            }
        }
        // Written into.
        let handle = try FileHandle(forWritingTo: fresh)
        // Emptied.
        try handle.truncate(atOffset: 0)
        // The new content.
        try handle.write(contentsOf: content)
        // Really on the disk before it takes the old one's place.
        try handle.synchronize()
        // Closed.
        try handle.close()
        // Someone was faster: start again from what they wrote.
        guard try read() == expected else { return false }
        // Swapped.
        guard rename(fresh.path, target.path) == 0 else { throw Problem.readOnly }
        // Done.
        return true
    }

    /// Makes a folder that only the user can look into.
    /// - Parameter folder: The folder.
    public static func makePrivateFolder(_ folder: URL) throws {
        // With everything above it.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Even if it was there already.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    /// Writes a file that only the user can read.
    /// - Parameters:
    ///   - data: The content.
    ///   - url: The file.
    ///   - executable: Whether it can be run.
    public static func writePrivately(_ data: Data, to url: URL, executable: Bool = false) throws {
        // In one step.
        try data.write(to: url, options: .atomic)
        // For the user alone.
        try FileManager.default.setAttributes(
            [.posixPermissions: executable ? 0o700 : 0o600], ofItemAtPath: url.path)
    }
}
