// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The AirPods page in Settings.
extension AirPodsFeature {
    /// The page: the case popup and connection alerts.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The heading.
        let alerts = String(localized: "Popups", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "airpods",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The case popup.
                SettingsRow(
                    id: "casePopup", title: String(localized: "Show batteries when the case opens", bundle: .module),
                    section: alerts, keywords: ["case", "battery", "open", "bluetooth"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: AirPodsSettings.casePopup,
                        title: String(localized: "Show batteries when the case opens", bundle: .module),
                        detail: String(
                            localized:
                                "Listens for what nearby AirPods announce over Bluetooth, only while AirPods or Beats are paired with this Mac. macOS asks for Bluetooth access the first time.",
                            bundle: .module))
                },
                // Connection alerts.
                SettingsRow(
                    id: "connectAlerts",
                    title: String(localized: "Say when AirPods connect or disconnect", bundle: .module),
                    section: alerts, keywords: ["connect", "disconnect", "headphones"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: AirPodsSettings.connectAlerts,
                        title: String(localized: "Say when AirPods connect or disconnect", bundle: .module))
                },
            ])
    }
}
