// Foundation provides FileManager, JSON coding and Dispatch.
import Foundation
// OSLog provides Logger.
import OSLog

/// Keeps saved lists and text snippets in a JSON file in iCloud Drive, so other Macs signed in
/// to the same account see them (CLIP-09). No CloudKit entitlement is needed (PRD §7).
///
/// Changes from other Macs are noticed with a file-system watch on the folder, not by polling.
/// Each side merges by item: the newer edit wins and deletions travel as tombstones.
actor SavedSync {
    /// Sync outcomes worth showing in Settings.
    enum Status: Sendable, Equatable {
        /// Not started.
        case idle
        /// iCloud Drive isn't turned on for this Mac.
        case iCloudDriveOff
        /// Synced at a time.
        case synced(Date)
        /// Something failed (the message is safe to show; it holds no clipboard content).
        case failed(String)
    }

    /// The folder holding the file.
    let folder: URL
    /// The store to merge into.
    private let store: ClipboardStore
    /// Where to log.
    private let logger: Logger
    /// Called on the main actor after a merge changed something here.
    private let onRemoteChange: @Sendable @MainActor () -> Void
    /// The folder watch, while running.
    private var source: (any DispatchSourceFileSystemObject)?
    /// The folder's file descriptor, while watched.
    private var descriptor: Int32 = -1
    /// The last state, for Settings.
    private(set) var status = Status.idle
    /// The last bytes written, to skip identical writes.
    private var lastWritten: Data?

    /// The file inside the folder.
    var fileURL: URL {
        // One JSON file.
        folder.appending(path: "saved.json")
    }

    /// The default folder in iCloud Drive, or nil when iCloud Drive isn't set up.
    static var defaultFolder: URL? {
        // ~/Library/Mobile Documents/com~apple~CloudDocs exists only with iCloud Drive on.
        let drive = FileManager.default.homeDirectoryForCurrentUser.appending(
            path: "Library/Mobile Documents/com~apple~CloudDocs")
        // Off.
        guard FileManager.default.fileExists(atPath: drive.path) else { return nil }
        // Our folder in it.
        return drive.appending(path: "BetterNotchOut/Clipboard")
    }

    /// Creates a sync; nothing happens until `start()`.
    /// - Parameters:
    ///   - folder: Where the file lives (a temporary folder in tests).
    ///   - store: The store to merge into.
    ///   - logger: Where to log.
    ///   - onRemoteChange: Called after another Mac's changes were merged.
    init(
        folder: URL, store: ClipboardStore, logger: Logger, onRemoteChange: @escaping @Sendable @MainActor () -> Void
    ) {
        // Keep everything.
        self.folder = folder
        // The store.
        self.store = store
        // The log.
        self.logger = logger
        // The callback.
        self.onRemoteChange = onRemoteChange
    }

    /// Merges what's there, writes the merged result and starts watching the folder.
    func start() async {
        // Make the folder.
        do {
            // Create it if needed.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            // Can't sync.
            status = .failed(error.localizedDescription)
            // Stop here.
            return
        }
        // First round trip.
        await syncNow()
        // Watch the folder for writes from iCloud.
        watch()
    }

    /// Stops watching.
    func stop() {
        // Cancel the source (its cancel handler closes the descriptor).
        source?.cancel()
        // Forget it.
        source = nil
    }

    /// Reads the file, merges it into the store, and writes back the merged state if it differs.
    func syncNow() async {
        // Merge the remote side first.
        if let data = try? Data(contentsOf: fileURL) {
            // Decode.
            do {
                // The other Macs' state.
                let remote = try Self.decoder.decode(SavedSnapshot.self, from: data)
                // Merge; tell the UI if something arrived.
                if try await store.merge(remote) {
                    // Refresh lists.
                    await onRemoteChange()
                }
            } catch {
                // A bad file: log and overwrite it with ours below.
                logger.error("saved sync read failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        // Write our merged state.
        await push()
    }

    /// Writes the store's saved state if it changed since the last write.
    func push() async {
        // Encode.
        do {
            // The current state.
            let snapshot = try await store.snapshot()
            // As JSON.
            let data = try Self.encoder.encode(snapshot)
            // Unchanged: no write (and no wakeup for the other Macs).
            if data == lastWritten || (try? Data(contentsOf: fileURL)) == data {
                // Remember it.
                lastWritten = data
                // Done.
                status = .synced(Date())
                // Nothing to do.
                return
            }
            // Write atomically so other Macs never see half a file.
            try data.write(to: fileURL, options: .atomic)
            // Remember it.
            lastWritten = data
            // Done.
            status = .synced(Date())
        } catch {
            // Report.
            status = .failed(error.localizedDescription)
            // Log.
            logger.error("saved sync write failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Watches the folder for changes (iCloud replaces the file when another Mac writes it).
    private func watch() {
        // Already watching.
        guard source == nil else { return }
        // An event-only descriptor for the folder.
        let fd = open(folder.path, O_EVTONLY)
        // Can't watch.
        guard fd >= 0 else { return }
        // Keep it.
        descriptor = fd
        // Writes, renames and deletes in the folder.
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .global(qos: .utility))
        // On change, sync on the actor.
        source.setEventHandler { [weak self] in
            // Hop to the actor.
            Task { await self?.syncNow() }
        }
        // Close the descriptor when cancelled.
        source.setCancelHandler {
            // Release it.
            close(fd)
        }
        // Start.
        source.resume()
        // Keep it.
        self.source = source
    }

    /// The JSON encoder: stable key order, readable, dates as seconds.
    static let encoder: JSONEncoder = {
        // A fresh encoder.
        let encoder = JSONEncoder()
        // Stable and readable.
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Plain numbers.
        encoder.dateEncodingStrategy = .secondsSince1970
        // Done.
        return encoder
    }()

    /// The JSON decoder matching the encoder.
    static let decoder: JSONDecoder = {
        // A fresh decoder.
        let decoder = JSONDecoder()
        // Plain numbers.
        decoder.dateDecodingStrategy = .secondsSince1970
        // Done.
        return decoder
    }()
}
