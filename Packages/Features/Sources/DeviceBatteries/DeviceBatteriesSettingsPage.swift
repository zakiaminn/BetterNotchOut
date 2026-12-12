// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Device Batteries page in Settings.
extension DeviceBatteriesFeature {
    /// The page: low and full alerts, and the low level.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The heading.
        let alerts = String(localized: "Alerts", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "battery.75percent",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Low alerts.
                SettingsRow(
                    id: "alertLow", title: String(localized: "Warn when a battery is low", bundle: .module),
                    section: alerts, keywords: ["low", "battery", "warning"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: DeviceBatteriesSettings.alertLow,
                        title: String(localized: "Warn when a battery is low", bundle: .module))
                },
                // The level.
                SettingsRow(
                    id: "lowThreshold", title: String(localized: "Low at", bundle: .module), section: alerts,
                    keywords: ["percent", "threshold", "low"]
                ) {
                    // A few levels.
                    ChoicePickerRow(
                        settings: settings, key: DeviceBatteriesSettings.lowThreshold,
                        title: String(localized: "Low at", bundle: .module),
                        choices: [10, 15, 20, 25, 30].map { SettingChoice($0, "\($0)%") })
                },
                // Full alerts.
                SettingsRow(
                    id: "alertFull", title: String(localized: "Say when charging is done", bundle: .module),
                    section: alerts, keywords: ["full", "charged", "charging"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: DeviceBatteriesSettings.alertFull,
                        title: String(localized: "Say when charging is done", bundle: .module),
                        detail: String(
                            localized:
                                "Covers Bluetooth accessories that report their battery, like Magic Keyboard, Mouse and Trackpad. Levels are read every ten minutes.",
                            bundle: .module))
                },
            ])
    }
}
