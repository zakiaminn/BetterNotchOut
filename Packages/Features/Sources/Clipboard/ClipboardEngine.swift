// AppKit provides NSPasteboard.
import AppKit
// OSLog provides Logger.
import OSLog
// SystemBridge posts the synthetic ⌘V.
import SystemBridge

/// What the engine tells the main actor after each kept copy.
struct CaptureNotice: Sendable, Equatable {
    /// The clip's row.
    var id: Int64
    /// False when the same content moved to the top.
    var isNew: Bool
    /// Its kind.
    var kind: ClipKind
    /// Its fingerprint, for copy-twice detection.
    var hash: String
    /// When it was seen.
    var date: Date
    /// How far the change count moved.
    var changeDelta: Int
    /// The link, for previews.
    var link: String?
}

/// The settings the engine needs, pushed from the main actor whenever they change.
struct ClipboardConfiguration: Sendable, Equatable {
    /// How many unpinned clips to keep.
    var historyLimit = 200
    /// Tracking-parameter handling.
    var linkCleaning = LinkCleaning.offer
    /// Seconds after the last copy before the clipboard is emptied; 0 never.
    var autoClearAfter: Double = 0
    /// The privacy rules.
    var policy = ClipboardPrivacyPolicy()
}

/// The clipboard's background side: the watcher, the store, captures, pastes and auto-clear.
///
/// An actor, so nothing here runs on the main thread: the pasteboard is read and written, images
/// are downsampled and the database is opened and written off the UI thread. The main actor only
/// gets small notices and summaries.
actor ClipboardEngine {
    /// Which pasteboard to watch and write (a private one in tests).
    private let pasteboardName: NSPasteboard.Name
    /// Where the database lives, or nil for an in-memory store (tests).
    private let storeURL: URL?
    /// The feature's log.
    private let logger: Logger
    /// Receives notices on the main actor.
    private let onCapture: @Sendable @MainActor (CaptureNotice) -> Void
    /// The watcher, while running.
    private var watcher: PasteboardWatcher?
    /// The store, once opened.
    private var store: ClipboardStore?
    /// Current settings.
    private var configuration = ClipboardConfiguration()
    /// The pending auto-clear.
    private var autoClearTask: Task<Void, Never>?
    /// Whether the system conditions are sampled (off in tests).
    private let readsSystemConditions: Bool

    /// Creates an engine; nothing runs until `start()`.
    /// - Parameters:
    ///   - pasteboardName: The pasteboard (general in the app).
    ///   - storeURL: The database file, or nil for memory.
    ///   - readsSystemConditions: Sample idle time and energy state for the poll schedule.
    ///   - logger: Where to log (never contents).
    ///   - onCapture: Receives notices on the main actor.
    init(
        pasteboardName: NSPasteboard.Name = .general, storeURL: URL?, readsSystemConditions: Bool = true,
        logger: Logger, onCapture: @escaping @Sendable @MainActor (CaptureNotice) -> Void
    ) {
        // Store everything.
        self.pasteboardName = pasteboardName
        // The database file.
        self.storeURL = storeURL
        // The switch.
        self.readsSystemConditions = readsSystemConditions
        // The log.
        self.logger = logger
        // The callback.
        self.onCapture = onCapture
    }

    /// The default database location: Application Support/BetterNotchOut/Clipboard/history.sqlite.
    static var defaultStoreURL: URL? {
        // The user's Application Support folder.
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appending(path: "BetterNotchOut/Clipboard/history.sqlite")
    }

    /// Opens the store on first use (so a feature that's started and stopped at once touches no
    /// files) and hands it back.
    func openStore() throws -> ClipboardStore {
        // Already open.
        if let store { return store }
        // On disk, or in memory for tests.
        let opened = try storeURL.map { try ClipboardStore.open(at: $0) } ?? ClipboardStore.inMemory()
        // Keep it.
        store = opened
        // Hand it back.
        return opened
    }

    /// Starts watching. The first check happens after one poll interval, so starting and stopping
    /// at once never reads the pasteboard.
    func start() async {
        // Already running.
        guard watcher == nil else { return }
        // The watcher reports back here.
        let watcher = PasteboardWatcher(
            pasteboardName: pasteboardName, readsSystemConditions: readsSystemConditions, logger: logger
        ) { [weak self] event, delta in
            // Handle on the engine.
            await self?.handle(event, delta: delta)
        }
        // Apply the privacy rules.
        await watcher.setPolicy(configuration.policy)
        // Keep it.
        self.watcher = watcher
        // Go.
        await watcher.start()
    }

    /// Stops watching and cancels a pending auto-clear.
    func stop() async {
        // Stop the loop.
        await watcher?.stop()
        // Forget it.
        watcher = nil
        // No auto-clear after stopping.
        autoClearTask?.cancel()
        // Forget it.
        autoClearTask = nil
    }

    /// Applies new settings.
    /// - Parameter configuration: The settings.
    func configure(_ configuration: ClipboardConfiguration) async {
        // The previous limit.
        let oldLimit = self.configuration.historyLimit
        // Store them.
        self.configuration = configuration
        // The watcher's privacy rules.
        await watcher?.setPolicy(configuration.policy)
        // A lower limit trims now.
        if configuration.historyLimit < oldLimit, let store { try? await store.trim(limit: configuration.historyLimit) }
        // Auto-clear turned off: cancel a pending one.
        if configuration.autoClearAfter <= 0 {
            // Cancel.
            autoClearTask?.cancel()
            // Forget it.
            autoClearTask = nil
        }
    }

    /// Checks the pasteboard now (island opened, history shortcut, app switch).
    func checkNow() async {
        // Forward.
        await watcher?.checkNow()
    }

    /// Records the new frontmost app and checks (a copy is usually pasted in the next app).
    /// - Parameter bundleID: The app.
    func frontmostAppChanged(to bundleID: String?) async {
        // Forward.
        await watcher?.frontmostAppChanged(to: bundleID)
    }

    /// Stops or resumes polling for screen lock and sleep.
    /// - Parameter suspended: Locked or asleep.
    func setSuspended(_ suspended: Bool) async {
        // Forward.
        await watcher?.setSuspended(suspended)
    }

    /// Handles one change from the watcher.
    /// - Parameters:
    ///   - event: What changed.
    ///   - delta: How far the change count moved.
    private func handle(_ event: PasteboardEvent, delta: Int) async {
        // Only kept copies matter.
        guard case .captured(var capture) = event else { return }
        // Its kind.
        var kind = ClipClassifier.kind(of: capture)
        // Automatic link cleaning replaces the copy with the clean link.
        if kind == .link, configuration.linkCleaning == .automatic, let text = capture.plainText,
            let cleaned = LinkCleaner.clean(text)
        {
            // The clean link as text.
            let representations = [ClipRepresentation(item: 0, type: ClipTypes.plainText, data: Data(cleaned.utf8))]
            // Replace what's on the pasteboard (not recorded as another copy).
            await watcher?.write(representations)
            // Keep the clean one in history.
            capture.representations = representations
            // Still a link.
            kind = .link
            // Note it without the link itself.
            logger.debug("cleaned a copied link")
        }
        // The list text.
        let preview = ClipClassifier.preview(of: capture, kind: kind)
        // A small picture for images.
        let thumbnail =
            kind == .image
            ? capture.representations.first { ClipTypes.images.contains($0.type) }.flatMap {
                ImageThumbnails.thumbnail(from: $0.data)
            } : nil
        // Store it.
        do {
            // The store.
            let store = try openStore()
            // Insert or bump.
            let result = try await store.insert(
                capture, kind: kind, preview: preview, thumbnail: thumbnail, limit: configuration.historyLimit)
            // Tell the main actor.
            let notice = CaptureNotice(
                id: result.id, isNew: result.isNew, kind: kind, hash: capture.contentHash, date: capture.date,
                changeDelta: delta, link: kind == .link ? capture.plainText : nil)
            // Hop.
            await onCapture(notice)
        } catch {
            // Log the failure, not the content.
            logger.error("clipboard store write failed: \(error.localizedDescription, privacy: .public)")
        }
        // Arm auto-clear from this copy.
        await armAutoClear()
    }

    /// Schedules emptying the clipboard after the configured idle time (CLIP-08).
    private func armAutoClear() async {
        // Replace any pending one.
        autoClearTask?.cancel()
        // Off.
        guard configuration.autoClearAfter > 0, let watcher else {
            // Nothing pending.
            autoClearTask = nil
            // Done.
            return
        }
        // The count now; anything newer re-arms.
        let count = await watcher.changeCount
        // The delay.
        let delay = Duration.seconds(configuration.autoClearAfter)
        // One sleeping task, with generous leeway (exact timing doesn't matter here).
        autoClearTask = Task { [weak self] in
            // Wait.
            do { try await Task.sleep(for: delay, tolerance: delay * 0.1) } catch { return }
            // Clear if still unchanged.
            await self?.clearIfUnchanged(since: count)
        }
    }

    /// Empties the clipboard if nothing was copied since `count`.
    /// - Parameter count: The change count when armed.
    private func clearIfUnchanged(since count: Int) async {
        // Clear.
        if await watcher?.clear(ifUnchangedSince: count) == true {
            // Note it.
            logger.info("emptied the clipboard after the idle time")
        }
        // Done.
        autoClearTask = nil
    }

    /// Whether a pasted clip should land as plain text, and whether to press ⌘V.
    struct PasteOptions: Sendable {
        /// Strip formatting, then restore the clipboard (CLIP-04).
        var plainText = false
        /// Press ⌘V in the front app (needs Accessibility).
        var pressPaste = true
    }

    /// What a paste did.
    enum PasteOutcome: Sendable, Equatable {
        /// Pasted into the front app.
        case pasted
        /// Only copied: Accessibility is missing or pasting is off.
        case copied
        /// The clip is gone.
        case missing
    }

    /// Puts a clip on the pasteboard and, when allowed, presses ⌘V (CLIP-01, CLIP-04).
    /// - Parameters:
    ///   - id: The clip.
    ///   - options: Plain text, and whether to press ⌘V.
    func paste(id: Int64, options: PasteOptions) async -> PasteOutcome {
        // The bytes.
        guard let store = try? openStore(), let all = try? await store.representations(id: id), !all.isEmpty else {
            // Gone.
            return .missing
        }
        // Plain text keeps only the text.
        let representations = options.plainText ? all.filter { $0.type == ClipTypes.plainText } : all
        // Nothing left for plain text (an image): paste it as is.
        let chosen = representations.isEmpty ? all : representations
        // For plain text, remember what to restore.
        let previous = options.plainText ? await watcher?.snapshot() : nil
        // Put it on the pasteboard.
        await watcher?.write(chosen)
        // Move it to the top of history.
        try? await store.bump(id: id)
        // Only copy when pasting is off or not allowed.
        guard options.pressPaste, SyntheticKeys.canPost() else { return .copied }
        // Give the island a moment to close so the front app has focus again.
        try? await Task.sleep(for: .milliseconds(120))
        // ⌘V.
        let pressed = await SyntheticKeys.shared.pasteCommand()
        // Restore the previous contents after a plain-text paste (CLIP-04).
        if let previous, pressed {
            // The front app reads the pasteboard while handling ⌘V; wait for it.
            try? await Task.sleep(for: .milliseconds(400))
            // Put the old contents back.
            await watcher?.write(previous)
        }
        // Done.
        return pressed ? .pasted : .copied
    }

    /// Puts text on the pasteboard and, when allowed, presses ⌘V (saved snippets).
    /// - Parameters:
    ///   - text: The text.
    ///   - pressPaste: Whether to press ⌘V.
    /// - Returns: Whether it pasted (false: only copied).
    func pasteText(_ text: String, pressPaste: Bool) async -> Bool {
        // Onto the pasteboard as plain text.
        await watcher?.write([ClipRepresentation(item: 0, type: ClipTypes.plainText, data: Data(text.utf8))])
        // Only copy when pasting is off or not allowed.
        guard pressPaste, SyntheticKeys.canPost() else { return false }
        // Give the island a moment to close so the front app has focus again.
        try? await Task.sleep(for: .milliseconds(120))
        // ⌘V.
        return await SyntheticKeys.shared.pasteCommand()
    }

    /// Copies text the app made (a smart action's result, a rewrite), recording it as a new copy.
    /// - Parameter text: The text.
    func copyText(_ text: String) async {
        // Onto the pasteboard as plain text.
        await watcher?.write([ClipRepresentation(item: 0, type: ClipTypes.plainText, data: Data(text.utf8))])
        // Into history, so it's there to paste again.
        let capture = ClipCapture(
            representations: [ClipRepresentation(item: 0, type: ClipTypes.plainText, data: Data(text.utf8))],
            sourceBundleID: Bundle.main.bundleIdentifier, date: Date())
        // Its kind.
        let kind = ClipClassifier.kind(of: capture)
        // Insert.
        if let store = try? openStore() {
            // Ignore failures; the pasteboard already has it.
            _ = try? await store.insert(
                capture, kind: kind, preview: ClipClassifier.preview(of: capture, kind: kind), thumbnail: nil,
                limit: configuration.historyLimit)
        }
    }

    /// Types a snippet in place of its abbreviation (CLIP-10): deletes the abbreviation, pastes the
    /// text and puts the clipboard back.
    /// - Parameter expansion: The snippet.
    func expand(_ expansion: Expansion) async {
        // Needs Accessibility to post keys.
        guard SyntheticKeys.canPost() else { return }
        // What to restore.
        let previous = await watcher?.snapshot() ?? []
        // Remove the typed abbreviation.
        await SyntheticKeys.shared.deleteBackward(count: expansion.abbreviation.count)
        // The snippet on the pasteboard.
        await watcher?.write([ClipRepresentation(item: 0, type: ClipTypes.plainText, data: Data(expansion.text.utf8))])
        // Paste it.
        await SyntheticKeys.shared.pasteCommand()
        // Let the app read it.
        try? await Task.sleep(for: .milliseconds(400))
        // Restore.
        await watcher?.write(previous)
    }
}
