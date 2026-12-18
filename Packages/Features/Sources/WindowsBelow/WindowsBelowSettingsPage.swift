// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the text.
import SwiftUI

extension WindowsBelowFeature {
    /// The Keep Windows Below page in Settings: the switch, the permission and what to expect.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The permission's section.
        let access = String(localized: "Permission", bundle: .module)
        // The explanation's section.
        let about = String(localized: "How it works", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName,
            systemImage: "rectangle.topthird.inset.filled", order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([.accessibility], section: access) + [
                // What it does and the alternative.
                SettingsRow(
                    id: "about", title: about, section: about,
                    keywords: ["menu bar", "external", "monitor", "top", "overlap", "full screen"]
                ) {
                    // Small print.
                    Text(
                        "Windows move down when you let go of them. Full-screen windows still fill the display. If you'd rather see the menu bar there, set macOS to hide it in full screen only.",
                        bundle: .module
                    )
                    // Dimmed.
                    .foregroundStyle(.secondary)
                }
            ])
    }
}
