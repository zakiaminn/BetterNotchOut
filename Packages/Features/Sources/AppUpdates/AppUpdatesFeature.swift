// AppKit opens apps and pages.
import AppKit
// Homebrew updates its own apps.
import Homebrew
// NotchKit provides the feature protocol, tabs and popups.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// The App Updates feature's settings.
enum AppUpdatesSettings {
    /// Look once a day and say when there's something.
    static let checksDaily = SettingKey<Bool>("appUpdates.checksDaily", default: false)
    /// When it last looked, in seconds since 1970.
    static let lastCheck = SettingKey<Double>("appUpdates.lastCheck", default: 0)
}

/// What the Updates tab shows.
@MainActor
@Observable
final class AppUpdatesModel {
    /// The updates; nil until somebody looked.
    var updates: [AppUpdate]?
    /// Whether somebody is looking.
    var isChecking = false
    /// When they were looked for.
    var checked: Date?
    /// The Homebrew app being updated.
    var installing: String?
    /// Homebrew apps that couldn't be updated here, with the reason.
    var problems: [String: String] = [:]
}

/// Updates from the App Store, apps' own feeds and Homebrew in one list (SYS-10).
///
/// It looks when the tab opens, or once a day when the user turned that on. App Store apps and
/// apps with their own updater are updated by those; Homebrew apps are updated right here.
@MainActor
final class AppUpdatesFeature: Feature {
    /// Stable key; also names its settings (`appUpdates.*`).
    static let id: FeatureID = "appUpdates"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "App Updates", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "See updates from the App Store, apps' own updaters and Homebrew in one list.", bundle: .texts)
    }
    /// The tab's ID.
    static let tabID = "appUpdates"
    /// How old a list may be when the tab opens.
    static let freshFor: TimeInterval = 6 * 60 * 60
    /// A day.
    static let day: TimeInterval = 24 * 60 * 60

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Looks for updates.
    private let checker: UpdateChecker
    /// What the tab shows.
    let model = AppUpdatesModel()
    /// The hourly look at the clock, while daily checks are on.
    private var timerToken: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real apps and servers.
        self.init(context: context, checker: UpdateChecker())
    }

    /// Creates the feature with its checker (tests pass one that asks nobody).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - checker: Looks for updates.
    init(context: FeatureContext, checker: UpdateChecker) {
        // Kept.
        self.context = context
        // Kept.
        self.checker = checker
    }

    /// Adds the tab. Nothing is asked until it opens, or a day is over.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Updates", bundle: .texts),
                systemImage: "arrow.down.app", order: 80, preferredHeight: 220
            ) { [weak self, model] in
                // The list.
                AppUpdatesTab(
                    model: model, onOpen: { self?.checkIfOld() }, onCheck: { self?.checkSoon() },
                    onUpdate: { self?.update($0) })
            })
        // Look from the palette.
        context.addCommands { [weak self] in
            // One command.
            [
                IslandCommand(
                    id: "appUpdates.check", title: String(localized: "Check for App Updates", bundle: .texts),
                    systemImage: "arrow.down.app", keywords: ["update", "upgrade", "sparkle", "app store"]
                ) {
                    // Look.
                    self?.checkSoon()
                    // Where the list shows.
                    self?.context.openTab(Self.tabID)
                }
            ]
        }
        // Daily, if wanted.
        followClock()
        // And whenever that changes.
        context.onSettingChange(AppUpdatesSettings.checksDaily) { [weak self] _ in self?.followClock() }
        // Note the start.
        context.logger.info("app updates started")
    }

    /// Removes the tab and the timer.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forgotten.
        timerToken = nil
        // Nobody is looking any more.
        model.isChecking = false
        // Note the stop.
        context.logger.info("app updates stopped")
    }

    /// Looks at the clock every hour while daily checks are on.
    private func followClock() {
        // Whether they are.
        let wanted = context.settings[AppUpdatesSettings.checksDaily]
        // Start.
        if wanted, timerToken == nil {
            // Every hour, whenever it suits macOS.
            timerToken = context.resources.repeating(every: 60 * 60, leeway: 0.5) { [weak self] in
                // Once a day is over.
                self?.checkDaily()
            }
        } else if !wanted, let token = timerToken {
            // Stop.
            context.resources.release(token)
            // Forgotten.
            timerToken = nil
        }
    }

    /// Looks when the last look is a day ago, and says when there's something.
    func checkDaily(now: Date = Date()) {
        // The last look.
        let last = context.settings[AppUpdatesSettings.lastCheck]
        // Less than a day ago.
        guard now.timeIntervalSince1970 - last >= Self.day else { return }
        // In the background.
        context.resources.task { [weak self] in
            // Look.
            await self?.check()
            // What was found.
            guard let count = self?.model.updates?.count, count > 0 else { return }
            // Said once a day.
            self?.context.showPopup(
                IslandPopup(
                    systemImage: "arrow.down.app",
                    title: count == 1
                        ? String(localized: "1 app update", bundle: .texts)
                        : String(localized: "\(count) app updates", bundle: .texts), duration: 4,
                    alert: .updates))
        }
    }

    /// Looks when the list on the tab is old.
    func checkIfOld() {
        // Fresh enough.
        if let checked = model.checked, Date().timeIntervalSince(checked) < Self.freshFor { return }
        // Look.
        checkSoon()
    }

    /// Looks in the background.
    private func checkSoon() {
        // Gone when the feature stops.
        context.resources.task { [weak self] in await self?.check() }
    }

    /// Looks now.
    func check() async {
        // Once at a time.
        guard !model.isChecking else { return }
        // Busy.
        model.isChecking = true
        // Everywhere.
        let updates = await checker.check()
        // Stopped meanwhile.
        guard !Task.isCancelled else { return }
        // Shown.
        model.updates = updates
        // Just now.
        model.checked = Date()
        // Remembered across restarts.
        context.settings[AppUpdatesSettings.lastCheck] = Date().timeIntervalSince1970
        // Done.
        model.isChecking = false
    }

    /// Updates an app the way it wants to be updated.
    /// - Parameter update: The update.
    func update(_ update: AppUpdate) {
        // By source.
        switch update.source {
        // The App Store installs it from its page.
        case .appStore: if let page = update.page { NSWorkspace.shared.open(page) }
        // The app's own updater does it.
        case .sparkle: InstalledApp(name: update.name, path: update.path).open()
        // Right here.
        case .homebrew: upgradeWithBrew(update)
        }
    }

    /// Has Homebrew update an app.
    /// - Parameter update: The update.
    private func upgradeWithBrew(_ update: AppUpdate) {
        // One at a time.
        guard model.installing == nil else { return }
        // Busy.
        model.installing = update.id
        // A fresh start.
        model.problems[update.id] = nil
        // Its name in Homebrew.
        let package = BrewPackage(name: String(update.id.dropFirst("homebrew/".count)), kind: .cask, title: update.name)
        // In the background.
        context.resources.task { [weak self, checker] in
            // Try.
            do {
                // Homebrew's own lines are shown on its tab only.
                try await checker.brew.upgrade(package) { _ in }
                // Off the list.
                self?.model.updates?.removeAll { $0.id == update.id }
            } catch BrewFailure.needsTerminal(let command) {
                // Only a terminal can ask for the password.
                self?.model.problems[update.id] = String(
                    localized: "Asks for your password. Run “\(command)” in Terminal.", bundle: .texts)
            } catch BrewFailure.said(let reason) {
                // Homebrew's own words.
                self?.model.problems[update.id] = reason
            } catch {
                // The feature stopped.
                self?.model.problems[update.id] = nil
            }
            // Done.
            self?.model.installing = nil
        }
    }

    /// The page: the switch and daily checks, with who is asked.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "arrow.down.app",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Daily checks.
                SettingsRow(
                    id: "checksDaily", title: String(localized: "Check every day", bundle: .texts),
                    section: String(localized: "Options", bundle: .texts),
                    keywords: ["daily", "automatic", "background"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: AppUpdatesSettings.checksDaily,
                        title: String(localized: "Check every day", bundle: .texts),
                        detail: String(
                            localized:
                                "Otherwise it checks when you open the tab. Checking asks Apple about your App Store apps, each other app's own update feed, and Homebrew.",
                            bundle: .texts))
                },
            ])
    }
}
