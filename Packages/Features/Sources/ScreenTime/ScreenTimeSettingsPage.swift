// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Screen Time page in Settings.
extension ScreenTimeFeature {
    /// The page: when counting pauses, and the history.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let counting = String(localized: "Counting", bundle: .module)
        // Data.
        let data = String(localized: "History", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "hourglass",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Idle pause.
                SettingsRow(
                    id: "idleMinutes", title: String(localized: "Pause after no input for", bundle: .module),
                    section: counting, keywords: ["idle", "away", "pause"]
                ) {
                    // A few lengths.
                    ChoicePickerRow(
                        settings: settings, key: ScreenTimeSettings.idleMinutes,
                        title: String(localized: "Pause after no input for", bundle: .module),
                        detail: String(
                            localized: "Counting also pauses while the screen is locked or the Mac sleeps.",
                            bundle: .module),
                        choices: [1, 2, 5, 10, 15].map {
                            // n minutes.
                            SettingChoice($0, String(localized: "\($0) min", bundle: .module))
                        })
                },
                // Clear.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear history", bundle: .module), section: data,
                    keywords: ["clear", "delete", "reset", "history"]
                ) {
                    // Two clicks to clear.
                    ConfirmedClearRow(
                        detail: String(
                            localized: "Time per app for the last 35 days. It stays on this Mac.", bundle: .module),
                        isAvailable: { ScreenTimeFeature.running != nil },
                        clear: { ScreenTimeFeature.running?.clearHistory() })
                },
            ])
    }
}
