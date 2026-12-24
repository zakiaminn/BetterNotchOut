// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Notifications page in Settings.
extension NotificationsFeature {
    /// The page: how notifications look, what macOS does with its own, and which apps are left out.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let look = String(localized: "On the island", bundle: .texts)
        // What macOS does.
        let system = String(localized: "In macOS", bundle: .texts)
        // Which apps.
        let apps = String(localized: "Apps", bundle: .texts)
        // Permissions.
        let permission = String(localized: "Permission", bundle: .texts)
        // One toggle row.
        func toggle(
            _ id: String, _ key: SettingKey<Bool>, _ title: String, _ detail: String, _ section: String,
            _ keywords: [String]
        ) -> SettingsRow {
            // The row.
            SettingsRow(id: id, title: title, section: section, keywords: keywords) {
                // The toggle.
                SettingToggleRow(settings: settings, key: key, title: title, detail: detail)
            }
        }
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "bell.badge",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Full or small.
                SettingsRow(
                    id: "size", title: String(localized: "Size", bundle: .texts), section: look,
                    keywords: ["size", "expand", "hover", "compact"]
                ) {
                    // Two choices.
                    ChoicePickerRow(
                        settings: settings, key: NotificationsSettings.size,
                        title: String(localized: "Size", bundle: .texts),
                        choices: [
                            // Everything.
                            SettingChoice(
                                NotificationSize.full, String(localized: "Full", bundle: .texts)),
                            // One line first.
                            SettingChoice(
                                NotificationSize.compact,
                                String(localized: "One line, more under the pointer", bundle: .texts)),
                        ])
                },
                // How long.
                SettingsRow(
                    id: "seconds", title: String(localized: "Show for", bundle: .texts), section: look,
                    keywords: ["duration", "seconds", "time"]
                ) {
                    // Seconds.
                    SecondsSliderRow(
                        settings: settings, key: NotificationsSettings.seconds,
                        title: String(localized: "Show for", bundle: .texts), range: 2...15)
                },
                // The number.
                toggle(
                    "badge", NotificationsSettings.showsBadge,
                    String(localized: "Count new ones beside the notch", bundle: .texts),
                    String(localized: "The number goes away when you look at the list.", bundle: .texts), look,
                    ["badge", "unread", "count", "red"]),
                // macOS's banners.
                toggle(
                    "hidesBanners", NotificationsSettings.hidesBanners,
                    String(localized: "Hide the macOS banner", bundle: .texts),
                    String(
                        localized:
                            "The banner appears off screen instead. Notification Center still lists it. Sounds stay as they are.",
                        bundle: .texts), system, ["banner", "hide", "only", "notch"]),
                // During a Focus.
                toggle(
                    "duringFocus", NotificationsSettings.duringFocus,
                    String(localized: "Also show what a Focus silences", bundle: .texts),
                    String(
                        localized: "Needs Full Disk Access, because macOS shows no banner for these.", bundle: .texts),
                    system, ["focus", "do not disturb", "silenced"]),
                // Muted apps.
                SettingsRow(
                    id: "mutedApps", title: String(localized: "Leave these to macOS", bundle: .texts), section: apps,
                    keywords: ["mute", "ignore", "exclude", "app"]
                ) {
                    // The list.
                    AppListRow(
                        settings: settings, key: NotificationsSettings.mutedApps,
                        title: String(localized: "Leave these to macOS", bundle: .texts))
                },
            ] + context.permissionRows([.accessibility, .fullDiskAccess], section: permission))
    }
}
