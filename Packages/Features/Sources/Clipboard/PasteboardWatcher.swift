// AppKit provides NSPasteboard.
import AppKit
// OSLog provides Logger.
import OSLog

/// What the watcher reports for each change it sees.
enum PasteboardEvent: Sendable, Equatable {
    /// A copy to keep.
    case captured(ClipCapture)
    /// A copy that was skipped, and why (only the reason is ever logged).
    case skipped(ClipSkipReason)
}

/// Watches a pasteboard's `changeCount` off the main thread on the `PollPolicy` schedule and reads
/// new copies (CLIP-01), applying the privacy policy before any bytes are read (CLIP-02).
///
/// Everything here runs on the actor's executor (the shared concurrency pool), never on the main
/// thread. The pasteboard is a named one in tests and the general one in the app.
actor PasteboardWatcher {
    /// The pasteboard watched.
    private let pasteboard: NSPasteboard
    /// Receives each change.
    private let onEvent: @Sendable (PasteboardEvent, _ changeDelta: Int) async -> Void
    /// The feature's log (never given clipboard contents).
    private let logger: Logger
    /// Whether to sample idle time, Low Power Mode and thermal state (tests turn it off).
    private let readsSystemConditions: Bool
    /// The change count last seen, or nil before the first check.
    private var lastChangeCount: Int?
    /// When the pasteboard last changed.
    private var lastChange: Date?
    /// Change counts written by the app itself (pastes), which aren't new copies.
    private var ownChangeCounts: Set<Int> = []
    /// The privacy rules.
    private var policy = ClipboardPrivacyPolicy()
    /// The frontmost app, used as the source when a copy doesn't name one.
    private var frontmostBundleID: String?
    /// Locked or asleep.
    private var isSuspended = false
    /// The polling loop, while running.
    private var loop: Task<Void, Never>?

    /// Creates a watcher; nothing runs until `start()`.
    /// - Parameters:
    ///   - pasteboardName: Which pasteboard to watch (a private named one in tests).
    ///   - readsSystemConditions: Sample idle time and energy state for the schedule.
    ///   - logger: Where to log counts and reasons.
    ///   - onEvent: Receives each change and how far the change count moved.
    init(
        pasteboardName: NSPasteboard.Name, readsSystemConditions: Bool = true, logger: Logger,
        onEvent: @escaping @Sendable (PasteboardEvent, Int) async -> Void
    ) {
        // Resolve the pasteboard here, on the actor's side of the boundary.
        self.pasteboard = NSPasteboard(name: pasteboardName)
        // Keep the switch.
        self.readsSystemConditions = readsSystemConditions
        // Keep the log.
        self.logger = logger
        // Keep the callback.
        self.onEvent = onEvent
    }

    /// Starts polling. The first check only records the current change count: whatever is on the
    /// pasteboard at launch isn't a new copy.
    func start() {
        // Already running.
        guard loop == nil else { return }
        // Start the loop.
        loop = Task { [weak self] in
            // Run until cancelled.
            await self?.run()
        }
    }

    /// Stops polling.
    func stop() {
        // Cancel the loop (it wakes from its sleep and ends).
        loop?.cancel()
        // Forget it.
        loop = nil
    }

    /// Whether the loop is running (for tests).
    var isRunning: Bool {
        // A loop task exists.
        loop != nil
    }

    /// Replaces the privacy rules.
    /// - Parameter policy: The new rules.
    func setPolicy(_ policy: ClipboardPrivacyPolicy) {
        // Store them.
        self.policy = policy
    }

    /// Records the frontmost app and checks at once: switching apps is when a copy is about to be pasted.
    /// - Parameter bundleID: The new frontmost app.
    func frontmostAppChanged(to bundleID: String?) async {
        // A copy seen now most likely came from the app being left, so check before updating.
        await checkNow()
        // Remember the new one.
        frontmostBundleID = bundleID
    }

    /// Stops polling while the screen is locked or asleep, and checks at once when it comes back.
    /// - Parameter suspended: Locked or asleep.
    func setSuspended(_ suspended: Bool) async {
        // No change.
        guard suspended != isSuspended else { return }
        // Store it.
        isSuspended = suspended
        // Coming back: catch anything copied meanwhile (by a script), then resume.
        if !suspended {
            // Check now.
            await checkNow()
            // Resume the loop.
            start()
        } else {
            // Going away: stop waking up.
            stop()
        }
    }

    /// Marks a change count as the app's own write (a paste), so it isn't recorded as a copy.
    /// - Parameter changeCount: The count after the write.
    func ignoreOwnWrite(changeCount: Int) {
        // Remember it.
        ownChangeCounts.insert(changeCount)
    }

    /// Puts clips on the pasteboard (pasting from history, restoring after a plain-text paste,
    /// auto-cleaned links). The write becomes the new baseline, so it's never recorded as a copy.
    /// - Parameter representations: The bytes, grouped by pasteboard item.
    /// - Returns: The change count after the write.
    @discardableResult
    func write(_ representations: [ClipRepresentation]) async -> Int {
        // Catch anything copied since the last look before replacing it.
        await checkNow()
        // Group by item, in order.
        let grouped = Dictionary(grouping: representations, by: \.item).sorted { $0.key < $1.key }
        // One pasteboard item per group.
        let items = grouped.map { _, group in
            // A fresh item.
            let item = NSPasteboardItem()
            // Each type's bytes.
            for representation in group {
                // Set them.
                item.setData(representation.data, forType: NSPasteboard.PasteboardType(representation.type))
            }
            // The item.
            return item
        }
        // Replace the contents.
        pasteboard.clearContents()
        // Write the items (an empty list leaves it empty).
        if !items.isEmpty { pasteboard.writeObjects(items) }
        // The new count is our own.
        let count = pasteboard.changeCount
        // It's the baseline now.
        lastChangeCount = count
        // Hand it back.
        return count
    }

    /// The pasteboard's current contents in the stored types (to restore after a plain-text paste).
    func snapshot() -> [ClipRepresentation] {
        // Each item's stored types.
        (pasteboard.pasteboardItems ?? []).enumerated().flatMap { index, item in
            // The types this item has.
            let itemTypes = Set(item.types.map(\.rawValue))
            // Each stored type it has.
            return ClipTypes.stored.filter { itemTypes.contains($0) }.compactMap { type in
                // Its bytes.
                item.data(forType: NSPasteboard.PasteboardType(type)).map {
                    // As a representation.
                    ClipRepresentation(item: index, type: type, data: $0)
                }
            }
        }
    }

    /// The change count right now (for auto-clear's "unchanged since" check).
    var changeCount: Int {
        // Ask the pasteboard.
        pasteboard.changeCount
    }

    /// Empties the pasteboard if nothing was copied since `expectedChangeCount` (CLIP-08).
    /// - Parameter expectedChangeCount: The count when the timer was armed.
    /// - Returns: Whether it was emptied.
    @discardableResult
    func clear(ifUnchangedSince expectedChangeCount: Int) -> Bool {
        // Something newer was copied: leave it.
        guard pasteboard.changeCount == expectedChangeCount else { return false }
        // Empty it; history keeps the clip.
        let count = pasteboard.clearContents()
        // Not a copy.
        lastChangeCount = count
        // Done.
        return true
    }

    /// The polling loop.
    private func run() async {
        // Until stopped.
        while !Task.isCancelled {
            // The conditions right now.
            let conditions = currentConditions()
            // Suspended: stop the loop; `setSuspended(false)` restarts it.
            guard let interval = PollPolicy.interval(for: conditions) else {
                // Forget the task so start() can make a new one.
                loop = nil
                // Leave.
                return
            }
            // Sleep with leeway so macOS can batch this wakeup with others.
            do {
                // The wait.
                try await Task.sleep(for: interval, tolerance: PollPolicy.tolerance(for: interval))
            } catch {
                // Cancelled: leave.
                return
            }
            // Look.
            await checkNow()
        }
    }

    /// The schedule's inputs.
    private func currentConditions() -> PollConditions {
        // Tests skip the system readings.
        guard readsSystemConditions else {
            // Only what the watcher tracks itself.
            return PollConditions(
                isSuspended: isSuspended,
                secondsSinceLastChange: lastChange.map { Date().timeIntervalSince($0) } ?? .infinity)
        }
        // Everything.
        return SystemConditionsReader.current(isSuspended: isSuspended, lastChange: lastChange, now: Date())
    }

    /// Checks the change count and reads a new copy if there is one.
    func checkNow() async {
        // Cheap: one call to the pasteboard server.
        let count = pasteboard.changeCount
        // The first look only sets the baseline.
        guard let previous = lastChangeCount else {
            // Baseline.
            lastChangeCount = count
            // Nothing new yet.
            return
        }
        // Unchanged: the common case.
        guard count != previous else { return }
        // How far it moved (two quick copies can land between checks).
        let delta = count - previous
        // Advance the baseline first so a re-entrant check doesn't read the same copy twice.
        lastChangeCount = count
        // The time of the change, for the burst rate.
        lastChange = Date()
        // Our own paste: not a copy.
        if ownChangeCounts.remove(count) != nil { return }
        // Read it (or decide to skip it).
        let event = read()
        // Log only the outcome, never the content.
        switch event {
        // Kept.
        case .captured(let capture):
            // Kinds of data and how many, nothing more.
            logger.debug("clipboard change kept (\(capture.representations.count) representations)")
        // Skipped.
        case .skipped(let reason):
            // The reason is safe to log.
            logger.debug("clipboard change skipped: \(reason.rawValue, privacy: .public)")
        }
        // Hand it on.
        await onEvent(event, delta)
    }

    /// Reads the pasteboard into a capture, checking the privacy rules before reading any bytes.
    private func read() -> PasteboardEvent {
        // The pasteboard's items (nil when empty).
        let items = pasteboard.pasteboardItems ?? []
        // Every type across items, plus the pasteboard-level list (markers can live on either).
        var types = Set(items.flatMap { $0.types.map(\.rawValue) })
        // Add the pasteboard-level types.
        types.formUnion((pasteboard.types ?? []).map(\.rawValue))
        // The source the copy names, else the frontmost app.
        let source =
            pasteboard.string(forType: NSPasteboard.PasteboardType(PasteboardMarkers.source))
            ?? frontmostBundleID
        // Privacy first: no bytes are read for a skipped copy.
        if let reason = policy.skipReason(types: types, sourceBundleID: source) {
            // Skip it.
            return .skipped(reason)
        }
        // The kept representations.
        var representations: [ClipRepresentation] = []
        // Each item in order.
        for (index, item) in items.enumerated() {
            // The types this item has.
            let itemTypes = Set(item.types.map(\.rawValue))
            // Each stored type it has, in the canonical order.
            for type in ClipTypes.stored where itemTypes.contains(type) {
                // The bytes; a lazy provider can fail.
                guard let data = item.data(forType: NSPasteboard.PasteboardType(type)) else { continue }
                // Oversized data is dropped.
                guard data.count <= ClipTypes.maxRepresentationBytes else { continue }
                // Keep it.
                representations.append(ClipRepresentation(item: index, type: type, data: data))
            }
        }
        // Nothing usable.
        guard !representations.isEmpty else { return .skipped(.unsupported) }
        // The capture.
        return .captured(ClipCapture(representations: representations, sourceBundleID: source, date: Date()))
    }
}
