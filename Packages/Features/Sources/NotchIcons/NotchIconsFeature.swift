// AppKit provides the screens and the running apps.
import AppKit
// NotchKit provides the feature protocol, tabs and commands.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge finds and clicks menu bar icons.
import SystemBridge

/// The Icons Behind the Notch feature's settings.
enum NotchIconsSettings {
    /// List every icon, not just the covered ones.
    static let showsAll = SettingKey<Bool>("notchIcons.showsAll", default: false)
}

/// One icon in the list.
struct ListedIcon: Identifiable, Equatable {
    /// The icon.
    let icon: MenuBarIcon
    /// The app that shows it.
    let app: String
    /// Unique while the app runs.
    var id: String { icon.id }

    /// What to call it: its own name when it says more than the app's.
    var title: String {
        // Nothing to add.
        icon.title.isEmpty || icon.title == app ? app : "\(app) – \(icon.title)"
    }
}

/// What the Menu Icons tab shows.
@MainActor
@Observable
final class NotchIconsModel {
    /// The icons; nil until they were looked for.
    var icons: [ListedIcon]?
    /// Whether macOS lets the app see them.
    var isAllowed = false
}

/// One running app.
struct IconOwner: Equatable, Sendable {
    /// Its process ID.
    let processID: pid_t
    /// Its name.
    let name: String
}

