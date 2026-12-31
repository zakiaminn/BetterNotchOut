// Foundation provides string folding for search.
import Foundation
// Observation provides the @Observable macro.
import Observation

/// What kind of thing a command is; the palette groups and ranks by it.
public enum CommandSection: String, CaseIterable, Sendable {
    /// Something the app does (snap a window, mute the microphone).
    case actions
    /// One of the island's tabs.
    case tabs
    /// An installed app.
    case apps
    /// A web page the user saved.
    case links
    /// A saved piece of text.
    case snippets
    /// A page or row in Settings.
    case settings
    /// A file on the Mac.
    case files
}

/// One thing the user can run by name: from the palette, a knock or the launcher wheel.
@MainActor
public struct IslandCommand: Identifiable {
    /// Stable key, unique across features (prefix it with the feature ID).
    public let id: String
    /// What it's called; searched first.
    public let title: String
    /// A short second line, or nil.
    public let subtitle: String?
    /// SF Symbol name.
    public let systemImage: String
    /// A file whose icon is shown instead of the symbol (apps and documents), or nil.
    public let iconPath: String?
    /// Extra search words.
    public let keywords: [String]
    /// What kind of thing it is.
    public let section: CommandSection
    /// Runs it.
    public let perform: @MainActor () -> Void

    /// Creates a command.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - title: What it's called.
    ///   - subtitle: A second line, or nil.
    ///   - systemImage: SF Symbol name.
    ///   - iconPath: A file whose icon to show, or nil.
    ///   - keywords: Extra search words.
    ///   - section: What kind of thing it is.
    ///   - perform: Runs it.
    public init(
        id: String, title: String, subtitle: String? = nil, systemImage: String, iconPath: String? = nil,
        keywords: [String] = [], section: CommandSection = .actions, perform: @escaping @MainActor () -> Void
    ) {
        // The key.
        self.id = id
        // The name.
        self.title = title
        // The second line.
        self.subtitle = subtitle
        // The symbol.
        self.systemImage = systemImage
        // The file's icon.
        self.iconPath = iconPath
        // The search words.
        self.keywords = keywords
        // The kind.
        self.section = section
        // The work.
        self.perform = perform
    }
}

/// Where a group of commands comes from. `load` runs only when someone asks for the commands
/// (the palette opening), so a source costs nothing the rest of the time.
@MainActor
public struct CommandSource: Identifiable {
    /// Stable key, usually the feature's ID.
    public let id: String
    /// Lists the commands as they are now.
    public let load: @MainActor () async -> [IslandCommand]

    /// Creates a source.
    /// - Parameters:
    ///   - id: Stable key.
    ///   - load: Lists the commands.
    public init(id: String, load: @escaping @MainActor () async -> [IslandCommand]) {
        // The key.
        self.id = id
        // The list.
        self.load = load
    }
}

/// Every command the app and its running features offer, for the palette, knocks and the wheel.
@MainActor
@Observable
public final class CommandRegistry {
    /// The sources, in the order they were added.
    public private(set) var sources: [CommandSource] = []

    /// Creates an empty registry.
    public init() {}

    /// Adds a source, replacing one with the same ID.
    /// - Parameter source: The source.
    public func add(_ source: CommandSource) {
        // Drop the older one.
        sources.removeAll { $0.id == source.id }
        // Add the new one.
        sources.append(source)
    }

    /// Removes a source; unknown IDs are ignored.
    /// - Parameter id: The source's ID.
    public func remove(id: String) {
        // Filter it out.
        sources.removeAll { $0.id == id }
    }

    /// Every command as it is now, in source order; a command whose ID is already listed is skipped.
    public func commands() async -> [IslandCommand] {
        // What's been listed.
        var seen = Set<String>()
        // The list.
        var all: [IslandCommand] = []
        // Each source in turn.
        for source in sources {
            // Its commands, each ID once.
            all += await source.load().filter { seen.insert($0.id).inserted }
        }
        // Everything.
        return all
    }

    /// Runs a command by ID (a knock, the wheel).
    /// - Parameter id: The command's ID.
    /// - Returns: Whether it exists right now.
    @discardableResult
    public func run(id: String) async -> Bool {
        // Nothing chosen.
        guard !id.isEmpty else { return false }
        // Look in each source, stopping at the first match.
        for source in sources {
            // The command, if this source has it.
            guard let command = await source.load().first(where: { $0.id == id }) else { continue }
            // Run it.
            command.perform()
            // Found.
            return true
        }
        // Its feature is off, or it's gone.
        return false
    }
}

