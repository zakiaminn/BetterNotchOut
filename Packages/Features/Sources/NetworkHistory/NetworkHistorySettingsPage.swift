// Foundation provides the file check and notifications.
import Foundation
// NotchKit provides the settings page and row types.
import NotchKit

/// The Network History page in Settings.
extension NetworkHistoryFeature {
    /// The page: the switch and clearing the history.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "arrow.up.arrow.down",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Clearing.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear history", bundle: .module),
                    section: String(localized: "History", bundle: .module),
                    keywords: ["delete", "clear", "reset", "history"]
                ) {
                    // Asks first.
                    ConfirmedClearRow(
                        detail: String(
                            localized:
                                "Counts only amounts, never what you visit. A year is kept on this Mac. Traffic while the Mac sleeps isn't counted.",
                            bundle: .module),
                        isAvailable: { FileManager.default.fileExists(atPath: file.url.path) },
                        clear: {
                            // The file, also while the feature is off.
                            file.remove()
                            // The running feature forgets too.
                            NotificationCenter.default.post(name: cleared, object: nil)
                        })
                },
            ])
    }
}
