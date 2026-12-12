// NotchKit provides the settings rows.
import NotchKit

/// The Awake with Lid Closed page.
@MainActor
enum LidAwakeSettingsPage {
    /// Builds the page.
    /// - Parameter context: What the page reads and changes.
    static func make(_ context: FeatureSettingsContext) -> SettingsPage {
        // Shorthand.
        let settings = context.settings
        // While it's on.
        let section = String(localized: "While it's on", bundle: .module)
        /// A row with a switch.
        /// - Parameters:
        ///   - key: The setting.
        ///   - title: Its name.
        ///   - detail: What it does.
        ///   - keywords: Words it's found by.
        func toggle(_ key: SettingKey<Bool>, _ title: String, detail: String?, keywords: [String]) -> SettingsRow {
            // The key names the row.
            SettingsRow(id: key.name, title: title, section: section, keywords: keywords) {
                // The switch.
                SettingToggleRow(settings: settings, key: key, title: title, detail: detail)
            }
        }
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: LidAwakeFeature.id), title: LidAwakeFeature.displayName,
            systemImage: "laptopcomputer", order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The battery.
                toggle(
                    LidAwakeSettings.stopsWhenLow,
                    String(localized: "Let your Mac sleep when the battery runs low", bundle: .module), detail: nil,
                    keywords: ["battery", "low"]),
                // How low.
                SettingsRow(
                    id: "lowLevel", title: String(localized: "Low is", bundle: .module), section: section,
                    keywords: ["battery", "percent"]
                ) {
                    // From nearly empty to half.
                    NumberSliderRow(
                        settings: settings, key: LidAwakeSettings.lowLevel,
                        title: String(localized: "Low is", bundle: .module), range: 5...50, step: 5,
                        format: { "\(Int($0))%" })
                },
                // Mice and keyboards.
                toggle(
                    LidAwakeSettings.disconnectsInputs,
                    String(
                        localized: "Disconnect Bluetooth mice and keyboards while the lid is closed", bundle: .module),
                    detail: String(
                        localized:
                            "So nothing in your bag moves the pointer or types. They're connected again when you open the lid.",
                        bundle: .module), keywords: ["bluetooth", "mouse", "keyboard", "trackpad"]),
                // The icon.
                toggle(
                    LidAwakeSettings.showsStatus, String(localized: "Show an icon beside the notch", bundle: .module),
                    detail: nil, keywords: ["status", "icon"]),
                // The shortcut.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Stay awake with the lid closed", bundle: .module),
                    section: String(localized: "Shortcut", bundle: .module), keywords: ["hotkey", "keyboard"]
                ) {
                    // The recorder.
                    FeatureShortcutRow(
                        LidAwakeFeature.shortcut,
                        title: String(localized: "Stay awake with the lid closed", bundle: .module))
                },
                // The helper.
                context.helperRow(section: String(localized: "Helper", bundle: .module)),
            ])
    }
}
