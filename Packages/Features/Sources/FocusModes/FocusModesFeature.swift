// Foundation provides files and dispatch sources.
import Foundation
// NotchKit provides the Feature protocol, status items and the Focus database location.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Focus Modes' settings (TIME-09). Keys start with `focusModes.`.
enum FocusModesSettings {
    /// Which Shortcut turns each mode on (and Focus off), as "<mode id>\t<shortcut name>" lines.
    static let shortcuts = SettingKey<[String]>("focusModes.shortcuts", default: [])
    /// Show the active Focus's symbol beside the notch.
    static let showStatus = SettingKey<Bool>("focusModes.showStatus", default: true)
    /// Whether a popup shows when the Focus changes.
    static let popup = SettingKey<Bool>("focusModes.popup", default: true)
}

/// What the Focus tab shows.
@MainActor
@Observable
final class FocusModesModel {
    /// The modes and the active one.
    var snapshot = FocusSnapshot()
    /// The Shortcut for each mode.
    var shortcuts = FocusShortcutMap()
    /// A Shortcut is running.
    var isSwitching = false
    /// Why the last switch didn't happen, if it didn't.
    var problem: FocusProblem?

    /// Creates an empty model.
    init() {}
}

/// Why a switch didn't happen.
enum FocusProblem: Equatable, Sendable {
    /// No Shortcut is set for that mode (or for turning Focus off).
    case noShortcut
    /// The Shortcut ran but failed.
    case shortcutFailed(String)
}

