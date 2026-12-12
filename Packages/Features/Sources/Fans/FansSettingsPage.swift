// NotchKit provides the settings rows.
import NotchKit
// SwiftUI provides the text.
import SwiftUI

/// The Fans page. The speeds themselves are in the tab, next to the fans.
@MainActor
enum FansSettingsPage {
    /// Builds the page.
    /// - Parameter context: What the page reads and changes.
    static func make(_ context: FeatureSettingsContext) -> SettingsPage {
        // The section.
        let section = String(localized: "Fans", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: FansFeature.id), title: FansFeature.displayName,
            systemImage: "fan", order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // What to expect.
                SettingsRow(
                    id: "safety", title: String(localized: "How fans stay safe", bundle: .module), section: section,
                    keywords: ["temperature", "safety", "heat", "manual", "curve"]
                ) {
                    // In a few sentences.
                    Text(
                        "Choose Auto, Manual or Curve for each fan in the Fans tab. A speed you set is the least a fan turns: it speeds up by itself as your Mac gets warm. macOS takes over at 95 °C, while your Mac sleeps, and whenever BetterNotchOut isn't running.",
                        bundle: .module
                    )
                    // Dim.
                    .font(.callout).foregroundStyle(.secondary)
                },
                // The helper.
                context.helperRow(section: section),
            ])
    }
}
