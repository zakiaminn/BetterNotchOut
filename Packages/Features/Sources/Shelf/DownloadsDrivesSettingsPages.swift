// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Downloads page in Settings.
extension DownloadsFeature {
    /// The page: the switch and AirDrop arrivals.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "arrow.down.circle",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // AirDrop to shelf.
                SettingsRow(
                    id: "airDropToShelf", title: String(localized: "Put AirDrop files on the shelf", bundle: .module),
                    keywords: ["airdrop", "shelf", "receive"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: context.settings, key: ShelfSettings.airDropToShelf,
                        title: String(localized: "Put AirDrop files on the shelf", bundle: .module),
                        detail: String(
                            localized:
                                "Files you receive with AirDrop also appear on the shelf. The originals stay in Downloads.",
                            bundle: .module))
                },
            ])
    }
}

/// The Drives page in Settings.
extension DrivesFeature {
    /// The page: the switch and app installs.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The page.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "externaldrive",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Install offer.
                SettingsRow(
                    id: "offerInstall",
                    title: String(localized: "Offer to install apps from disk images", bundle: .module),
                    keywords: ["dmg", "install", "applications", "disk image"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: context.settings, key: ShelfSettings.offerInstall,
                        title: String(localized: "Offer to install apps from disk images", bundle: .module),
                        detail: String(
                            localized: "An Install button copies the app to Applications, then ejects the image.",
                            bundle: .module))
                },
            ])
    }
}
