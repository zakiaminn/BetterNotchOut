// NotchKit provides the settings rows.
import NotchKit

/// The Battery page.
@MainActor
enum BatterySettingsPage {
    /// Builds the page.
    /// - Parameter context: What the page reads and changes.
    static func make(_ context: FeatureSettingsContext) -> SettingsPage {
        // Shorthand.
        let settings = context.settings
        // The sections.
        let alerts = String(localized: "Alerts", bundle: .texts)
        // How they show.
        let style = String(localized: "How alerts show", bundle: .texts)
        // The menu bar.
        let menuBar = String(localized: "Menu bar", bundle: .texts)
        /// A row with a switch.
        /// - Parameters:
        ///   - key: The setting.
        ///   - title: Its name.
        ///   - detail: What it does.
        ///   - section: Where it goes.
        ///   - keywords: Words it's found by.
        ///   - isMore: Whether it waits under "More options".
        func toggle(
            _ key: SettingKey<Bool>, _ title: String, detail: String? = nil, section: String, keywords: [String],
            isMore: Bool = false
        ) -> SettingsRow {
            // The key names the row.
            SettingsRow(id: key.name, title: title, section: section, keywords: keywords, isMore: isMore) {
                // The switch.
                SettingToggleRow(settings: settings, key: key, title: title, detail: detail)
            }
        }
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: BatteryFeature.id), title: BatteryFeature.displayName,
            systemImage: "battery.100percent", order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Low.
                toggle(
                    BatterySettings.alertsLow, String(localized: "Warn when it's low", bundle: .texts),
                    section: alerts,
                    keywords: ["low", "empty"]),
                // How low.
                SettingsRow(
                    id: "lowLevel", title: String(localized: "Low is", bundle: .texts), section: alerts,
                    keywords: ["threshold", "percent"]
                ) {
                    // From nearly empty to half.
                    NumberSliderRow(
                        settings: settings, key: BatterySettings.lowLevel,
                        title: String(localized: "Low is", bundle: .texts),
                        range: 5...50, step: 5, format: { "\(Int($0))%" })
                },
                // The charger.
                toggle(
                    BatterySettings.alertsPlugged,
                    String(localized: "Say when it's plugged in or unplugged", bundle: .texts), section: alerts,
                    keywords: ["charger", "power", "cable"], isMore: true),
                // Charged.
                toggle(
                    BatterySettings.alertsCharged, String(localized: "Say when it's charged", bundle: .texts),
                    section: alerts, keywords: ["full", "charged"]),
                // How far.
                SettingsRow(
                    id: "chargedLevel", title: String(localized: "Charged is", bundle: .texts), section: alerts,
                    keywords: ["full", "level", "percent"]
                ) {
                    // From half to full.
                    NumberSliderRow(
                        settings: settings, key: BatterySettings.chargedLevel,
                        title: String(localized: "Charged is", bundle: .texts), range: 50...100, step: 5,
                        format: { "\(Int($0))%" })
                },
                // Busy apps.
                toggle(
                    BatterySettings.alertsDrain, String(localized: "Warn about apps that drain it", bundle: .texts),
                    detail: String(
                        localized: "When an app keeps the processor busy for 5 minutes while you're on battery.",
                        bundle: .texts), section: alerts, keywords: ["drain", "energy", "processor", "cpu"],
                    isMore: true),
                // Light.
                toggle(
                    BatterySettings.glows, String(localized: "Light up the screen's edges", bundle: .texts),
                    section: style, keywords: ["glow", "flash"], isMore: true),
                // Sound.
                toggle(
                    BatterySettings.playsSound, String(localized: "Play a sound", bundle: .texts), section: style,
                    keywords: ["sound", "audio"], isMore: true),
                // The menu bar battery.
                toggle(
                    BatterySettings.showsInMenuBar,
                    String(localized: "Show the battery in the menu bar", bundle: .texts),
                    detail: String(
                        localized: "With the percentage inside. Click it for your other devices' batteries.",
                        bundle: .texts), section: menuBar, keywords: ["icon", "percent", "status"]),
            ])
    }
}
