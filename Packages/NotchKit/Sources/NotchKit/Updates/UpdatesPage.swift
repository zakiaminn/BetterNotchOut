// SwiftUI provides the view types.
import SwiftUI

extension CoreSettingsPages {
    /// Updates: whether to look for them, which ones and how (APP-07).
    /// - Parameters:
    ///   - updates: Looks for updates.
    ///   - settings: Typed preferences.
    static func updates(_ updates: UpdateController, settings: SettingsStore) -> SettingsPage {
        // By hand.
        var rows = [
            // Now.
            SettingsRow(
                id: "checkNow", title: String(localized: "Check for updates", bundle: .texts),
                keywords: ["update", "upgrade", "new version", "sparkle", "download"]
            ) { CheckNowRow(updates: updates) }
        ]
        // By itself, in builds that can.
        if updates.isSetUp {
            // How.
            rows += [
                // Once a day.
                SettingsRow(
                    id: "checksDaily", title: String(localized: "Look for updates every day", bundle: .texts),
                    keywords: ["automatic", "daily", "background"]
                ) {
                    // Says what it means for privacy.
                    SettingToggleRow(
                        settings: settings, key: UpdateSettings.checksDaily,
                        title: String(localized: "Look for updates every day", bundle: .texts),
                        detail: String(
                            localized: "Reads a list of versions from GitHub. Nothing about you or your Mac is sent.",
                            bundle: .texts))
                },
                // Without asking.
                SettingsRow(
                    id: "installsByItself", title: String(localized: "Install updates by itself", bundle: .texts),
                    keywords: ["automatic", "silent", "quit"]
                ) {
                    // Only with the daily look.
                    SettingToggleRow(
                        settings: settings, key: UpdateSettings.installsByItself,
                        title: String(localized: "Install updates by itself", bundle: .texts),
                        detail: String(
                            localized: "Loads an update in the background and installs it when BetterNotchOut quits.",
                            bundle: .texts)
                    )
                    // Nothing to install otherwise.
                    .disabled(!settings[UpdateSettings.checksDaily])
                },
                // Betas.
                SettingsRow(
                    id: "includesBetas", title: String(localized: "Offer beta versions", bundle: .texts),
                    keywords: ["beta", "preview", "test", "channel"]
                ) {
                    // Says what that means.
                    SettingToggleRow(
                        settings: settings, key: UpdateSettings.includesBetas,
                        title: String(localized: "Offer beta versions", bundle: .texts),
                        detail: String(localized: "New things earlier, with more bugs.", bundle: .texts))
                },
            ]
        }
        // Build the page.
        return SettingsPage(
            id: CorePageID.updates, title: String(localized: "Updates", bundle: .texts),
            systemImage: "arrow.down.circle", order: 55, rows: rows)
    }
}

/// The version, the last check and a button.
private struct CheckNowRow: View {
    /// Looks for updates.
    let updates: UpdateController

    /// Label plus button.
    var body: some View {
        // The usual row.
        LabeledContent {
            // This copy can.
            if updates.isSetUp {
                // Now.
                Button {
                    updates.checkNow()
                } label: {
                    Text("Check Now", bundle: .texts)
                }
            } else if let url = URL(string: "https://github.com/zakiaminn/BetterNotchOut/releases") {
                // By hand.
                Link(destination: url) { Text("Releases on GitHub", bundle: .texts) }
            }
        } label: {
            // What runs now.
            Text("BetterNotchOut \(AppVersion.short)", bundle: .texts)
            // When it last looked, or why it can't.
            Text(detail)
        }
        // Another check may have happened since the page was open last.
        .onAppear { updates.refresh() }
    }

    /// When it last looked, in words.
    private var detail: String {
        // This copy can't.
        guard updates.isSetUp else {
            // Says what to do.
            return String(
                localized: "Updates aren't set up in this build. New versions are on GitHub.", bundle: .texts)
        }
        // Never looked.
        guard let date = updates.lastCheck else {
            // Said.
            return String(localized: "Not checked yet.", bundle: .texts)
        }
        // The day and time.
        return String(
            localized: "Last checked \(date.formatted(date: .abbreviated, time: .shortened)).", bundle: .texts)
    }
}
