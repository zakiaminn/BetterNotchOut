import NotchKit
import SwiftUI

extension KeystrokesFeature {
    /// The Keystroke Display page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let showing = String(localized: "Showing", bundle: .texts)
        // Look.
        let look = String(localized: "Look", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "keyboard",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Shortcuts only.
                SettingsRow(
                    id: "shortcutsOnly", title: String(localized: "Shortcuts only", bundle: .texts), section: showing,
                    keywords: ["typing", "privacy"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: KeystrokesSettings.shortcutsOnly,
                        title: String(localized: "Shortcuts only", bundle: .texts),
                        detail: String(
                            localized: "Shows only combinations with ⌘, ⌃ or ⌥, so typed text never appears on screen.",
                            bundle: .texts))
                },
                // How long.
                SettingsRow(
                    id: "hold", title: String(localized: "Keep keys for", bundle: .texts), section: showing,
                    keywords: ["duration", "fade"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: KeystrokesSettings.hold,
                        title: String(localized: "Keep keys for", bundle: .texts),
                        choices: [1.0, 1.5, 2.5, 4.0].map {
                            SettingChoice($0, String(localized: "\($0, format: .number) s", bundle: .texts))
                        },
                        segmented: true)
                },
                // Size.
                SettingsRow(
                    id: "size", title: String(localized: "Size", bundle: .texts), section: look,
                    keywords: ["font", "big"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: KeystrokesSettings.size,
                        title: String(localized: "Size", bundle: .texts),
                        choices: [
                            SettingChoice("small", String(localized: "Small", bundle: .texts)),
                            SettingChoice("medium", String(localized: "Medium", bundle: .texts)),
                            SettingChoice("large", String(localized: "Large", bundle: .texts)),
                        ], segmented: true)
                },
                // Position.
                SettingsRow(
                    id: "position", title: String(localized: "Position", bundle: .texts), section: look,
                    keywords: ["top", "bottom"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: KeystrokesSettings.position,
                        title: String(localized: "Position", bundle: .texts),
                        choices: [
                            SettingChoice("bottom", String(localized: "Bottom", bundle: .texts)),
                            SettingChoice("top", String(localized: "Top", bundle: .texts)),
                        ], segmented: true)
                },
                // The shortcut.
                SettingsRow(
                    id: "toggleKey", title: String(localized: "Show or hide", bundle: .texts), section: showing,
                    keywords: ["hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(toggleShortcut, title: String(localized: "Show or hide", bundle: .texts))
                },
            ])
    }
}
