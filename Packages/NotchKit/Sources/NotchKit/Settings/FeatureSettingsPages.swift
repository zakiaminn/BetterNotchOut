// SwiftUI provides the view types.
import SwiftUI

/// What a feature's own Settings page reads and changes.
///
/// A feature's page is listed whether or not the feature is on, so the page is built from the
/// feature's type, never from a running instance.
@MainActor
public struct FeatureSettingsContext {
    /// Typed preferences.
    public let settings: SettingsStore
    /// Permission states and requests.
    public let permissions: PermissionsCenter
    /// The island's tabs, buttons and look.
    public let island: IslandServices
    /// Starts and stops the feature.
    let registry: FeatureRegistry
    /// The feature the page belongs to.
    let type: any Feature.Type

    /// The page's stable ID for a feature: `feature.<id>`, for deep links.
    /// - Parameter id: The feature's ID.
    public static func pageID(for id: FeatureID) -> String {
        // Prefix keeps feature pages apart from core pages.
        "feature.\(id.rawValue)"
    }

    /// The feature's on/off switch with its summary and status, for the top of its page. A feature that's started
    /// with a button also has that here: a way to start it now, and whether the button is on the island.
    /// - Parameter section: The group heading, or nil for the page's first group.
    public func enabledRow(section: String? = nil) -> SettingsRow {
        // The registry and type, captured for the row.
        let registry = registry
        // The feature.
        let type = type
        // The island, for its buttons.
        let island = island
        // What the lines below the switch are found by.
        let words =
            type.startButton == nil
            ? [] : [String(localized: "Button at the top of the open island", bundle: .texts), "start"]
        // The same switch as on the Features page.
        return SettingsRow(
            id: "enabled", title: type.displayName, section: section,
            keywords: [type.id.rawValue, type.summary] + words
        ) {
            // Toggle plus status.
            FeatureToggleRow(type: type, registry: registry, saysHowToStart: false)
            // How to start it, for features that wait for that.
            if let start = type.startButton {
                // Below the switch, once it's on.
                StartButtonRows(start: start, type: type, registry: registry, island: island)
            }
        }
    }

    /// Whether the feature is on, for pages that grey out their options while it's off.
    public var isEnabled: Bool {
        // Ask the registry.
        registry.isEnabled(type)
    }

    /// The feature while it runs, nil while it's off or waits for a permission. A row that reads this is drawn
    /// again when the feature starts or stops, also while its page is open.
    public var running: (any Feature)? {
        // The views follow the status; the instance alone would tell them nothing.
        registry.status(of: type.id) == .running ? registry.instance(of: type.id) : nil
    }
}

/// Registers the Settings pages features declare (`Feature.settingsPage(_:)`).
@MainActor
public enum FeatureSettingsPages {
    /// Sidebar position of feature pages: after Features, before Permissions.
    public static let order = 45

    /// Registers every feature's page.
    /// - Parameters:
    ///   - catalog: Where pages go.
    ///   - services: What the pages read and change.
    public static func register(in catalog: SettingsCatalog, services: CoreSettingsServices) {
        // Build them all.
        let pages = pages(
            registry: services.features, settings: services.settings, permissions: services.permissions,
            island: services.island)
        // Add each one.
        for page in pages {
            // Add it.
            catalog.register(page)
        }
    }

    /// The pages of every feature that declares one, in feature order.
    /// - Parameters:
    ///   - registry: The feature registry, which lists the features and starts and stops them.
    ///   - settings: Typed preferences.
    ///   - permissions: Permission states.
    ///   - island: The island's services.
    static func pages(
        registry: FeatureRegistry, settings: SettingsStore, permissions: PermissionsCenter, island: IslandServices
    ) -> [SettingsPage] {
        // Each feature in turn; features without a page are skipped.
        registry.featureTypes.compactMap { type in
            // The context for its page.
            let context = FeatureSettingsContext(
                settings: settings, permissions: permissions, island: island, registry: registry, type: type)
            // Its page, if any.
            guard var page = type.settingsPage(context) else { return nil }
            // Its own settings, unless the page says which ones.
            if page.settingPrefixes.isEmpty {
                // Under its ID, or among the switches.
                let own = ["\(type.id.rawValue).", "feature.\(type.id.rawValue)."]
                // And its shortcuts, which are named the same way.
                page.settingPrefixes = own + own.map { AppTraces.shortcutPrefix + $0 }
            }
            // Its button.
            page.startButtons = type.startButton.map { [$0.id] } ?? []
            // Ready.
            return page
        }
    }
}
