// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The App Mixer page in Settings.
extension AppMixerFeature {
    /// The page: the switch and what the mixer does.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "slider.vertical.3",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // How it works.
                SettingsRow(
                    id: "about", title: String(localized: "How the mixer works", bundle: .module),
                    keywords: ["volume", "eq", "equalizer", "per app", "output", "system audio recording"]
                ) {
                    // The explanation.
                    Text(
                        "Open the Mixer tab to change an app's volume, bass, mid and treble (±12 dB) or send it to other speakers. Only apps you change are touched, and every change is undone when you turn the mixer off or quit. Needs macOS 14.4 and System Audio Recording.",
                        bundle: .module
                    )
                    // Small.
                    .font(.caption)
                    // Dimmed.
                    .foregroundStyle(.secondary)
                },
            ])
    }
}
