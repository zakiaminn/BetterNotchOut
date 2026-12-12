// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the note.
import SwiftUI

extension SiriIslandFeature {
    /// The Siri Island page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The section.
        let section = String(localized: "Siri", bundle: .module)
        // Row titles.
        let open = String(localized: "Open Siri", bundle: .module)
        // How it works.
        let how = String(localized: "When it shows", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: SiriSymbol.name,
            order: FeatureSettingsPages.order,
            rows: [
                context.enabledRow(),
                // The shortcut.
                SettingsRow(id: "shortcut", title: open, section: section, keywords: ["shortcut", "summon", "ask"]) {
                    // Recordable.
                    FeatureShortcutRow(shortcut, title: open)
                },
                // The note.
                SettingsRow(id: "how", title: how, section: section, keywords: ["assistant", "voice"]) {
                    // What to expect.
                    Text(
                        "The notch lights up while Siri is on screen, however you called it. Siri itself is set up in System Settings.",
                        bundle: .module
                    )
                    // Smaller than rows.
                    .font(.callout)
                    // Quiet.
                    .foregroundStyle(.secondary)
                },
            ])
    }
}
