// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Focus Sounds page in Settings.
extension FocusSoundsFeature {
    /// The page: the sound, its volume and whether it follows Pomodoro.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The heading.
        let sound = String(localized: "Sound", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "headphones",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Which sound.
                SettingsRow(
                    id: "sound", title: String(localized: "Sound", bundle: .module), section: sound,
                    keywords: ["rain", "brown noise", "wind", "waves", "ambient"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: FocusSoundsSettings.sound,
                        title: String(localized: "Sound", bundle: .module),
                        choices: FocusSound.allCases.map { SettingChoice($0, SoundTile.name($0)) })
                },
                // The volume.
                SettingsRow(
                    id: "volume", title: String(localized: "Volume", bundle: .module), section: sound,
                    keywords: ["volume", "loud"]
                ) {
                    // A slider in percent.
                    NumberSliderRow(
                        settings: settings, key: FocusSoundsSettings.volume,
                        title: String(localized: "Volume", bundle: .module), range: 0...1, step: 0.05,
                        format: { "\(Int(($0 * 100).rounded())) %" })
                },
                // Pomodoro.
                SettingsRow(
                    id: "playDuringFocus", title: String(localized: "Play during Pomodoro focus", bundle: .module),
                    section: sound, keywords: ["pomodoro", "focus", "automatic"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: FocusSoundsSettings.playDuringFocus,
                        title: String(localized: "Play during Pomodoro focus", bundle: .module),
                        detail: String(
                            localized: "Starts the sound when a focus session starts and stops it when it ends.",
                            bundle: .module))
                },
            ])
    }
}
