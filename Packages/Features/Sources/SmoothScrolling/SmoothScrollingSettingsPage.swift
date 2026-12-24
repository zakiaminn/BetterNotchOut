import NotchKit
import SwiftUI

extension SmoothScrollingFeature {
    /// The Smooth Scrolling page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let feel = String(localized: "Feel", bundle: .texts)
        // Apps.
        let apps = String(localized: "Apps", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "computermouse",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Speed.
                SettingsRow(
                    id: "speed", title: String(localized: "Distance per notch", bundle: .texts), section: feel,
                    keywords: ["speed", "wheel"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: SmoothScrollingSettings.speed,
                        title: String(localized: "Distance per notch", bundle: .texts),
                        choices: [0.75, 1.0, 1.5, 2.0].map {
                            SettingChoice($0, String(localized: "\($0, format: .number)×", bundle: .texts))
                        },
                        segmented: true)
                },
                // Smoothness.
                SettingsRow(
                    id: "smoothness", title: String(localized: "Glide", bundle: .texts), section: feel,
                    keywords: ["smoothness", "duration"]
                ) {
                    // A choice.
                    ChoicePickerRow(
                        settings: settings, key: SmoothScrollingSettings.smoothness,
                        title: String(localized: "Glide", bundle: .texts),
                        choices: [
                            SettingChoice("short", String(localized: "Short", bundle: .texts)),
                            SettingChoice("medium", String(localized: "Medium", bundle: .texts)),
                            SettingChoice("long", String(localized: "Long", bundle: .texts)),
                        ], segmented: true)
                },
                // Games.
                SettingsRow(
                    id: "skipGames", title: String(localized: "Leave games alone", bundle: .texts), section: apps,
                    keywords: ["games"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: SmoothScrollingSettings.skipGames,
                        title: String(localized: "Leave games alone", bundle: .texts),
                        detail: String(
                            localized: "Apps that say they're games get the wheel's own scrolling.", bundle: .texts))
                },
                // Excluded apps.
                SettingsRow(
                    id: "excludedApps", title: String(localized: "Leave these apps alone", bundle: .texts),
                    section: apps, keywords: ["exclude", "apps"]
                ) {
                    // The app list.
                    AppListRow(
                        settings: settings, key: SmoothScrollingSettings.excludedApps,
                        title: String(localized: "Leave these apps alone", bundle: .texts))
                },
            ])
    }
}
