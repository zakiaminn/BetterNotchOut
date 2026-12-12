import NotchKit
import SwiftUI

extension TeleprompterFeature {
    /// The Teleprompter page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let look = String(localized: "Look", bundle: .module)
        // Scrolling.
        let scrolling = String(localized: "Scrolling", bundle: .module)
        // Keys.
        let keys = String(localized: "Shortcuts", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "text.alignleft",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Text size.
                SettingsRow(
                    id: "fontSize", title: String(localized: "Text size", bundle: .module), section: look,
                    keywords: ["font", "size"]
                ) {
                    // A slider.
                    NumberSliderRow(
                        settings: settings, key: TeleprompterSettings.fontSize,
                        title: String(localized: "Text size", bundle: .module),
                        range: 14...48, step: 1, format: { "\(Int($0)) pt" })
                },
                // Lines.
                SettingsRow(
                    id: "lines", title: String(localized: "Lines shown", bundle: .module), section: look,
                    keywords: ["height", "lines"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: TeleprompterSettings.lines,
                        title: String(localized: "Lines shown", bundle: .module),
                        choices: (2...6).map { SettingChoice($0, "\($0)") }, segmented: true)
                },
                // Width.
                SettingsRow(
                    id: "width", title: String(localized: "Width", bundle: .module), section: look,
                    keywords: ["size", "width"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: TeleprompterSettings.width,
                        title: String(localized: "Width", bundle: .module),
                        choices: [
                            SettingChoice("narrow", String(localized: "Narrow", bundle: .module)),
                            SettingChoice("medium", String(localized: "Medium", bundle: .module)),
                            SettingChoice("wide", String(localized: "Wide", bundle: .module)),
                        ], segmented: true)
                },
                // Alignment.
                SettingsRow(
                    id: "alignment", title: String(localized: "Alignment", bundle: .module), section: look,
                    keywords: ["center", "left"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: TeleprompterSettings.alignment,
                        title: String(localized: "Alignment", bundle: .module),
                        choices: [
                            SettingChoice("center", String(localized: "Centered", bundle: .module)),
                            SettingChoice("leading", String(localized: "Left", bundle: .module)),
                        ], segmented: true)
                },
                // Speed.
                SettingsRow(
                    id: "speed", title: String(localized: "Speed", bundle: .module), section: scrolling,
                    keywords: ["speed", "scroll"]
                ) {
                    // A slider.
                    NumberSliderRow(
                        settings: settings, key: TeleprompterSettings.speed,
                        title: String(localized: "Speed", bundle: .module),
                        range: TeleprompterSettings.speedRange, step: 5, format: { "\(Int($0)) pt/s" })
                },
                // Voice.
                SettingsRow(
                    id: "followVoice", title: String(localized: "Follow my voice", bundle: .module), section: scrolling,
                    keywords: ["voice", "speech", "microphone"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: TeleprompterSettings.followVoice,
                        title: String(localized: "Follow my voice", bundle: .module),
                        detail: String(
                            localized:
                                "Listens with the microphone while the strip shows and keeps your place. Speech is recognized on this Mac and never sent anywhere.",
                            bundle: .module))
                },
                // Show.
                SettingsRow(
                    id: "toggleKey", title: String(localized: "Show or hide", bundle: .module), section: keys,
                    keywords: ["hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(toggleShortcut, title: String(localized: "Show or hide", bundle: .module))
                },
                // Play.
                SettingsRow(
                    id: "playKey", title: String(localized: "Play or pause", bundle: .module), section: keys,
                    keywords: ["hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(playShortcut, title: String(localized: "Play or pause", bundle: .module))
                },
                // Faster.
                SettingsRow(
                    id: "fasterKey", title: String(localized: "Faster", bundle: .module), section: keys,
                    keywords: ["hotkey", "speed"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(fasterShortcut, title: String(localized: "Faster", bundle: .module))
                },
                // Slower.
                SettingsRow(
                    id: "slowerKey", title: String(localized: "Slower", bundle: .module), section: keys,
                    keywords: ["hotkey", "speed"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(slowerShortcut, title: String(localized: "Slower", bundle: .module))
                },
            ])
    }
}
