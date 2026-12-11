// AppKit provides NSWorkspace.
import AppKit
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Now Playing page in Settings.
extension NowPlayingFeature {
    /// The page: the switch, then the closed island, the player and which apps count.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The closed-island heading.
        let island = String(localized: "On the island", bundle: .module)
        // The player heading.
        let player = String(localized: "Player", bundle: .module)
        // The sources heading.
        let sources = String(localized: "Apps", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "music.note",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // Track info policy.
                SettingsRow(
                    id: "trackInfo", title: String(localized: "Show the song title", bundle: .module), section: island,
                    keywords: ["title", "track", "song", "marquee", "popup"]
                ) {
                    // A menu of three.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.trackInfo,
                        title: String(localized: "Show the song title", bundle: .module),
                        choices: [
                            // Never.
                            SettingChoice(.never, String(localized: "Never", bundle: .module)),
                            // On change.
                            SettingChoice(.onChange, String(localized: "When the song changes", bundle: .module)),
                            // Always.
                            SettingChoice(.always, String(localized: "Always, beside the artwork", bundle: .module)),
                        ])
                },
                // Hide after pause.
                SettingsRow(
                    id: "hideAfterPause", title: String(localized: "Hide after pausing", bundle: .module),
                    section: island, keywords: ["pause", "hide", "linger", "timeout"]
                ) {
                    // Seconds, or never.
                    TimeoutPickerRow(
                        settings: settings, key: NowPlayingSettings.hideAfterPause,
                        title: String(localized: "Hide after pausing", bundle: .module),
                        choices: NowPlayingSettings.hideAfterPauseChoices)
                },
                // Swipes.
                SettingsRow(
                    id: "swipeChangesTrack", title: String(localized: "Swipe to change song", bundle: .module),
                    section: island, keywords: ["swipe", "gesture", "next", "previous", "trackpad"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.swipeChangesTrack,
                        title: String(localized: "Swipe to change song", bundle: .module),
                        detail: String(
                            localized: "Swipe left or right with two fingers over the closed island.", bundle: .module))
                },
                // Square artwork.
                SettingsRow(
                    id: "squareArtwork", title: String(localized: "Square artwork", bundle: .module), section: player,
                    keywords: ["artwork", "cover", "corners"]
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.squareArtwork,
                        title: String(localized: "Square artwork", bundle: .module))
                },
                // Tint.
                SettingsRow(
                    id: "tintFromArtwork", title: String(localized: "Color from artwork", bundle: .module),
                    section: player, keywords: ["color", "tint", "accent", "bars"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.tintFromArtwork,
                        title: String(localized: "Color from artwork", bundle: .module),
                        detail: String(
                            localized: "The bars and the progress bar take their color from the cover.",
                            bundle: .module))
                },
                // Spoken word.
                SettingsRow(
                    id: "spokenWordSkips", title: String(localized: "Skip 15 seconds in podcasts", bundle: .module),
                    section: player, keywords: ["podcast", "audiobook", "skip", "15"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.spokenWordSkips,
                        title: String(localized: "Skip 15 seconds in podcasts", bundle: .module),
                        detail: String(
                            localized:
                                "Podcasts and audiobooks get back and forward buttons instead of previous and next.",
                            bundle: .module))
                },
                // Default player.
                SettingsRow(
                    id: "defaultPlayer", title: String(localized: "Play opens", bundle: .module), section: player,
                    keywords: ["default", "player", "music", "spotify", "app"]
                ) {
                    // A menu of installed players.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.defaultPlayer,
                        title: String(localized: "Play opens", bundle: .module),
                        detail: String(
                            localized: "The app the play button starts when nothing is playing.", bundle: .module),
                        choices: playerChoices())
                },
                // Browsers.
                SettingsRow(
                    id: "includeBrowsers", title: String(localized: "Include browsers", bundle: .module),
                    section: sources, keywords: ["browser", "video", "youtube", "safari", "chrome"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.includeBrowsers,
                        title: String(localized: "Include browsers", bundle: .module),
                        detail: String(localized: "Show video and music playing in a browser tab.", bundle: .module))
                },
                // Ignored apps.
                SettingsRow(
                    id: "ignoredApps", title: String(localized: "Ignore these apps", bundle: .module),
                    section: sources, keywords: ["ignore", "exclude", "apps", "calls"]
                ) {
                    // The app list.
                    VStack(alignment: .leading, spacing: 4) {
                        // The list.
                        AppListRow(
                            settings: settings, key: NowPlayingSettings.ignoredApps,
                            title: String(localized: "Ignore these apps", bundle: .module))
                        // Calls are always left out.
                        Text("Call and meeting apps are always left out.", bundle: .module)
                            // Small.
                            .font(.caption)
                            // Dimmed.
                            .foregroundStyle(.secondary)
                    }
                },
            ])
    }

    /// The players offered for the play button: Music, then other installed players.
    static func playerChoices() -> [SettingChoice<String>] {
        // Music is the empty default.
        var choices = [SettingChoice("", String(localized: "Music", bundle: .module))]
        // Other known players that are installed.
        for bundleID in MediaApps.players where bundleID != "com.apple.Music" {
            // Installed?
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { continue }
            // Its name, without ".app".
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            // Offer it.
            choices.append(SettingChoice(bundleID, name))
        }
        // Done.
        return choices
    }
}
