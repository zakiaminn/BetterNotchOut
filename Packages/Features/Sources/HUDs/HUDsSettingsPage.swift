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
        let replace = String(localized: "Replace", bundle: .module)
        // Look.
        let look = String(localized: "Look", bundle: .module)
        // Sound.
        let sound = String(localized: "Sound", bundle: .module)
        // Permission.
        let permission = String(localized: "Permission", bundle: .module)
        // One toggle row.
        func toggle(_ id: String, _ key: SettingKey<Bool>, _ title: String, _ section: String, _ keywords: [String])
            -> SettingsRow
        {
            // The row.
            SettingsRow(id: id, title: title, section: section, keywords: keywords) {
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
                    "volume", HUDSettings.volume, String(localized: "Volume", bundle: .module), replace,
                    ["volume", "sound", "mute", "overlay", "hud"]),
                // Brightness.
                toggle(
                    "brightness", HUDSettings.brightness, String(localized: "Display brightness", bundle: .module),
                    replace, ["brightness", "display", "screen", "overlay", "hud"]),
                // Keyboard backlight.
                toggle(
                    "backlight", HUDSettings.backlight, String(localized: "Keyboard backlight", bundle: .module),
                    replace, ["keyboard", "backlight", "illumination", "overlay", "hud"]),
                // Caps Lock.
                toggle(
                    "capsLock", HUDSettings.capsLock, String(localized: "Caps Lock", bundle: .module), replace,
                    ["caps lock", "capital", "indicator"]),
                // Style.
                SettingsRow(
                    id: "style", title: String(localized: "Level", bundle: .module), section: look,
                    keywords: ["steps", "bar", "segments", "style"]
                ) {
                    // Steps or a bar.
                    ChoicePickerRow(
                        settings: settings, key: HUDSettings.style, title: String(localized: "Level", bundle: .module),
                        detail: String(
                            localized:
                                "Keys that can't be handled here, like volume on a display's speakers, still show the macOS overlay.",
                            bundle: .module),
                        choices: [
                            // 16 segments.
                            SettingChoice(HUDStyle.steps.rawValue, String(localized: "16 steps", bundle: .module)),
                            // One bar.
                            SettingChoice(HUDStyle.bar.rawValue, String(localized: "Single bar", bundle: .module)),
                        ], segmented: true)
                },
                // Feedback sound.
                toggle(
                    "sounds", HUDSettings.sounds,
                    String(localized: "Play feedback when the volume changes", bundle: .module),
                    sound, ["sound", "feedback", "click"]),
                // Quiet in Focus.
                SettingsRow(
                    id: "quietInFocus", title: String(localized: "Quiet while a Focus is on", bundle: .module),
                    section: sound, keywords: ["focus", "quiet", "do not disturb"]
                ) {
                    // The toggle, explaining what it needs.
                    SettingToggleRow(
                        settings: settings, key: HUDSettings.quietInFocus,
                        title: String(localized: "Quiet while a Focus is on", bundle: .module),
                        detail: String(
                            localized: "Needs the Focus Modes feature to know when a Focus is on.", bundle: .module))
                },
            ] + context.permissionRows(Array(requiredPermissions).sorted(), section: permission))
    }
}
