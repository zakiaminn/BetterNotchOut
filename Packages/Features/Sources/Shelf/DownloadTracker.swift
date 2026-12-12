// Foundation provides Progress and key-value observing.
import Foundation

/// One download as the island shows it.
struct DownloadEntry: Identifiable, Equatable, Sendable {
    /// Stable key for this download.
    let id: UUID
    /// The file's name, without the browser's temporary extension.
    var name: String
    /// How far along, 0…1; nil while unknown.
    var fraction: Double?
    /// Bytes done.
    var completedBytes: Int64
    /// Bytes in all, or 0 when unknown.
    var totalBytes: Int64
}

/// What the tracker reports.
enum DownloadEvent: Sendable {
    /// A download started (or was already running when tracking began).
    case started(DownloadEntry)
    /// A download moved on.
    case progressed(id: UUID, fraction: Double?, completedBytes: Int64, totalBytes: Int64)
    /// A download ended: finished, or cancelled or failed.
    case ended(id: UUID, name: String, finished: Bool)
}

/// Names and totals for downloads.
enum DownloadMath {
    /// Temporary extensions browsers add while downloading.
    static let temporaryExtensions = ["download", "crdownload", "part", "partial", "opdownload"]

    /// The name a download will have once finished: "file.zip.download" → "file.zip".
    /// - Parameter url: The file the progress is about.
    static func displayName(for url: URL) -> String {
        // The last part.
        let name = url.lastPathComponent
        // Its extension.
        let ext = (name as NSString).pathExtension.lowercased()
        // Strip a temporary one.
        return temporaryExtensions.contains(ext) ? (name as NSString).deletingPathExtension : name
    }

    /// The combined fraction for several downloads: by bytes when every total is known, else the
    /// average of the known fractions; nil when nothing is known.
    /// - Parameter entries: The downloads.
    static func overallFraction(_ entries: [DownloadEntry]) -> Double? {
        // Nothing.
        guard !entries.isEmpty else { return nil }
        // Every total known.
        if entries.allSatisfy({ $0.totalBytes > 0 }) {
            // Bytes done over bytes in all.
            let total = entries.reduce(Int64(0)) { $0 + $1.totalBytes }
            // Done.
            let done = entries.reduce(Int64(0)) { $0 + min($1.completedBytes, $1.totalBytes) }
            // The share.
            return Double(done) / Double(total)
        }
        // The fractions we know.
        let known = entries.compactMap(\.fraction)
        // None.
        guard !known.isEmpty else { return nil }
        // Their average.
        return known.reduce(0, +) / Double(known.count)
    }

    /// Whether a progress update is worth sending: at most every half second, but always at the end.
    /// - Parameters:
    ///   - fraction: The new fraction.
    ///   - last: When the last update was sent.
    ///   - now: Now.
    static func shouldSend(fraction: Double, last: Date?, now: Date) -> Bool {
        // The first, or the end.
        guard let last, fraction < 1 else { return true }
        // Half a second since the last.
        return now.timeIntervalSince(last) >= 0.5
    }
}

/// Follows file progress that apps publish for a folder (browsers do it for downloads), without
/// polling: macOS calls in when a download starts, key-value observing reports its progress.
///
/// The callbacks come on any thread; this class keeps its state under a lock and hands plain
/// values to `handler`.
final class DownloadTracker: @unchecked Sendable {
    /// One followed download.
    private struct Followed {
        /// The progress object (kept to cancel it).
        let progress: Progress
        /// Its observation.
        let observation: NSKeyValueObservation
        /// The name shown.
        let name: String
        /// When the last update was sent.
        var lastSent: Date?
    }

    /// Guards `followed` and `subscriber`.
    private let lock = NSLock()
    /// Downloads being followed.
    private var followed: [UUID: Followed] = [:]
    /// The subscription, while on.
    private var subscriber: Any?
    /// Receives events on any thread.
    private let handler: @Sendable (DownloadEvent) -> Void

    /// Creates a tracker; nothing happens until `start(folder:)`.
    /// - Parameter handler: Receives events on any thread.
    init(handler: @escaping @Sendable (DownloadEvent) -> Void) {
        // Keep it.
        self.handler = handler
    }

