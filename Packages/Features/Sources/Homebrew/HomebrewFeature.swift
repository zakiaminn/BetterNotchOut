// NotchKit provides the feature protocol, tabs and commands.
import NotchKit

/// Homebrew without the terminal: search, install, update and remove (SYS-11).
@MainActor
final class HomebrewFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "homebrew"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Homebrew", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Search, install, update and remove Homebrew packages from the notch.", bundle: .texts)
    }
    /// The tab's ID.
    static let tabID = "homebrew"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the tab shows.
    let model: HomebrewModel

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The Mac's own Homebrew.
        self.init(context: context, client: BrewClient())
    }

    /// Creates the feature with its client (tests pass one that runs nothing).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - client: Asks Homebrew.
    init(context: FeatureContext, client: BrewClient) {
        // Kept.
        self.context = context
        // Asks only when the tab opens.
        model = HomebrewModel(client: client)
    }

    /// Adds the tab and the update command. Homebrew isn't asked anything until one is used.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Homebrew", bundle: .texts), systemImage: "mug", order: 78,
                preferredHeight: 250
            ) { [model] in
                // The list and the search.
                HomebrewTab(model: model)
            })
        // Say how a job went: it may take minutes, with the island closed.
        model.onJobEnd = { [weak self] title, worked in
            // Either way.
            self?.context.showPopup(
                IslandPopup(
                    systemImage: worked ? "checkmark.circle" : "exclamationmark.triangle",
                    title: worked
                        ? String(localized: "\(title): done", bundle: .texts)
                        : String(localized: "\(title): didn't work", bundle: .texts), duration: 4))
        }
        // Update from the palette.
        context.addCommands { [weak self] in
            // Nothing without Homebrew.
            guard let self, self.model.isAvailable else { return [] }
            // Updates everything.
            return [
                IslandCommand(
                    id: "homebrew.upgradeAll", title: String(localized: "Update Homebrew Packages", bundle: .texts),
                    systemImage: "mug", keywords: ["brew", "upgrade", "update"]
                ) { [weak self] in
                    // One job.
                    self?.model.upgradeAll()
                    // Where its progress shows.
                    self?.context.openTab(Self.tabID)
                }
            ]
        }
        // Note the start.
        context.logger.info("homebrew started")
    }

    /// Removes the tab and stops what's running.
    func stop() async {
        // Homebrew is asked to stop.
        model.cancel()
        // Nobody to tell.
        model.onJobEnd = nil
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("homebrew stopped")
    }

    /// The page: the switch is all there is.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "mug",
            order: FeatureSettingsPages.order, rows: [context.enabledRow()])
    }
}
