import NotchKit
import SwiftUI

extension KeystrokesFeature {
    /// The Keystroke Display page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let showing = String(localized: "Showing", bundle: .module)
        // Look.
        let look = String(localized: "Look", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "keyboard",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Shortcuts only.
                SettingsRow(
                    id: "shortcutsOnly", title: String(localized: "Shortcuts only", bundle: .module), section: showing,
                    keywords: ["typing", "privacy"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: KeystrokesSettings.shortcutsOnly,
                        title: String(localized: "Shortcuts only", bundle: .module),
                        detail: String(
                            localized: "Shows only combinations with ⌘, ⌃ or ⌥, so typed text never appears on screen.",
                            bundle: .module))
                },
                // How long.
                SettingsRow(
                    id: "hold", title: String(localized: "Keep keys for", bundle: .module), section: showing,
                    keywords: ["duration", "fade"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: KeystrokesSettings.hold,
                        title: String(localized: "Keep keys for", bundle: .module),
                        choices: [1.0, 1.5, 2.5, 4.0].map {
                            SettingChoice($0, String(localized: "\($0, format: .number) s", bundle: .module))
                        },
                        segmented: true)
                },
                // Size.
                SettingsRow(
                    id: "size", title: String(localized: "Size", bundle: .module), section: look,
                    keywords: ["font", "big"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: KeystrokesSettings.size,
                        title: String(localized: "Size", bundle: .module),
                        choices: [
                            SettingChoice("small", String(localized: "Small", bundle: .module)),
                            SettingChoice("medium", String(localized: "Medium", bundle: .module)),
                            SettingChoice("large", String(localized: "Large", bundle: .module)),
                        ], segmented: true)
                },
                // Position.
                SettingsRow(
                    id: "position", title: String(localized: "Position", bundle: .module), section: look,
                    keywords: ["top", "bottom"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: KeystrokesSettings.position,
                        title: String(localized: "Position", bundle: .module),
                        choices: [
                            SettingChoice("bottom", String(localized: "Bottom", bundle: .module)),
                            SettingChoice("top", String(localized: "Top", bundle: .module)),
                        ], segmented: true)
                },
                // The shortcut.
                SettingsRow(
                    id: "toggleKey", title: String(localized: "Show or hide", bundle: .module), section: showing,
                    keywords: ["hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(toggleShortcut, title: String(localized: "Show or hide", bundle: .module))
                },
            ])
    }
}