    /// Starts following progress published for files in a folder.
    /// - Parameter folder: The folder (Downloads).
    func start(folder: URL) {
        // Subscribe; macOS calls back for each published progress, now and later.
        let token = Progress.addSubscriber(forFileURL: folder) { [weak self] progress in
            // Stopped already.
            guard let self else { return nil }
            // Follow it.
            let id = follow(progress)
            // Called when it's unpublished (finished, cancelled or failed).
            return { [weak self] in
                // Stop following.
                self?.unfollow(id)
            }
        }
        // Keep the token.
        lock.withLock { subscriber = token }
    }

    /// Stops following everything.
    func stop() {
        // Take the token and the observations.
        let (token, all) = lock.withLock {
            // Take.
            let taken = (subscriber, followed)
            // Clear.
            subscriber = nil
            // Clear.
            followed = [:]
            // Hand out.
            return taken
        }
        // Unsubscribe.
        if let token { Progress.removeSubscriber(token) }
        // End the observations.
        for entry in all.values { entry.observation.invalidate() }
    }

    /// Cancels a download, if its app allows it.
    /// - Parameter id: The download.
    func cancel(_ id: UUID) {
        // The progress.
        let progress = lock.withLock { followed[id]?.progress }
        // Cancel when allowed.
        if let progress, progress.isCancellable { progress.cancel() }
    }

    /// Starts following one progress object.
    /// - Parameter progress: The published progress.
    private func follow(_ progress: Progress) -> UUID {
        // A key.
        let id = UUID()
        // The file's name.
        let name =
            progress.fileURL.map(DownloadMath.displayName(for:)) ?? String(localized: "Download", bundle: .module)
        // Watch the fraction.
        let observation = progress.observe(\.fractionCompleted, options: [.new]) { [weak self] progress, _ in
            // Report it.
            self?.report(id, progress)
        }
        // Remember it.
        lock.withLock {
            // Store.
            followed[id] = Followed(progress: progress, observation: observation, name: name, lastSent: Date())
        }
        // Tell the island.
        handler(.started(Self.entry(id: id, name: name, progress: progress)))
        // The key.
        return id
    }

    /// Sends a progress update when it's due.
    /// - Parameters:
    ///   - id: The download.
    ///   - progress: Its progress.
    private func report(_ id: UUID, _ progress: Progress) {
        // The fraction.
        let fraction = progress.fractionCompleted
        // Decide under the lock.
        let due = lock.withLock { () -> Bool in
            // Still followed.
            guard var entry = followed[id] else { return false }
            // Rate-limited.
            guard DownloadMath.shouldSend(fraction: fraction, last: entry.lastSent, now: Date()) else { return false }
            // Sent now.
            entry.lastSent = Date()
            // Store.
            followed[id] = entry
            // Due.
            return true
        }
        // Not yet.
        guard due else { return }
        // The values.
        let entry = Self.entry(id: id, name: "", progress: progress)
        // Send.
        handler(
            .progressed(
                id: id, fraction: entry.fraction, completedBytes: entry.completedBytes, totalBytes: entry.totalBytes))
    }

    /// Stops following one download and says how it ended.
    /// - Parameter id: The download.
    private func unfollow(_ id: UUID) {
        // Take it.
        guard let entry = lock.withLock({ followed.removeValue(forKey: id) }) else { return }
        // Stop observing.
        entry.observation.invalidate()
        // Finished when complete and not cancelled.
        let finished =
            !entry.progress.isCancelled && (entry.progress.isFinished || entry.progress.fractionCompleted >= 0.999)
        // Tell the island.
        handler(.ended(id: id, name: entry.name, finished: finished))
    }

    /// The plain values of a progress object.
    /// - Parameters:
    ///   - id: The download.
    ///   - name: Its name.
    ///   - progress: The progress.
    private static func entry(id: UUID, name: String, progress: Progress) -> DownloadEntry {
        // Unknown until the total is known.
        let known = !progress.isIndeterminate && progress.totalUnitCount > 0
        // The values.
        return DownloadEntry(
            id: id, name: name, fraction: known ? progress.fractionCompleted : nil,
            completedBytes: max(progress.completedUnitCount, 0), totalBytes: known ? progress.totalUnitCount : 0)
    }
}