extension FeatureContext {
    /// Offers commands to the palette, knocks and the wheel; removed when the feature stops.
    /// - Parameter load: Lists the commands; runs only when someone asks.
    /// - Returns: A ledger token, to withdraw them early.
    @discardableResult
    public func addCommands(_ load: @escaping @MainActor () async -> [IslandCommand]) -> ResourceLedger.Token {
        // The feature's source.
        let source = CommandSource(id: featureID.rawValue, load: load)
        // Offer it.
        commands.add(source)
        // Removing it is the release.
        return resources.track(.registration) { [commands] in commands.remove(id: source.id) }
    }
}

/// The app's own commands: the island, its tabs, every Settings page and row, and installed apps.
@MainActor
public enum CoreCommands {
    /// What an installed app's command ID starts with; its path follows.
    nonisolated public static let appPrefix = "open."

    /// Adds the app's own sources.
    /// - Parameters:
    ///   - registry: Where they go.
    ///   - services: The tabs and app actions.
    ///   - catalog: The Settings pages.
    ///   - openTab: Opens the island on a tab.
    public static func register(
        in registry: CommandRegistry, services: IslandServices, catalog: SettingsCatalog,
        openTab: @escaping @MainActor (String) -> Void
    ) {
        // The island itself.
        registry.add(CommandSource(id: "core.app") { appCommands(services.actions) })
        // One per tab, as they come and go.
        registry.add(
            CommandSource(id: "core.tabs") {
                // Each tab that exists now.
                services.tabs.tabs.map { tab in
                    // Opens the island on it.
                    IslandCommand(
                        id: "tab.\(tab.id)", title: tab.title,
                        subtitle: String(localized: "Open in the island", bundle: .texts),
                        systemImage: tab.systemImage,
                        section: .tabs
                    ) { openTab(tab.id) }
                }
            })
        // Settings pages and rows.
        registry.add(CommandSource(id: "core.settings") { settingsCommands(catalog, services.actions) })
        // Every installed app, looked up only when asked.
        registry.add(
            CommandSource(id: "core.apps") {
                // Off the main thread, then as commands.
                await InstalledApps.all().map { app in
                    // Opens it.
                    IslandCommand(
                        id: appPrefix + app.path, title: app.name, systemImage: "app", iconPath: app.path,
                        section: .apps
                    ) { app.open() }
                }
            })
    }

    /// Hide the island, open Settings and restart the app.
    /// - Parameter actions: The app's actions.
    static func appCommands(_ actions: IslandActions) -> [IslandCommand] {
        // Three commands.
        [
            // The whole window.
            IslandCommand(
                id: "app.settings", title: String(localized: "Open Settings", bundle: .texts),
                systemImage: "gearshape",
                keywords: ["preferences"]
            ) { actions.openSettings(nil) },
            // Hide or show.
            IslandCommand(
                id: "app.hide", title: String(localized: "Hide or Show Island", bundle: .texts),
                systemImage: "eye.slash"
            ) { actions.toggleHidden() },
            // Quit and reopen.
            IslandCommand(
                id: "app.restart", title: String(localized: "Restart BetterNotchOut", bundle: .texts),
                systemImage: "arrow.clockwise"
            ) { AppLifecycle.restart() },
        ]
    }

    /// One command per Settings page and one per row, each leading there.
    /// - Parameters:
    ///   - catalog: The pages.
    ///   - actions: The app's actions.
    static func settingsCommands(_ catalog: SettingsCatalog, _ actions: IslandActions) -> [IslandCommand] {
        // Page by page.
        catalog.pages.flatMap { page in
            // The page itself.
            let whole = IslandCommand(
                id: "settings.\(page.id)", title: page.title, subtitle: String(localized: "Settings", bundle: .texts),
                systemImage: page.systemImage, section: .settings
            ) { actions.openSettings(page.id) }
            // Its rows; a feature's switch repeats the page's name, and a link the name of the page it leads to, so
            // they're left out.
            let rows = page.rows.filter { $0.title != page.title && !$0.isLink }.map { row in
                // Opens the page at the row, which may wait under "More options".
                IslandCommand(
                    id: "settings.\(page.id).\(row.id)", title: row.title,
                    subtitle: String(localized: "Settings → \(page.title)", bundle: .texts),
                    systemImage: page.systemImage, keywords: row.keywords, section: .settings
                ) { actions.openSettings("\(page.id)#\(row.id)") }
            }
            // Page first.
            return [whole] + rows
        }
    }
}
