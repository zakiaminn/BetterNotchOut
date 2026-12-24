// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Keep Awake page in Settings.
extension KeepAwakeFeature {
    /// The page: what stays awake, the default length, the reminder and where it shows.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The heading.
        let options = String(localized: "Options", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "cup.and.saucer",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Display or only the system.
                SettingsRow(
                    id: "displayOn", title: String(localized: "Keep the display on", bundle: .texts), section: options,
                    keywords: ["display", "screen", "sleep", "caffeinate"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: KeepAwakeSettings.displayOn,
                        title: String(localized: "Keep the display on", bundle: .texts),
                        detail: String(
                            localized: "Off keeps the Mac awake but lets the display sleep.", bundle: .texts))
                },
                // How long a click keeps it awake.
                SettingsRow(
                    id: "defaultMinutes", title: String(localized: "A click keeps it awake", bundle: .texts),
                    section: options, keywords: ["length", "duration", "minutes"]
                ) {
                    // Until turned off or a length.
                    ChoicePickerRow(
                        settings: settings, key: KeepAwakeSettings.defaultMinutes,
                        title: String(localized: "A click keeps it awake", bundle: .texts),
                        choices: [SettingChoice(0, String(localized: "Until turned off", bundle: .texts))]
                            + AwakeSpan.menuMinutes.map { SettingChoice($0, lengthText(minutes: $0)) })
                },
                // The reminder.
                SettingsRow(
                    id: "reminderHours", title: String(localized: "Remind me it's on", bundle: .texts),
                    section: options,
                    keywords: ["reminder", "hours"]
                ) {
                    // Never or every few hours.
                    ChoicePickerRow(
                        settings: settings, key: KeepAwakeSettings.reminderHours,
                        title: String(localized: "Remind me it's on", bundle: .texts),
                        choices: [SettingChoice(0, String(localized: "Never", bundle: .texts))]
                            + [1, 2, 4, 8].map {
                                // Every n hours.
                                SettingChoice($0, String(localized: "Every \($0) h", bundle: .texts))
                            })
                },
                // The cup beside the notch.
                SettingsRow(
                    id: "showsStatus", title: String(localized: "Show a cup beside the notch", bundle: .texts),
                    section: options, keywords: ["status", "notch", "icon"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: KeepAwakeSettings.showsStatus,
                        title: String(localized: "Show a cup beside the notch", bundle: .texts))
                },
                // The menu bar item.
                SettingsRow(
                    id: "menuBarItem", title: String(localized: "Show in the menu bar", bundle: .texts),
                    section: options, keywords: ["menu bar", "status item"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: KeepAwakeSettings.menuBarItem,
                        title: String(localized: "Show in the menu bar", bundle: .texts))
                },
            ])
    }

    /// A length like "30 min" or "2 hr".
    /// - Parameter minutes: The length in minutes.
    static func lengthText(minutes: Int) -> String {
        // Hours and minutes, short.
        let formatter = DateComponentsFormatter()
        // Short unit names.
        formatter.unitsStyle = .short
        // Hours and minutes only.
        formatter.allowedUnits = [.hour, .minute]
        // The text, or the bare number.
        return formatter.string(from: TimeInterval(minutes * 60)) ?? "\(minutes)"
    }
}
