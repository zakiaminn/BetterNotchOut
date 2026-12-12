// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Keyboard Cleaner page in Settings.
extension KeyboardCleanerFeature {
    /// The page: how long a lock lasts, how to end it, and the permission it needs.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let lock = String(localized: "Lock", bundle: .module)
        // Permission.
        let permission = String(localized: "Permission", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "keyboard",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // How long.
                SettingsRow(
                    id: "seconds", title: String(localized: "Lock for", bundle: .module), section: lock,
                    keywords: ["clean", "wipe", "seconds", "length"]
                ) {
                    // A few lengths.
                    ChoicePickerRow(
                        settings: settings, key: KeyboardCleanerSettings.seconds,
                        title: String(localized: "Lock for", bundle: .module),
                        detail: String(
                            localized:
                                "Click Clean Keyboard in the island's header to lock the keyboard; hold it to black out the screens too. Press ⌃⌥⌘⎋ or click Unlock to end early.",
                            bundle: .module),
                        choices: [30, 60, 90, 120].map {
                            // n seconds.
                            SettingChoice($0, String(localized: "\($0) seconds", bundle: .module))
                        })
                },
            ] + context.permissionRows(Array(requiredPermissions).sorted(), section: permission))
    }
}
