// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the button.
import SwiftUI

extension EmojiFeature {
    /// The Emoji page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let access = String(localized: "Permission", bundle: .module)
        // The picker.
        let picker = String(localized: "Picker", bundle: .module)
        // Row titles.
        let open = String(localized: "Open the emoji picker", bundle: .module)
        // Skin.
        let tone = String(localized: "Skin tone", bundle: .module)
        // Forgetting.
        let clear = String(localized: "Clear recent emoji", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "face.smiling",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([.accessibility], section: access) + [
                // The shortcut.
                SettingsRow(id: "open", title: open, section: picker, keywords: ["shortcut", "emoji"]) {
                    // Recordable.
                    FeatureShortcutRow(openShortcut, title: open)
                },
                // Skin.
                SettingsRow(id: "tone", title: tone, section: picker, keywords: ["skin", "color"]) {
                    // Shown on a hand.
                    ChoicePickerRow(
                        settings: settings, key: EmojiSettings.tone, title: tone,
                        choices: EmojiTone.allCases.map { SettingChoice($0, $0.applied(to: "👋")) }, segmented: true)
                },
                // Forgetting.
                SettingsRow(id: "clear", title: clear, section: picker, keywords: ["history", "recent", "reset"]) {
                    // A button.
                    LabeledContent(clear) {
                        // Right away.
                        Button(String(localized: "Clear", bundle: .module)) { settings[EmojiSettings.recent] = [] }
                    }
                },
            ])
    }
}
