// Foundation provides files, JSON and dispatch sources.
import Foundation
// Observation provides the @Observable macro.
import Observation

/// Whether a macOS Focus is on.
///
/// macOS keeps that in the Focus database, which takes Full Disk Access to read. `isOn` is nil while
/// nobody knows: no feature asks, or the database can't be read. The Focus Modes feature publishes
/// what it reads here; a feature that only needs yes or no calls `follow(directory:onChange:)`, which
/// reads and watches the database by itself for as long as someone follows.
@MainActor
@Observable
public final class SystemFocus {
    /// The one the app shares.
    public static let shared = SystemFocus()
    /// How long to wait after a change before reading (the files are written in bursts).
    static let settleDelay: Duration = .milliseconds(300)

    /// True while a Focus is on, false while none is, nil when unknown.
    public var isOn: Bool? {
        // Followers hear about real changes only.
        didSet { if isOn != oldValue { tellFollowers() } }
    }

    /// Who follows, by subscription.
    @ObservationIgnored private var followers: [UUID: @MainActor (Bool?) -> Void] = [:]
    /// The folder being watched.
    @ObservationIgnored private var directory: URL?
    /// The watcher, while someone follows.
    @ObservationIgnored private var source: (any DispatchSourceFileSystemObject)?
    /// A read waiting for the files to settle.
    @ObservationIgnored private var pendingRead: Task<Void, Never>?

    /// Creates a state; the app uses `shared`, tests make their own.
    public init() {}

    /// Whether to stay quiet: only when a Focus is known to be on.
    public var wantsQuiet: Bool {
        // Unknown counts as not on.
        isOn == true
    }

    /// Reads the Focus database now and again whenever it changes, until the subscription is cancelled.
    /// Without Full Disk Access the state stays unknown.
    /// - Parameters:
    ///   - directory: The database folder; the first follower's counts.
    ///   - onChange: Called after `isOn` changed.
    /// - Returns: The subscription; own it in the feature's ledger.
    public func follow(
        directory: URL = FocusDatabase.directory, onChange: @escaping @MainActor (Bool?) -> Void = { _ in }
    ) -> ChangeSubscription {
        // A unique ID for this follower.
        let id = UUID()
        // The first one starts the watcher.
        if followers.isEmpty {
            // Where to look.
            self.directory = directory
            // How things stand, before anyone hears changes.
            reload()
            // From now on.
            watch(directory)
        }
        // Remember it.
        followers[id] = onChange
        // Cancelling removes exactly this one.
        return ChangeSubscription { [weak self] in
            // Gone.
            self?.followers[id] = nil
            // The last one stops the watcher.
            if self?.followers.isEmpty == true { self?.stopWatching() }
        }
    }

    /// Forgets the state when a feature that published it stops, unless someone follows the database.
    public func clearUnlessFollowed() {
        // The followers' watcher keeps it right.
        guard followers.isEmpty else { return }
        // Nobody knows any more.
        isOn = nil
    }

    /// Reads the database.
    func reload() {
        // Only while following.
        guard let directory else { return }
        // Unreadable means unknown.
        isOn = FocusDatabase.isFocusOn(in: directory)
    }

    /// Watches the folder; any write in it leads to a read soon after.
    /// - Parameter directory: The folder.
    private func watch(_ directory: URL) {
        // Open the folder for events only.
        let descriptor = open(directory.path, O_EVTONLY)
        // Unreadable without Full Disk Access.
        guard descriptor >= 0 else { return }
        // A source for writes, renames and deletes in the folder.
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete, .extend], queue: .main)
        // On change.
        source.setEventHandler { [weak self] in
            // The main queue is the main actor.
            MainActor.assumeIsolated {
                // Read soon.
                self?.scheduleReload()
            }
        }
        // Close the folder when the source goes.
        source.setCancelHandler {
            // Release the descriptor.
            close(descriptor)
        }
        // Start watching.
        source.resume()
        // Kept until the last follower goes.
        self.source = source
    }

    /// Reads once the files have settled.
    private func scheduleReload() {
        // Drop a pending read.
        pendingRead?.cancel()
        // Wait, then read.
        pendingRead = Task { @MainActor [weak self] in
            // Let the writes finish.
            try? await Task.sleep(for: Self.settleDelay)
            // Cancelled by a newer change.
            guard !Task.isCancelled else { return }
            // Read.
            self?.reload()
        }
    }

    /// Stops watching and forgets the state.
    private func stopWatching() {
        // No pending read.
        pendingRead?.cancel()
        // Forget it.
        pendingRead = nil
        // Stop watching (closes the folder).
        source?.cancel()
        // Forget it.
        source = nil
        // No folder.
        directory = nil
        // Nobody knows any more.
        isOn = nil
    }

    /// Tells every follower about a change.
    private func tellFollowers() {
        // One by one.
        for follower in followers.values { follower(isOn) }
    }
}

extension FocusDatabase {
    /// The file that says which Focus is on.
    public static let assertionsFile = "Assertions.json"

    /// Whether a Focus is on, or nil when the database can't be read.
    /// - Parameter directory: The database folder.
    public static func isFocusOn(in directory: URL) -> Bool? {
        // The file; unreadable without Full Disk Access.
        guard let data = try? Data(contentsOf: directory.appendingPathComponent(assertionsFile)) else { return nil }
        // Any mode.
        return activeModeID(in: data) != nil
    }

    /// The identifier of the Focus that's on, from `Assertions.json`; nil when none is.
    /// - Parameter data: The file.
    public static func activeModeID(in data: Data) -> String? {
        // The records.
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let records = root["data"] as? [[String: Any]]
        else { return nil }
        // The newest assertion wins.
        var newest: (id: String, start: Double)?
        // Each device's record.
        for record in records {
            // What's asserted there; empty while no Focus is on.
            guard let assertions = record["storeAssertionRecords"] as? [[String: Any]] else { continue }
            // Each one.
            for assertion in assertions {
                // The mode it turns on.
                guard let details = assertion["assertionDetails"] as? [String: Any],
                    let id = details["assertionDetailsModeIdentifier"] as? String
                else { continue }
                // When it began.
                let start = (assertion["assertionStartDateTimestamp"] as? NSNumber)?.doubleValue ?? 0
                // Later ones replace earlier ones.
                if newest == nil || start >= (newest?.start ?? 0) { newest = (id, start) }
            }
        }
        // Its mode.
        return newest?.id
    }
}
