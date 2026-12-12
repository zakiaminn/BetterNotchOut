import NotchKit
import SwiftUI

extension ColorPickerFeature {
    /// The Color Picker page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section name.
        let picking = String(localized: "Picking", bundle: .module)
        // History.
        let history = String(localized: "Recent Colors", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "eyedropper.halffull",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // The format.
                SettingsRow(
                    id: "format", title: String(localized: "Copy as", bundle: .module), section: picking,
                    keywords: ["hex", "rgb", "hsl", "css", "swiftui"]
                ) {
                    // A picker.
                    ChoicePickerRow(
                        settings: settings, key: ColorPickerSettings.format,
                        title: String(localized: "Copy as", bundle: .module),
                        detail: String(
                            localized: "Right-click a color in the tab for every other format.", bundle: .module),
                        choices: ColorFormat.allCases.map { SettingChoice($0.rawValue, $0.label) })
                },
                // Copy on pick.
                SettingsRow(
                    id: "copyOnPick", title: String(localized: "Copy when picked", bundle: .module), section: picking,
                    keywords: ["clipboard"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ColorPickerSettings.copyOnPick,
                        title: String(localized: "Copy when picked", bundle: .module))
                },
                // The shortcut.
                SettingsRow(
                    id: "pickKey", title: String(localized: "Pick a color", bundle: .module), section: picking,
                    keywords: ["eyedropper", "hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(pickShortcut, title: String(localized: "Pick a color", bundle: .module))
                },
                // Clear.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear recent colors", bundle: .module), section: history,
                    keywords: ["history", "clear"]
                ) {
                    // Confirmed first.
                    ConfirmedClearRow(
                        detail: String(
                            localized: "The last 12 colors you picked, kept in this Mac's preferences.", bundle: .module
                        ),
                        isAvailable: { ColorPickerFeature.running != nil },
                        clear: { ColorPickerFeature.running?.clearRecent() })
                },
            ])
    }
}
