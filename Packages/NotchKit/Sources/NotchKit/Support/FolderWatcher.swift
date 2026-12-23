// CoreServices provides FSEvents.
import CoreServices
// Foundation provides URL and Dispatch.
import Foundation

/// One file-system change.
public struct FileEvent: Sendable, Equatable {
    /// The path.
    public var path: String
    /// The raw FSEvents flags.
    public var flags: UInt32

    /// Describes a change.
    /// - Parameters:
    ///   - path: The path.
    ///   - flags: The raw FSEvents flags.
    public init(path: String, flags: UInt32) {
        // Kept.
        self.path = path
        // Kept.
        self.flags = flags
    }

    /// Whether the item is a file (not a folder or link).
    public var isFile: Bool {
        // The file flag.
        flags & UInt32(kFSEventStreamEventFlagItemIsFile) != 0
    }

    /// Whether it was created or renamed into place (how downloads and screenshots arrive).
    public var isNewOrRenamed: Bool {
        // Created or renamed.
        flags & UInt32(kFSEventStreamEventFlagItemCreated | kFSEventStreamEventFlagItemRenamed) != 0
    }

    /// Whether it was removed.
    public var isRemoved: Bool {
        // The removed flag.
        flags & UInt32(kFSEventStreamEventFlagItemRemoved) != 0
    }
}

/// Watches folders with FSEvents (never polling): the kernel batches changes and wakes us at most
/// once per `latency`.
public final class FolderWatcher: @unchecked Sendable {
    /// The folders.
    public let paths: [String]
    /// The batching delay in seconds.
    public let latency: TimeInterval
    /// Whether to skip changes this app made (so a tool's output saved into a watched folder
    /// doesn't come back onto the shelf).
    public let ignoresOwnChanges: Bool
    /// Whether to name only the folders something changed in. Far fewer events where a program writes
    /// thousands of files.
    public let namesFoldersOnly: Bool
    /// Receives batches on the watcher's queue.
    private let handler: @Sendable ([FileEvent]) -> Void
    /// The queue events arrive on.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.folders", qos: .utility)
    /// Marks the queue, so stop() called from a callback doesn't wait on itself.
    private let queueKey = DispatchSpecificKey<Bool>()
    /// The stream, while running; touched only under `lock`.
    private var stream: FSEventStreamRef?
    /// Guards `stream`.
    private let lock = NSLock()

    /// A folder's path without links, the way the system reports changes in it.
    /// - Parameter folder: The folder; it may not be there yet.
    public static func realPath(_ folder: URL) -> String {
        // The part that isn't there.
        var missing: [String] = []
        // The part that is.
        var existing = folder.standardizedFileURL
        // Up to a folder that's there; the top one always is.
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            // One less.
            missing.insert(existing.lastPathComponent, at: 0)
            // One up.
            existing.deleteLastPathComponent()
        }
        // Its real name, every link followed.
        let name = realpath(existing.path, nil)
        // The system made room for it.
        defer { free(name) }
        // As it is, if there's none.
        let real = name.map { String(cString: $0) } ?? existing.path
        // Together again.
        return missing.reduce(real) { ($0 as NSString).appendingPathComponent($1) }
    }

    /// Creates a watcher; nothing happens until `start()`.
    /// - Parameters:
    ///   - paths: The folders.
    ///   - latency: Seconds to batch changes for.
    ///   - ignoresOwnChanges: Skip changes this app made (off in tests, which make the changes).
    ///   - namesFoldersOnly: Name the folders something changed in instead of each file.
    ///   - handler: Receives each batch.
    public init(
        paths: [String], latency: TimeInterval = 1, ignoresOwnChanges: Bool = true,
        namesFoldersOnly: Bool = false,
        handler: @escaping @Sendable ([FileEvent]) -> Void
    ) {
        // Keep everything.
        self.paths = paths
        // The delay.
        self.latency = latency
        // The switch.
        self.ignoresOwnChanges = ignoresOwnChanges
        // The detail.
        self.namesFoldersOnly = namesFoldersOnly
        // The callback.
        self.handler = handler
        // Mark the queue.
        queue.setSpecific(key: queueKey, value: true)
    }

    /// Starts watching.
    /// - Returns: Whether the stream started.
    @discardableResult
    public func start() -> Bool {
        // Under the lock.
        lock.lock()
        // Released on return.
        defer { lock.unlock() }
        // Already running.
        guard stream == nil else { return true }
        // Nothing to watch.
        guard !paths.isEmpty else { return false }
        // Hand ourselves to the C callback without retaining (the stream is stopped before we go).
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil,
            copyDescription: nil)
        // Paths as CF strings.
        var flags = UInt32(kFSEventStreamCreateFlagUseCFTypes)
        // Each file, unless only the folders matter.
        if !namesFoldersOnly { flags |= UInt32(kFSEventStreamCreateFlagFileEvents) }
        // And not our own writes, unless asked.
        if ignoresOwnChanges { flags |= UInt32(kFSEventStreamCreateFlagIgnoreSelf) }
        // Create.
        guard
            let created = FSEventStreamCreate(
                kCFAllocatorDefault, Self.callback, &context, paths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags)
        else { return false }
        // Deliver on our queue.
        FSEventStreamSetDispatchQueue(created, queue)
        // Start.
        guard FSEventStreamStart(created) else {
            // Clean up.
            FSEventStreamInvalidate(created)
            // Release.
            FSEventStreamRelease(created)
            // Failed.
            return false
        }
        // Keep it.
        stream = created
        // Running.
        return true
    }

    /// Stops watching. Safe to call twice.
    public func stop() {
        // Under the lock.
        lock.lock()
        // The stream.
        let current = stream
        // Forget it.
        stream = nil
        // Release the lock before blocking calls.
        lock.unlock()
        // Nothing running.
        guard let current else { return }
        // Stop events.
        FSEventStreamStop(current)
        // Detach from the queue.
        FSEventStreamInvalidate(current)
        // Free it.
        FSEventStreamRelease(current)
        // Called from a callback: the batch in progress is this one.
        guard DispatchQueue.getSpecific(key: queueKey) == nil else { return }
        // Wait for a batch already being delivered, so no callback outlives stop().
        queue.sync {}
    }

    /// Stops the stream when the watcher goes away.
    deinit {
        // Stop.
        stop()
    }

    /// Hands a batch to the handler.
    /// - Parameter events: The batch.
    fileprivate func deliver(_ events: [FileEvent]) {
        // Forward.
        handler(events)
    }

    /// The C callback: turns FSEvents' arrays into `FileEvent`s.
    private static let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
        // Our watcher.
        guard let info else { return }
        // Unretained: the stream is stopped before the watcher goes away.
        let watcher = Unmanaged<FolderWatcher>.fromOpaque(info).takeUnretainedValue()
        // Paths as a CFArray of CFStrings (UseCFTypes).
        let array = Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as NSArray
        // Build the batch.
        var events: [FileEvent] = []
        // Each event.
        for index in 0..<count {
            // Its path.
            guard let path = array[index] as? String else { continue }
            // With its flags.
            events.append(FileEvent(path: path, flags: flags[index]))
        }
        // Deliver.
        watcher.deliver(events)
    }
}