/// Shows the active Focus beside the notch, lists the modes in a tab, and switches them through
/// the user's own Shortcuts (TIME-09). Reading the mode list needs Full Disk Access.
@MainActor
final class FocusModesFeature: Feature {
    /// Stable key; also names its settings (`focusModes.*`) and its tab.
    static let id: FeatureID = "focusModes"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// The Focus database is behind Full Disk Access.
    static var requiredPermissions: Set<Permission> {
        // Reading ~/Library/DoNotDisturb needs it.
        [.fullDiskAccess]
    }
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Focus Modes", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "See which Focus is on and switch modes from the notch with your Shortcuts.", bundle: .texts)
    }
    /// The ID of the symbol beside the notch.
    static let statusID = "focusModes.active"
    /// How long to wait after a change before reading (the files are written in bursts).
    static let settleDelay: Duration = .milliseconds(300)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The database folder.
    private let directory: URL
    /// Runs the user's Shortcuts.
    private let runner: any ShortcutRunning
    /// The tab's state.
    let model = FocusModesModel()
    /// The symbol beside the notch, while shown.
    private var statusToken: ResourceLedger.Token?
    /// The mode whose symbol is shown, so an unchanged mode isn't posted again.
    private var statusModeID: String?
    /// A pending re-read.
    private var reloadTask: Task<Void, Never>?
    /// Where other features learn whether a Focus is on.
    private let focusState: SystemFocus
    /// Whether the database has been read since start, so the first read doesn't announce.
    private var hasRead = false
    /// The mode that was on at the last read.
    private var lastActiveID: String?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real database and Shortcuts.
        self.init(
            context: context, directory: FocusDatabase.directory, runner: ShortcutsCommand(), focusState: .shared)
    }

    /// Creates the feature with its folder and runner (tests pass their own).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - directory: The database folder.
    ///   - runner: Runs the user's Shortcuts.
    ///   - focusState: Where to publish whether a Focus is on.
    init(context: FeatureContext, directory: URL, runner: any ShortcutRunning, focusState: SystemFocus) {
        // Keep the context.
        self.context = context
        // The folder.
        self.directory = directory
        // The runner.
        self.runner = runner
        // The shared state.
        self.focusState = focusState
    }

    /// Reads the modes, watches the database and adds the tab.
    func start() async throws {
        // The Shortcut map.
        model.shortcuts = FocusShortcutMap(lines: context.settings[FocusModesSettings.shortcuts])
        // Follow edits to it.
        context.onSettingChange(FocusModesSettings.shortcuts) { [weak self] lines in
            // Re-read the map.
            self?.model.shortcuts = FocusShortcutMap(lines: lines)
        }
        // The status option.
        context.onSettingChange(FocusModesSettings.showStatus) { [weak self] _ in self?.updateStatus() }
        // Watch the folder for changes.
        watchDirectory()
        // The tab.
        context.addTab(
            IslandTab(
                id: "focusModes", title: String(localized: "Focus", bundle: .texts), systemImage: "moon.fill",
                preferredHeight: 120
            ) { [model, weak self] in
                // The modes.
                FocusModesView(model: model) { id in self?.switchTo(id) }
            })
        // A pending read is cancelled on stop.
        context.resources.track(.task) { [weak self] in self?.reloadTask?.cancel() }
        // The first read.
        await reload()
        // Note the start.
        context.logger.info("focus modes feature started")
        // The lock screen and the pet can know which Focus is on.
        context.offerGlance(
            \.focus,
            GlanceSource(read: { [model] in
                // Its name and symbol.
                model.snapshot.active.map { FocusGlance(name: $0.name, systemImage: $0.symbol) }
            }))
    }

    /// Releases the watcher, tab and status.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forget the pending read.
        reloadTask = nil
        // And the status.
        statusToken = nil
        // Nothing shown.
        statusModeID = nil
        // Nobody knows any more, unless another feature follows the database.
        focusState.clearUnlessFollowed()
        // The next start reads afresh.
        hasRead = false
        // Note the stop.
        context.logger.info("focus modes feature stopped")
    }

    /// Reads the database off the main thread and updates the tab and status.
    func reload() async {
        // The folder, for the background read.
        let directory = directory
        // Read off the main thread.
        let snapshot = await Task.detached(priority: .utility) { FocusStore.read(from: directory) }.value
        // Only real changes reach the view.
        if model.snapshot != snapshot { model.snapshot = snapshot }
        // Tell other features; an empty list means the database couldn't be read.
        focusState.isOn = snapshot.modes.isEmpty ? nil : snapshot.activeID != nil
        // A popup for a change.
        announceChange(to: snapshot)
        // The status follows.
        updateStatus()
    }

    /// Shows a short popup when the Focus changed since the last read (AUD-05).
    /// - Parameter snapshot: What was just read.
    private func announceChange(to snapshot: FocusSnapshot) {
        // The first read only sets the baseline.
        guard hasRead else {
            // Read once now.
            hasRead = true
            // The mode on at start.
            lastActiveID = snapshot.activeID
            // Nothing to announce.
            return
        }
        // Unchanged: nothing to say.
        guard snapshot.activeID != lastActiveID else { return }
        // Remember the new mode.
        lastActiveID = snapshot.activeID
        // Popups can be turned off.
        guard context.settings[FocusModesSettings.popup] else { return }
        // A mode came on.
        if let active = snapshot.active {
            // Its symbol and name.
            context.showPopup(
                IslandPopup(systemImage: active.symbol, title: String(localized: "\(active.name) on", bundle: .texts)))
        } else {
            // Focus went off.
            context.showPopup(IslandPopup(systemImage: "moon", title: String(localized: "Focus off", bundle: .texts)))
        }
    }

    /// Turns a mode on, or Focus off (nil), by running the Shortcut set for it.
    /// - Parameter modeID: The mode, or nil for off.
    func switchTo(_ modeID: String?) {
        // The Shortcut for it.
        guard let name = model.shortcuts[modeID ?? FocusShortcutMap.offKey] else {
            // Say what's missing.
            model.problem = .noShortcut
            // Done.
            return
        }
        // Clear any old problem.
        model.problem = nil
        // Busy.
        model.isSwitching = true
        // Run it off the main thread.
        Task { @MainActor [weak self, runner] in
            // Run.
            let ok = await runner.run(name)
            // The feature may have stopped.
            guard let self else { return }
            // Not busy.
            self.model.isSwitching = false
            // A failure is shown in the tab.
            if !ok { self.model.problem = .shortcutFailed(name) }
            // Read the result (the watcher usually catches it first).
            await self.reload()
        }
    }

    /// Re-reads after the database settles.
    private func scheduleReload() {
        // Drop a pending read.
        reloadTask?.cancel()
        // Wait, then read.
        reloadTask = Task { @MainActor [weak self] in
            // Let the writes finish.
            try? await Task.sleep(for: Self.settleDelay)
            // Cancelled by a newer change.
            guard !Task.isCancelled else { return }
            // Read.
            await self?.reload()
        }
    }

    /// Watches the database folder; any write in it triggers a re-read.
    private func watchDirectory() {
        // Open the folder for events only.
        let descriptor = open(directory.path, O_EVTONLY)
        // Unreadable (no Full Disk Access yet): the tab says so.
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
        // Released with the feature.
        context.resources.track(.observer) {
            // Stop watching (closes the folder).
            source.cancel()
        }
    }

    /// Shows or hides the active Focus's symbol beside the notch.
    private func updateStatus() {
        // The mode to show, if any.
        let wanted = context.settings[FocusModesSettings.showStatus] ? model.snapshot.active : nil
        // Already showing it: nothing to do.
        guard wanted?.id != statusModeID || (wanted != nil) != (statusToken != nil) else { return }
        // Remember it.
        statusModeID = wanted?.id
        // Take down the old one.
        if let statusToken {
            // Remove it.
            context.resources.release(statusToken)
            // Forget it.
            self.statusToken = nil
        }
        // Show the new one, when wanted and a mode is on.
        guard let active = wanted else { return }
        // On the leading side.
        statusToken = context.showStatus(
            IslandStatusItem(
                id: Self.statusID, systemImage: active.symbol, side: .leading,
                accessibilityLabel: String(localized: "\(active.name) is on", bundle: .texts)))
    }
}