/// Lists the menu bar icons the notch covers, and clicks them (SYS-14).
@MainActor
final class NotchIconsFeature: Feature {
    /// Stable key; also names its settings (`notchIcons.*`).
    static let id: FeatureID = "notchIcons"
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Icons Behind the Notch", bundle: .module)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Find and click menu bar icons that don't fit beside the notch.", bundle: .module)
    }
    /// Icons are only visible to Accessibility.
    static var requiredPermissions: [Permission] {
        // Reading and clicking them.
        [.accessibility]
    }
    /// The tab's ID.
    static let tabID = "notchIcons"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Finds and clicks icons.
    private let bridge: any MenuBarIconControlling
    /// The running apps.
    private let owners: @MainActor () -> [IconOwner]
    /// Where menu bar icons are visible, from left to right.
    private let visible: @MainActor () -> [ClosedRange<CGFloat>]
    /// What the tab shows.
    let model = NotchIconsModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real menu bar.
        self.init(
            context: context, bridge: MenuBarIconsBridge.shared,
            owners: {
                // Everyone that can show something.
                NSWorkspace.shared.runningApplications.filter { $0.activationPolicy != .prohibited }.map {
                    // Its process and name.
                    IconOwner(processID: $0.processIdentifier, name: $0.localizedName ?? "")
                }
            },
            visible: {
                // Each screen's part right of the notch, or all of it.
                NSScreen.screens.map { screen in
                    // The notch ends where the right area begins.
                    (screen.auxiliaryTopRightArea?.minX ?? screen.frame.minX)...screen.frame.maxX
                }
            })
    }

    /// Creates the feature with its parts (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - bridge: Finds and clicks icons.
    ///   - owners: The running apps.
    ///   - visible: Where icons are visible.
    init(
        context: FeatureContext, bridge: any MenuBarIconControlling, owners: @escaping @MainActor () -> [IconOwner],
        visible: @escaping @MainActor () -> [ClosedRange<CGFloat>]
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.bridge = bridge
        // Kept.
        self.owners = owners
        // Kept.
        self.visible = visible
    }

    /// Adds the tab. Icons are looked for when it opens.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Menu Icons", bundle: .module),
                systemImage: "menubar.rectangle", order: 84
            ) { [weak self, model] in
                // The list.
                NotchIconsTab(
                    model: model, onOpen: { await self?.refresh() }, onPress: { self?.press($0) })
            })
        // The icons of the last look, and looking again.
        context.addCommands { [weak self] in self?.commands() ?? [] }
        // Without Accessibility no icon is found, which isn't the same as none being hidden.
        context.whileGranted(
            [.accessibility],
            begin: { [model] in
                // The tab looks again.
                model.isAllowed = true
                // Nothing to hold.
                return []
            },
            end: { [model] in
                // The tab says what's missing.
                model.isAllowed = false
                // Forgotten.
                model.icons = nil
            })
        // Wanted differently.
        context.onSettingChange(NotchIconsSettings.showsAll) { [weak self] _ in self?.model.icons = nil }
        // Note the start.
        context.logger.info("notch icons started")
    }

    /// Removes the tab.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forgotten.
        model.icons = nil
        // Note the stop.
        context.logger.info("notch icons stopped")
    }

    /// Looks for icons.
    func refresh() async {
        // Who runs.
        let owners = owners()
        // Their names.
        let names = Dictionary(owners.map { ($0.processID, $0.name) }, uniquingKeysWith: { first, _ in first })
        // Their icons, off the main thread.
        let icons = await bridge.icons(of: owners.map(\.processID))
        // Where icons can be seen.
        let visible = visible()
        // Every icon, or the ones that can't be seen.
        let showsAll = context.settings[NotchIconsSettings.showsAll]
        // Shown.
        model.icons = icons.filter { showsAll || Self.isCovered($0.frame, visible: visible) }.map {
            // With its app's name.
            ListedIcon(icon: $0, app: names[$0.processID] ?? "")
        }
    }

    /// Clicks an icon; its menu opens where the icon is.
    /// - Parameter listed: The icon.
    func press(_ listed: ListedIcon) {
        // Out of the menu's way.
        context.closeIsland()
        // In the background.
        context.resources.task { [weak self, bridge] in
            // The island needs a moment to close.
            try? await Task.sleep(for: .milliseconds(250))
            // Clicked.
            if await bridge.press(listed.icon) { return }
            // The app changed its icons meanwhile, or doesn't take clicks.
            self?.context.showPopup(
                IslandPopup(
                    systemImage: "exclamationmark.triangle",
                    title: String(localized: "\(listed.app) didn't answer the click", bundle: .module), duration: 3))
        }
    }

    /// Whether an icon is behind the notch or off the screen: not fully inside a visible part.
    /// - Parameters:
    ///   - frame: Where it is.
    ///   - visible: Where icons are visible.
    static func isCovered(_ frame: CGRect, visible: [ClosedRange<CGFloat>]) -> Bool {
        // A point of slack, for frames that aren't whole.
        !visible.contains { frame.minX >= $0.lowerBound - 1 && frame.maxX <= $0.upperBound + 1 }
    }

    /// What the palette offers.
    private func commands() -> [IslandCommand] {
        // Looking.
        let open = IslandCommand(
            id: "notchIcons.open", title: String(localized: "Show Icons Behind the Notch", bundle: .module),
            systemImage: "menubar.rectangle", keywords: ["menu bar", "hidden", "icons"]
        ) { [weak self] in self?.context.openTab(Self.tabID) }
        // Each icon of the last look.
        return [open]
            + (model.icons ?? []).map { listed in
                // Clicks it.
                IslandCommand(
                    id: "notchIcons.press.\(listed.app).\(listed.icon.title)", title: listed.title,
                    subtitle: String(localized: "Menu bar icon", bundle: .module), systemImage: "menubar.rectangle"
                ) { [weak self] in self?.press(listed) }
            }
    }

    /// The page: the switch, which icons are listed, and the permission.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "menubar.rectangle",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // All of them.
                SettingsRow(
                    id: "showsAll", title: String(localized: "List every icon", bundle: .module),
                    section: String(localized: "Options", bundle: .module), keywords: ["all", "menu bar"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: NotchIconsSettings.showsAll,
                        title: String(localized: "List every icon", bundle: .module),
                        detail: String(localized: "Otherwise only the ones you can't see.", bundle: .module))
                },
            ]
                + context.permissionRows(
                    [.accessibility], section: String(localized: "Permissions", bundle: .module)))
    }
}
