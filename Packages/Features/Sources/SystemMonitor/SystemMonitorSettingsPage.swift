// NotchKit provides the settings page and row types.
import NotchKit

/// The System Monitor page in Settings.
extension SystemMonitorFeature {
    /// The page: how often it reads and what programs are sorted by.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The heading.
        let options = String(localized: "Options", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "gauge.medium",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // How often.
                SettingsRow(
                    id: "interval", title: String(localized: "Update every", bundle: .module), section: options,
                    keywords: ["interval", "seconds", "refresh"]
                ) {
                    // A few seconds.
                    ChoicePickerRow(
                        settings: settings, key: SystemMonitorSettings.interval,
                        title: String(localized: "Update every", bundle: .module),
                        choices: [1, 2, 5].map { SettingChoice($0, String(localized: "\($0) s", bundle: .module)) })
                },
                // What programs are sorted by.
                SettingsRow(
                    id: "sortsByEnergy", title: String(localized: "Sort apps by energy", bundle: .module),
                    section: options, keywords: ["energy", "power", "cpu", "processes"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: SystemMonitorSettings.sortsByEnergy,
                        title: String(localized: "Sort apps by energy", bundle: .module),
                        detail: String(
                            localized:
                                "Macs that don't count energy sort by processor use instead. The Mac is read only while the tab or the card is open.",
                            bundle: .module))
                },
            ])
    }
}
