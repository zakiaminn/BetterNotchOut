// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Activity page in Settings.
extension ActivityFeature {
    /// The page: the three daily goals, where the rings show, the history and the permission.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let goals = String(localized: "Daily goals", bundle: .texts)
        // Display.
        let display = String(localized: "Show", bundle: .texts)
        // Data.
        let data = String(localized: "History", bundle: .texts)
        // Permission.
        let permission = String(localized: "Permission", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "figure.walk.circle",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Pointer distance.
                SettingsRow(
                    id: "moveGoal", title: String(localized: "Move", bundle: .texts), section: goals,
                    keywords: ["goal", "pointer", "mouse", "meters", "distance"]
                ) {
                    // 25 to 500 meters.
                    NumberSliderRow(
                        settings: settings, key: ActivitySettings.moveGoal,
                        title: String(localized: "Move", bundle: .texts),
                        range: 25...500, step: 25, format: { String(localized: "\(Int($0)) m", bundle: .texts) })
                },
                // Keys typed.
                SettingsRow(
                    id: "typeGoal", title: String(localized: "Type", bundle: .texts), section: goals,
                    keywords: ["goal", "keys", "keystrokes", "typing"]
                ) {
                    // A few round numbers.
                    ChoicePickerRow(
                        settings: settings, key: ActivitySettings.typeGoal,
                        title: String(localized: "Type", bundle: .texts),
                        choices: [1_000, 2_500, 5_000, 10_000, 20_000].map {
                            // n keys.
                            SettingChoice($0, String(localized: "\($0.formatted()) keys", bundle: .texts))
                        })
                },
                // Focus minutes.
                SettingsRow(
                    id: "focusGoal", title: String(localized: "Focus", bundle: .texts), section: goals,
                    keywords: ["goal", "focus", "minutes", "pomodoro"]
                ) {
                    // A few lengths.
                    ChoicePickerRow(
                        settings: settings, key: ActivitySettings.focusGoal,
                        title: String(localized: "Focus", bundle: .texts),
                        choices: [30, 60, 90, 120, 180, 240].map {
                            // n minutes.
                            SettingChoice($0, String(localized: "\($0) min", bundle: .texts))
                        })
                },
                // Rings beside the notch.
                SettingsRow(
                    id: "notchRings", title: String(localized: "Rings beside the notch", bundle: .texts),
                    section: display,
                    keywords: ["rings", "notch", "island"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: ActivitySettings.notchRings,
                        title: String(localized: "Rings beside the notch", bundle: .texts),
                        detail: String(localized: "Shown when nothing else is in the island.", bundle: .texts))
                },
                // The orb.
                SettingsRow(
                    id: "orb", title: String(localized: "Floating orb", bundle: .texts), section: display,
                    keywords: ["orb", "floating", "desktop"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: ActivitySettings.orb,
                        title: String(localized: "Floating orb", bundle: .texts),
                        detail: String(localized: "A small draggable ring that stays on top.", bundle: .texts))
                },
                // Clear.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear history", bundle: .texts), section: data,
                    keywords: ["clear", "delete", "reset", "history"]
                ) {
                    // Two clicks to clear.
                    ConfirmedClearRow(
                        detail: String(
                            localized: "Only counts are kept, never what you type. They stay on this Mac.",
                            bundle: .texts),
                        isAvailable: { ActivityFeature.running != nil },
                        clear: { ActivityFeature.running?.clearHistory() })
                },
            ] + context.permissionRows(Array(requiredPermissions).sorted(), section: permission))
    }
}
