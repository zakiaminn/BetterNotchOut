// Foundation provides URL, Dispatch sources and the POSIX file calls.
import Foundation

/// Follows changes to one note with kernel file events, never by polling (PRD rule 1).
///
/// Two sources: one on the note itself, for edits written in place, and one on its folder, for
/// editors (and this card) that save by writing a new file and swapping it in, which replaces the
/// note's inode. When the note is replaced, deleted or renamed, the note source is opened again on
/// whatever file now has the note's path. Both sources fire on the main queue and cost nothing
/// while the note doesn't change.
@MainActor
final class ObsidianNoteWatcher {
    /// The note.
    private let url: URL
    /// Runs after each change.
    private let onChange: @MainActor () -> Void
    /// Events on the note's own file.
    private var fileSource: (any DispatchSourceFileSystemObject)?
    /// Events on the folder holding it.
    private var folderSource: (any DispatchSourceFileSystemObject)?
    /// The inode the note source watches, to notice when the path points at a new file.
    private var watchedInode: UInt64?

    /// Creates a watcher; nothing is watched until `start()`.
    /// - Parameters:
    ///   - url: The note.
    ///   - onChange: Runs on the main actor after each change.
    init(url: URL, onChange: @escaping @MainActor () -> Void) {
        // Keep the note.
        self.url = url
        // Keep the handler.
        self.onChange = onChange
    }

    /// Starts watching the folder and the note.
    func start() {
        // The folder first, so a note created later is still noticed.
        watchFolder()
        // Then the note, if it's there.
        watchFile()
    }

    /// Stops watching and closes both file descriptors.
    func cancel() {
        // The note's source; its cancel handler closes the descriptor.
        fileSource?.cancel()
        // Forget it.
        fileSource = nil
        // The folder's source.
        folderSource?.cancel()
        // Forget it.
        folderSource = nil
        // No inode watched.
        watchedInode = nil
    }

    /// Whether both sources are open (for tests).
    var isWatching: Bool {
        // Both present.
        fileSource != nil && folderSource != nil
    }

    /// Opens a source on the note's current file, replacing any older one.
    private func watchFile() {
        // Drop the old source first.
        fileSource?.cancel()
        // Forget it.
        fileSource = nil
        // And its inode.
        watchedInode = nil
        // An event-only descriptor, which doesn't stop the volume from unmounting.
        let descriptor = open(url.path, O_EVTONLY)
        // No note at the path right now; the folder source notices when one appears.
        guard descriptor >= 0 else { return }
        // The file's details.
        var details = stat()
        // Remember which inode this is.
        if fstat(descriptor, &details) == 0 { watchedInode = UInt64(details.st_ino) }
        // Writes, growth, and the file being deleted, renamed or revoked.
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
        // Each event.
        source.setEventHandler { [weak self] in
            // The main queue is the main actor's executor.
            MainActor.assumeIsolated {
                // Handle it.
                self?.fileChanged()
            }
        }
        // Closing the descriptor is the source's last act.
        source.setCancelHandler {
            // Give it back to the system.
            close(descriptor)
        }
        // Start delivering events.
        source.resume()
        // Keep it.
        fileSource = source
    }

    /// Opens a source on the note's folder.
    private func watchFolder() {
        // An event-only descriptor on the folder.
        let descriptor = open(url.deletingLastPathComponent().path, O_EVTONLY)
        // The folder is gone; nothing can be watched.
        guard descriptor >= 0 else { return }
        // A folder "write" is a file added, removed or renamed in it.
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write], queue: .main)
        // Each event.
        source.setEventHandler { [weak self] in
            // The main queue is the main actor's executor.
            MainActor.assumeIsolated {
                // Handle it.
                self?.folderChanged()
            }
        }
        // Closing the descriptor is the source's last act.
        source.setCancelHandler {
            // Give it back to the system.
            close(descriptor)
        }
        // Start delivering events.
        source.resume()
        // Keep it.
        folderSource = source
    }

    /// The note's file changed.
    private func fileChanged() {
        // What happened.
        let events = fileSource?.data ?? []
        // Deleted, renamed or revoked: the path may now hold another file, or none.
        if !events.isDisjoint(with: [.delete, .rename, .revoke]) { watchFile() }
        // Tell the card.
        onChange()
    }

    /// Something in the note's folder was added, removed or renamed.
    private func folderChanged() {
        // The note was swapped for a new file (or appeared): watch the new one.
        if fileSource == nil || currentInode() != watchedInode { watchFile() }
        // Tell the card; reading an unchanged note again is cheap and changes nothing.
        onChange()
    }

    /// The inode at the note's path now, or nil when there's no file.
    private func currentInode() -> UInt64? {
        // The file's details.
        var details = stat()
        // Look the path up.
        guard stat(url.path, &details) == 0 else { return nil }
        // Its inode.
        return UInt64(details.st_ino)
    }
}
