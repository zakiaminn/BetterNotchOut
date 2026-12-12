// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the explanation.
import SwiftUI

extension SpacesFeature {
    /// The Desktops page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let access = String(localized: "Permission", bundle: .module)
        // Shortcuts.
        let keyboard = String(localized: "Keyboard", bundle: .module)
        // The island.
        let island = String(localized: "Island", bundle: .module)
        // Row titles.
        let previous = String(localized: "Previous desktop", bundle: .module)
        // The other way.
        let next = String(localized: "Next desktop", bundle: .module)
        // How it works.
        let how = String(localized: "How switching works", bundle: .module)
        // The note.
        let announces = String(localized: "Show the desktop's name after switching", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "squares.leading.rectangle",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([.accessibility], section: access) + [
                // Left.
                SettingsRow(id: "previous", title: previous, section: keyboard, keywords: ["shortcut", "space"]) {
                    // Recordable.
                    FeatureShortcutRow(previousShortcut, title: previous)
                },
                // Right.
                SettingsRow(id: "next", title: next, section: keyboard, keywords: ["shortcut", "space"]) {
                    // Recordable.
                    FeatureShortcutRow(nextShortcut, title: next)
                },
                // How it works.
                SettingsRow(id: "how", title: how, section: keyboard, keywords: ["mission control", "control"]) {
                    // Which system switches matter.
                    Text(
                        "BetterNotchOut presses your own Mission Control shortcuts. Turn on “Switch to Desktop 1”, “2” and so on in System Settings → Keyboard → Keyboard Shortcuts → Mission Control to jump straight to a desktop instead of passing the ones between.",
                        bundle: .module
                    )
                    // Smaller.
                    .font(.callout)
                    // Quieter.
                    .foregroundStyle(.secondary)
                },
                // The note.
                SettingsRow(id: "announces", title: announces, section: island, keywords: ["popup", "name"]) {
                    // On or off.
                    SettingToggleRow(settings: settings, key: SpacesSettings.announces, title: announces)
                },
            ])
    }
}
