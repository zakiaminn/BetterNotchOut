// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the toggles.
import SwiftUI

extension TextActionsFeature {
    /// The Text Actions page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let access = String(localized: "Permission", bundle: .texts)
        // When it shows.
        let showing = String(localized: "Showing", bundle: .texts)
        // What's on it.
        let actions = String(localized: "Actions", bundle: .texts)
        // Row titles.
        let appears = String(localized: "Appear after selecting text", bundle: .texts)
        // The shortcut.
        let show = String(localized: "Show for the selected text", bundle: .texts)
        // Where not.
        let ignored = String(localized: "Never appear in", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "character.cursor.ibeam",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([.accessibility], section: access) + [
                // By itself.
                SettingsRow(id: "appears", title: appears, section: showing, keywords: ["select", "popup", "bar"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: TextActionsSettings.appears, title: appears,
                        detail: String(
                            localized:
                                "The text stays on this Mac until you pick Search. Password fields are never read.",
                            bundle: .texts))
                },
                // The shortcut.
                SettingsRow(id: "show", title: show, section: showing, keywords: ["shortcut", "selection"]) {
                    // Recordable.
                    FeatureShortcutRow(showShortcut, title: show)
                },
                // Where not.
                SettingsRow(id: "ignored", title: ignored, section: showing, keywords: ["exclude", "apps"]) {
                    // A list of apps.
                    AppListRow(settings: settings, key: TextActionsSettings.ignoredApps, title: ignored)
                },
            ]
                // One switch per action.
                + TextAction.allCases.map { action in
                    // On unless turned off, so it can wait under "More options".
                    SettingsRow(id: action.rawValue, title: action.title, section: actions, isMore: true) {
                        // Its switch.
                        TextActionToggle(settings: settings, action: action)
                    }
                })
    }
}

/// Turns one action on or off.
struct TextActionToggle: View {
    /// The store.
    let settings: SettingsStore
    /// The action.
    let action: TextAction

    /// The switch.
    var body: some View {
        // On unless it's in the list.
        Toggle(
            isOn: Binding(
                get: { !settings[TextActionsSettings.hidden].contains(action.rawValue) },
                set: { isOn in
                    // The others.
                    let others = settings[TextActionsSettings.hidden].filter { $0 != action.rawValue }
                    // With this one when it's off.
                    settings[TextActionsSettings.hidden] = isOn ? others : others + [action.rawValue]
                })
        ) {
            // Its symbol and name.
            Label(action.title, systemImage: action.systemImage)
        }
    }
}
