import NotchKit
import SwiftUI

extension CameraMirrorFeature {
    /// The Camera Mirror page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section name.
        let look = String(localized: "Mirror", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "person.crop.square",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Mirrored.
                SettingsRow(
                    id: "mirrored", title: String(localized: "Flip like a mirror", bundle: .module), section: look,
                    keywords: ["flip", "mirror"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: CameraMirrorSettings.mirrored,
                        title: String(localized: "Flip like a mirror", bundle: .module),
                        detail: String(localized: "Off shows you as others see you on a call.", bundle: .module))
                },
                // Shape.
                SettingsRow(
                    id: "shape", title: String(localized: "Shape", bundle: .module), section: look,
                    keywords: ["circle", "round"]
                ) {
                    // Two choices.
                    ChoicePickerRow(
                        settings: settings, key: CameraMirrorSettings.shape,
                        title: String(localized: "Shape", bundle: .module),
                        choices: [
                            SettingChoice("rounded", String(localized: "Rounded", bundle: .module)),
                            SettingChoice("circle", String(localized: "Circle", bundle: .module)),
                        ], segmented: true)
                },
                // The shortcut.
                SettingsRow(
                    id: "openKey", title: String(localized: "Open the mirror", bundle: .module), section: look,
                    keywords: ["camera", "hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(openShortcut, title: String(localized: "Open the mirror", bundle: .module))
                },
            ])
    }
}
