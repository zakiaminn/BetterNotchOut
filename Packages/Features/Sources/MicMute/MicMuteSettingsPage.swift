// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Mic Mute page in Settings.
extension MicMuteFeature {
    /// The page: the shortcut and the status icon.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let controls = String(localized: "Controls", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "mic.slash",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The shortcut.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Mute or unmute", bundle: .module), section: controls,
                    keywords: ["shortcut", "hotkey", "microphone", "mute"]
                ) {
                    // A recorder.
                    FeatureShortcutRow(toggleShortcut, title: String(localized: "Mute or unmute", bundle: .module))
                },
                // The status icon.
                SettingsRow(
                    id: "showStatus",
                    title: String(localized: "Show a red microphone beside the notch while muted", bundle: .module),
                    section: controls, keywords: ["status", "icon", "red", "notch"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: MicMuteSettings.showStatus,
                        title: String(localized: "Show a red microphone beside the notch while muted", bundle: .module),
                        detail: String(
                            localized:
                                "Mutes every microphone, including ones plugged in while muted. The header button lights up while they're muted.",
                            bundle: .module))
                },
            ])
    }
}
