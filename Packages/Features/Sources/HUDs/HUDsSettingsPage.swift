// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The HUDs page in Settings.
extension HUDsFeature {
    /// The page: which overlays to replace, how the level looks, the sound, and the permission.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let replace = String(localized: "Replace", bundle: .texts)
        // Look.
        let look = String(localized: "Look", bundle: .texts)
        // Sound.
        let sound = String(localized: "Sound", bundle: .texts)
        // Permission.
        let permission = String(localized: "Permission", bundle: .texts)
        // One toggle row.
        func toggle(
            _ id: String, _ key: SettingKey<Bool>, _ title: String, _ section: String, _ keywords: [String],
            isMore: Bool = false
        ) -> SettingsRow {
            // The row.
            SettingsRow(id: id, title: title, section: section, keywords: keywords, isMore: isMore) {
                // The toggle.
                SettingToggleRow(settings: settings, key: key, title: title)
            }
        }
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "speaker.wave.2",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Volume.
                toggle(
                    "volume", HUDSettings.volume, String(localized: "Volume", bundle: .texts), replace,
                    ["volume", "sound", "mute", "overlay", "hud"]),
                // Brightness.
                toggle(
                    "brightness", HUDSettings.brightness, String(localized: "Display brightness", bundle: .texts),
                    replace, ["brightness", "display", "screen", "overlay", "hud"]),
                // Keyboard backlight.
                toggle(
                    "backlight", HUDSettings.backlight, String(localized: "Keyboard backlight", bundle: .texts),
                    replace, ["keyboard", "backlight", "illumination", "overlay", "hud"]),
                // Caps Lock.
                toggle(
                    "capsLock", HUDSettings.capsLock, String(localized: "Caps Lock", bundle: .texts), replace,
                    ["caps lock", "capital", "indicator"]),
                // Style.
                SettingsRow(
                    id: "style", title: String(localized: "Level", bundle: .texts), section: look,
                    keywords: ["steps", "bar", "segments", "style"], isMore: true
                ) {
                    // Steps or a bar.
                    ChoicePickerRow(
                        settings: settings, key: HUDSettings.style, title: String(localized: "Level", bundle: .texts),
                        detail: String(
                            localized:
                                "Keys that can't be handled here, like volume on a display's speakers, still show the macOS overlay.",
                            bundle: .texts),
                        choices: [
                            // 16 segments.
                            SettingChoice(HUDStyle.steps.rawValue, String(localized: "16 steps", bundle: .texts)),
                            // One bar.
                            SettingChoice(HUDStyle.bar.rawValue, String(localized: "Single bar", bundle: .texts)),
                        ], segmented: true)
                },
                // Feedback sound.
                toggle(
                    "sounds", HUDSettings.sounds,
                    String(localized: "Play feedback when the volume changes", bundle: .texts),
                    sound, ["sound", "feedback", "click"], isMore: true),
                // Quiet in Focus.
                SettingsRow(
                    id: "quietInFocus", title: String(localized: "Quiet while a Focus is on", bundle: .texts),
                    section: sound, keywords: ["focus", "quiet", "do not disturb"], isMore: true
                ) {
                    // The toggle, explaining what it needs.
                    SettingToggleRow(
                        settings: settings, key: HUDSettings.quietInFocus,
                        title: String(localized: "Quiet while a Focus is on", bundle: .texts),
                        detail: String(
                            localized: "Needs the Focus Modes feature to know when a Focus is on.", bundle: .texts))
                },
            ] + context.permissionRows(Array(requiredPermissions).sorted(), section: permission))
    }
}
