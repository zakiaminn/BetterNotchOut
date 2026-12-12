// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Quick Message page in Settings.
extension QuickMessageFeature {
    /// The page: the switch and the service the tab starts on.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "message",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The starting service.
                SettingsRow(
                    id: "service", title: String(localized: "Send as", bundle: .module),
                    keywords: ["imessage", "sms", "text", "service", "messages"]
                ) {
                    // Two side-by-side choices.
                    ChoicePickerRow(
                        settings: settings, key: QuickMessageSettings.service,
                        title: String(localized: "Send as", bundle: .module),
                        detail: String(
                            localized:
                                "Messages are sent through the Messages app after you confirm. The first send asks you to let BetterNotchOut control Messages. Text messages need iPhone Text Message Forwarding.",
                            bundle: .module),
                        choices: [
                            // iMessage.
                            SettingChoice(.iMessage, String(localized: "iMessage", bundle: .module)),
                            // SMS.
                            SettingChoice(.sms, String(localized: "SMS", bundle: .module)),
                        ], segmented: true)
                },
            ])
    }
}
