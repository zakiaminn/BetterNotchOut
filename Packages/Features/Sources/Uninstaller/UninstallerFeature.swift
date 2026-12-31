// AppKit provides the running apps.
import AppKit
// NotchKit provides the feature protocol, tabs and popups.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// What the Uninstall tab shows.
@MainActor
@Observable
final class UninstallerModel {
    /// Every app; nil until they were read.
    var apps: [AppIdentity]?
    /// What's typed in the search field.
    var query = ""
    /// The chosen app.
    var selected: AppIdentity?
    /// Its files; nil while they're being looked for.
    var leftovers: [Leftover]?
    /// The files that go to the Trash.
    var chosen: Set<String> = []
    /// Whether files are being moved.
    var isMoving = false
    /// Files that couldn't be moved.
    var refused: [String] = []

    /// The apps that match what's typed.
    var shownApps: [AppIdentity] {
        // Everything without a search.
        (apps ?? []).filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
    }

    /// How much room the chosen files take.
    var chosenSize: UInt64 {
        // Added up.
        (leftovers ?? []).filter { chosen.contains($0.id) }.reduce(0) { $0 + $1.size }
    }
}

/// Moves an app and the files it would leave behind to the Trash (SYS-12). The user sees every file
/// first and picks what goes; nothing is deleted for good.
@MainActor
final class UninstallerFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "uninstaller"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "App Uninstaller", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Move an app to the Trash together with the files it would leave behind.", bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Finds and moves files.
    private let finder: any LeftoverFinding
    /// Whether an app is running, and asks it to quit if it is.
    private let quit: @MainActor (AppIdentity) -> Bool
    /// What the tab shows.
    let model = UninstallerModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real files and apps.
        self.init(context: context, finder: LeftoverScanner()) { app in
            // Every running copy from that place.
            let running = NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID)
                .filter { $0.bundleURL?.path == app.path }
            // Asked, so it can save; never forced.
            for app in running { app.terminate() }
            // Whether there was one.
            return !running.isEmpty
        }
    }

    /// Creates the feature with its finder (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - finder: Finds and moves files.
    ///   - quit: Asks a running app to quit; false when it isn't running.
    init(
        context: FeatureContext, finder: any LeftoverFinding, quit: @escaping @MainActor (AppIdentity) -> Bool
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.finder = finder
        // Kept.
        self.quit = quit
    }

    /// Adds the tab. Nothing is read until it opens.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: "uninstaller", title: String(localized: "Uninstall", bundle: .texts), systemImage: "trash.square",
                order: 82, preferredHeight: 240
            ) { [weak self, model] in
                // The apps, then one app's files.
                UninstallerTab(
                    model: model, onOpen: { await self?.loadApps() }, onPick: { self?.pick($0) },
                    onTrash: { self?.trash() })
            })
        // Note the start.
        context.logger.info("uninstaller started")
    }

    /// Removes the tab.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("uninstaller stopped")
    }

    /// Reads the apps. This one isn't offered: it can't remove itself while it runs.
    func loadApps() async {
        // Its own ID.
        let own = Bundle.main.bundleIdentifier
        // Everyone else.
        model.apps = await finder.apps().filter { $0.bundleID != own }
    }

    /// Chooses an app and looks for its files, or goes back to the list.
    /// - Parameter app: The app, or nil.
    func pick(_ app: AppIdentity?) {
        // Shown.
        model.selected = app
        // Not known yet.
        model.leftovers = nil
        // Nothing chosen.
        model.chosen = []
        // Nothing refused.
        model.refused = []
        // Back to the list.
        guard let app else { return }
        // Big folders take a moment.
        context.resources.task { [weak self, finder] in
            // Look.
            let leftovers = await finder.leftovers(of: app)
            // Another app was chosen meanwhile.
            guard let self, self.model.selected == app else { return }
            // Shown.
            self.model.leftovers = leftovers
            // Everything goes, unless the user says otherwise.
            self.model.chosen = Set(leftovers.map(\.id))
        }
    }

    /// Moves the chosen files to the Trash.
    func trash() {
        // An app, its files, and once at a time.
        guard let app = model.selected, let leftovers = model.leftovers, !model.isMoving, !model.chosen.isEmpty else {
            return
        }
        // A running app writes its files again.
        guard !quit(app) else {
            // Ask again once it's gone.
            context.showPopup(
                IslandPopup(
                    systemImage: "exclamationmark.triangle",
                    title: String(localized: "\(app.name) was asked to quit. Try again when it has.", bundle: .texts),
                    duration: 4))
            // Nothing moved.
            return
        }
        // Busy.
        model.isMoving = true
        // What goes, the app first.
        let paths = leftovers.map(\.path).filter { model.chosen.contains($0) }
        // In the background; finished even if the island closes.
        Task { @MainActor [weak self, finder] in
            // Moved.
            let refused = await finder.trash(paths)
            // Stopped meanwhile.
            guard let self else { return }
            // Done.
            self.model.isMoving = false
            // Said.
            self.context.showPopup(
                IslandPopup(
                    systemImage: refused.isEmpty ? "trash" : "exclamationmark.triangle",
                    title: refused.isEmpty
                        ? String(localized: "\(app.name) is in the Trash", bundle: .texts)
                        : String(localized: "Some files of \(app.name) couldn't be moved", bundle: .texts),
                    duration: 3))
            // All gone: back to the list.
            guard !refused.isEmpty else {
                // Nothing chosen.
                self.pick(nil)
                // Without the app.
                await self.loadApps()
                // Done.
                return
            }
            // What's left stays on screen.
            self.model.refused = refused
            // Only those.
            self.model.leftovers = leftovers.filter { !paths.contains($0.path) || refused.contains($0.path) }
            // Still chosen.
            self.model.chosen = Set(refused)
        }
    }

    /// The page: the switch and the optional permission.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "trash.square",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()]
                + context.permissionRows(
                    [.fullDiskAccess],
                    section: String(localized: "Optional: also finds sandboxed apps' files", bundle: .texts)))
    }
}
