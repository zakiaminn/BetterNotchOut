// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the explanation.
import SwiftUI

extension LauncherFeature {
    /// The Launcher page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The sections.
        let wheel = String(localized: "Wheel", bundle: .module)
        // What's pinned.
        let pinned = String(localized: "Pinned", bundle: .module)
        // Row titles.
        let hold = String(localized: "Hold for the wheel", bundle: .module)
        // How it works.
        let how = String(localized: "How the wheel works", bundle: .module)
        // The list.
        let items = String(localized: "Apps and actions", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "square.grid.3x3",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // The shortcut.
                SettingsRow(id: "wheel", title: hold, section: wheel, keywords: ["shortcut", "radial", "pie"]) {
                    // Recordable.
                    FeatureShortcutRow(wheelShortcut, title: hold)
                },
                // How it works.
                SettingsRow(id: "how", title: how, section: wheel, keywords: ["radial", "pie"]) {
                    // In two sentences.
                    Text(
                        "Hold the shortcut, move the pointer towards an icon and let go. The first \(LauncherItems.wheelLimit) are on the wheel; a quick tap opens the tab with all of them.",
                        bundle: .module
                    )
                    // Smaller.
                    .font(.callout)
                    // Quieter.
                    .foregroundStyle(.secondary)
                },
                // The list.
                SettingsRow(id: "items", title: items, section: pinned, keywords: ["pin", "dock", "favorites"]) {
                    // Added, removed and put in order.
                    CommandListRow(
                        settings: context.settings, key: LauncherSettings.items, title: items,
                        initial: LauncherItems.initial, registry: context.island.commands)
                },
            ])
    }
}
