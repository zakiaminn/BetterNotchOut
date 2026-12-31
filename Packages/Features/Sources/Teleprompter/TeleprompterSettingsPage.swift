import NotchKit
import SwiftUI

extension TeleprompterFeature {
    /// The Teleprompter page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let look = String(localized: "Look", bundle: .texts)
        // Scrolling.
        let scrolling = String(localized: "Scrolling", bundle: .texts)
        // Keys.
        let keys = String(localized: "Shortcuts", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "text.alignleft",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Text size.
                SettingsRow(
                    id: "fontSize", title: String(localized: "Text size", bundle: .texts), section: look,
                    keywords: ["font", "size"]
                ) {
                    // A slider.
                    NumberSliderRow(
                        settings: settings, key: TeleprompterSettings.fontSize,
                        title: String(localized: "Text size", bundle: .texts),
                        range: 14...48, step: 1, format: { "\(Int($0)) pt" })
                },
                // Lines.
                SettingsRow(
                    id: "lines", title: String(localized: "Lines shown", bundle: .texts), section: look,
                    keywords: ["height", "lines"], isMore: true
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: TeleprompterSettings.lines,
                        title: String(localized: "Lines shown", bundle: .texts),
                        choices: (2...6).map { SettingChoice($0, "\($0)") }, segmented: true)
                },
                // Width.
                SettingsRow(
                    id: "width", title: String(localized: "Width", bundle: .texts), section: look,
                    keywords: ["size", "width"], isMore: true
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: TeleprompterSettings.width,
                        title: String(localized: "Width", bundle: .texts),
                        choices: [
                            SettingChoice("narrow", String(localized: "Narrow", bundle: .texts)),
                            SettingChoice("medium", String(localized: "Medium", bundle: .texts)),
                            SettingChoice("wide", String(localized: "Wide", bundle: .texts)),
                        ], segmented: true)
                },
                // Alignment.
                SettingsRow(
                    id: "alignment", title: String(localized: "Alignment", bundle: .texts), section: look,
                    keywords: ["center", "left"], isMore: true
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: TeleprompterSettings.alignment,
                        title: String(localized: "Alignment", bundle: .texts),
                        choices: [
                            SettingChoice("center", String(localized: "Centered", bundle: .texts)),
                            SettingChoice("leading", String(localized: "Left", bundle: .texts)),
                        ], segmented: true)
                },
                // Speed.
                SettingsRow(
                    id: "speed", title: String(localized: "Speed", bundle: .texts), section: scrolling,
                    keywords: ["speed", "scroll"]
                ) {
                    // A slider.
                    NumberSliderRow(
                        settings: settings, key: TeleprompterSettings.speed,
                        title: String(localized: "Speed", bundle: .texts),
                        range: TeleprompterSettings.speedRange, step: 5, format: { "\(Int($0)) pt/s" })
                },
                // Voice.
                SettingsRow(
                    id: "followVoice", title: String(localized: "Follow my voice", bundle: .texts), section: scrolling,
                    keywords: ["voice", "speech", "microphone"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: TeleprompterSettings.followVoice,
                        title: String(localized: "Follow my voice", bundle: .texts),
                        detail: String(
                            localized:
                                "Listens with the microphone while the strip shows and keeps your place. Speech is recognized on this Mac and never sent anywhere.",
                            bundle: .texts))
                },
                // Show.
                SettingsRow(
                    id: "toggleKey", title: String(localized: "Show or hide", bundle: .texts), section: keys,
                    keywords: ["hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(toggleShortcut, title: String(localized: "Show or hide", bundle: .texts))
                },
                // Play.
                SettingsRow(
                    id: "playKey", title: String(localized: "Play or pause", bundle: .texts), section: keys,
                    keywords: ["hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(playShortcut, title: String(localized: "Play or pause", bundle: .texts))
                },
                // Faster.
                SettingsRow(
                    id: "fasterKey", title: String(localized: "Faster", bundle: .texts), section: keys,
                    keywords: ["hotkey", "speed"], isMore: true
                ) {
                    // Recorder.
                    FeatureShortcutRow(fasterShortcut, title: String(localized: "Faster", bundle: .texts))
                },
                // Slower.
                SettingsRow(
                    id: "slowerKey", title: String(localized: "Slower", bundle: .texts), section: keys,
                    keywords: ["hotkey", "speed"], isMore: true
                ) {
                    // Recorder.
                    FeatureShortcutRow(slowerShortcut, title: String(localized: "Slower", bundle: .texts))
                },
            ])
    }
}
