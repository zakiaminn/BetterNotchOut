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
        let island = String(localized: "On the island", bundle: .texts)
        // The player heading.
        let player = String(localized: "Player", bundle: .texts)
        // The lyrics heading.
        let lyrics = String(localized: "Lyrics", bundle: .texts)
        // The sources heading.
        let sources = String(localized: "Apps", bundle: .texts)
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
                    id: "trackInfo", title: String(localized: "Show the song title", bundle: .texts), section: island,
                    keywords: ["title", "track", "song", "marquee", "popup"]
                ) {
                    // A menu of three.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.trackInfo,
                        title: String(localized: "Show the song title", bundle: .texts),
                        choices: [
                            // Never.
                            SettingChoice(.never, String(localized: "Never", bundle: .texts)),
                            // On change.
                            SettingChoice(.onChange, String(localized: "When the song changes", bundle: .texts)),
                            // Always.
                            SettingChoice(.always, String(localized: "Always, beside the artwork", bundle: .texts)),
                        ])
                },
                // Hide after pause.
                SettingsRow(
                    id: "hideAfterPause", title: String(localized: "Hide after pausing", bundle: .texts),
                    section: island, keywords: ["pause", "hide", "linger", "timeout"], isMore: true
                ) {
                    // Seconds, or never.
                    TimeoutPickerRow(
                        settings: settings, key: NowPlayingSettings.hideAfterPause,
                        title: String(localized: "Hide after pausing", bundle: .texts),
                        choices: NowPlayingSettings.hideAfterPauseChoices)
                },
                // Swipes.
                SettingsRow(
                    id: "swipeChangesTrack", title: String(localized: "Swipe to change song", bundle: .texts),
                    section: island, keywords: ["swipe", "gesture", "next", "previous", "trackpad"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.swipeChangesTrack,
                        title: String(localized: "Swipe to change song", bundle: .texts),
                        detail: String(
                            localized: "Swipe left or right with two fingers over the closed island.", bundle: .texts))
                },
                // Square artwork.
                SettingsRow(
                    id: "squareArtwork", title: String(localized: "Square artwork", bundle: .texts), section: player,
                    keywords: ["artwork", "cover", "corners"], isMore: true
                ) {
                    // Toggle.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.squareArtwork,
                        title: String(localized: "Square artwork", bundle: .texts))
                },
                // What moves the bars.
                SettingsRow(
                    id: "visualizer", title: String(localized: "Bars", bundle: .texts), section: player,
                    keywords: ["visualizer", "bars", "equalizer", "spectrum", "audio"], isMore: true
                ) {
                    // Rhythm or live.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.visualizer,
                        title: String(localized: "Bars", bundle: .texts),
                        detail: String(
                            localized:
                                "Live audio follows what the Mac plays. macOS asks once for System Audio Recording; nothing is recorded or kept, and the bars stop listening when playback pauses or Low Power Mode is on.",
                            bundle: .texts),
                        choices: [
                            // Their own rhythm.
                            SettingChoice(.rhythm, String(localized: "Gentle rhythm", bundle: .texts)),
                            // The Mac's audio.
                            SettingChoice(.live, String(localized: "Live audio", bundle: .texts)),
                        ])
                },
                // Tint.
                SettingsRow(
                    id: "tintFromArtwork", title: String(localized: "Color from artwork", bundle: .texts),
                    section: player, keywords: ["color", "tint", "accent", "bars"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.tintFromArtwork,
                        title: String(localized: "Color from artwork", bundle: .texts),
                        detail: String(
                            localized: "The bars and the progress bar take their color from the cover.",
                            bundle: .texts))
                },
                // Spoken word.
                SettingsRow(
                    id: "spokenWordSkips", title: String(localized: "Skip 15 seconds in podcasts", bundle: .texts),
                    section: player, keywords: ["podcast", "audiobook", "skip", "15"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.spokenWordSkips,
                        title: String(localized: "Skip 15 seconds in podcasts", bundle: .texts),
                        detail: String(
                            localized:
                                "Podcasts and audiobooks get back and forward buttons instead of previous and next.",
                            bundle: .texts))
                },
                // Default player.
                SettingsRow(
                    id: "defaultPlayer", title: String(localized: "Play opens", bundle: .texts), section: player,
                    keywords: ["default", "player", "music", "spotify", "app"]
                ) {
                    // A menu of installed players.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.defaultPlayer,
                        title: String(localized: "Play opens", bundle: .texts),
                        detail: String(
                            localized: "The app the play button starts when nothing is playing.", bundle: .texts),
                        choices: playerChoices())
                },
                // Where lyrics show.
                SettingsRow(
                    id: "lyrics", title: String(localized: "Synced lyrics", bundle: .texts), section: lyrics,
                    keywords: ["lyrics", "karaoke", "lrclib", "words", "sing"]
                ) {
                    // A menu of three, with what turning it on sends.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.lyrics,
                        title: String(localized: "Synced lyrics", bundle: .texts),
                        detail: String(
                            localized:
                                "Lyrics come from LRCLIB, which is sent the song's title, artist, album and length. Podcasts and browser playback are never looked up.",
                            bundle: .texts),
                        choices: [
                            // Off.
                            SettingChoice(.off, String(localized: "Off", bundle: .texts)),
                            // In the player.
                            SettingChoice(.player, String(localized: "In the player", bundle: .texts)),
                            // Also on the island.
                            SettingChoice(
                                .pill, String(localized: "In the player and beside the notch", bundle: .texts)),
                            // Under the notch on the island.
                            SettingChoice(
                                .belowNotch, String(localized: "In the player and below the notch", bundle: .texts)),
                        ])
                },
                // Timing offset.
                SettingsRow(
                    id: "lyricsOffset", title: String(localized: "Lyrics timing", bundle: .texts), section: lyrics,
                    keywords: ["lyrics", "offset", "timing", "delay", "sync"], isMore: true
                ) {
                    // Earlier or later by up to a second.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.lyricsOffset,
                        title: String(localized: "Lyrics timing", bundle: .texts),
                        detail: String(
                            localized: "Move every line earlier or later when they're out of step.", bundle: .texts),
                        choices: NowPlayingSettings.lyricsOffsetChoices.map { offset in
                            // The choice and its label.
                            SettingChoice(offset, lyricsOffsetLabel(offset))
                        })
                },
                // Floating lyrics.
                SettingsRow(
                    id: "desktopLyrics", title: String(localized: "Lyrics on the desktop", bundle: .texts),
                    section: lyrics, keywords: ["lyrics", "desktop", "floating", "karaoke", "subtitles"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.desktopLyrics,
                        title: String(localized: "Lyrics on the desktop", bundle: .texts),
                        detail: String(
                            localized:
                                "A line of lyrics floats above your windows while a song plays. Drag it anywhere. It hides while paused, locked or mirroring, and never shows in screenshots or recordings.",
                            bundle: .texts))
                },
                // Where lyrics come from.
                SettingsRow(
                    id: "lyricsSource", title: String(localized: "Lyrics source", bundle: .texts), section: lyrics,
                    keywords: ["lyrics", "source", "provider", "lrclib", "netease", "translation"], isMore: true
                ) {
                    // A menu of three.
                    ChoicePickerRow(
                        settings: settings, key: NowPlayingSettings.lyricsSource,
                        title: String(localized: "Lyrics source", bundle: .texts),
                        detail: String(
                            localized:
                                "NetEase Cloud Music has more Asian songs and translations. When it's chosen, it's sent the same song details as LRCLIB.",
                            bundle: .texts),
                        choices: [
                            // LRCLIB only.
                            SettingChoice(.lrclib, String(localized: "LRCLIB", bundle: .texts)),
                            // LRCLIB first.
                            SettingChoice(
                                .lrclibThenNetEase, String(localized: "LRCLIB, then NetEase", bundle: .texts)),
                            // NetEase first.
                            SettingChoice(
                                .netEaseThenLrclib, String(localized: "NetEase, then LRCLIB", bundle: .texts)),
                        ])
                },
                // Translations.
                SettingsRow(
                    id: "lyricsTranslations", title: String(localized: "Translations", bundle: .texts),
                    section: lyrics, keywords: ["lyrics", "translation", "translate", "netease"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.lyricsTranslations,
                        title: String(localized: "Show translations", bundle: .texts),
                        detail: String(
                            localized:
                                "Under the lyrics on the desktop, for songs whose lyrics came from NetEase with a translation.",
                            bundle: .texts))
                },
                // Floating player.
                SettingsRow(
                    id: "floatingPlayer", title: String(localized: "Floating player", bundle: .texts),
                    section: player, keywords: ["floating", "mini", "player", "window", "pip"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.floatingPlayer,
                        title: String(localized: "Floating player", bundle: .texts),
                        detail: String(
                            localized:
                                "A small player stays above your windows while something plays. Drag it anywhere.",
                            bundle: .texts))
                },
                // Media keys.
                SettingsRow(
                    id: "mediaKeys", title: String(localized: "Media keys", bundle: .texts), section: player,
                    keywords: ["media keys", "play", "pause", "next", "previous", "keyboard", "f8"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.mediaKeys,
                        title: String(localized: "Media keys control the island's player", bundle: .texts),
                        detail: String(
                            localized:
                                "Play, next and previous go to the app shown on the island instead of the system's Now Playing. Needs Accessibility (Settings → General → Permissions); without it the keys work as usual.",
                            bundle: .texts))
                },
                // Browsers.
                SettingsRow(
                    id: "includeBrowsers", title: String(localized: "Include browsers", bundle: .texts),
                    section: sources, keywords: ["browser", "video", "youtube", "safari", "chrome"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.includeBrowsers,
                        title: String(localized: "Include browsers", bundle: .texts),
                        detail: String(localized: "Show video and music playing in a browser tab.", bundle: .texts))
                },
                // YouTube Music's API.
                SettingsRow(
                    id: "youTubeMusicAPI", title: String(localized: "YouTube Music app", bundle: .texts),
                    section: sources, keywords: ["youtube music", "like", "thumbs up", "seek", "api"], isMore: true
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: NowPlayingSettings.youTubeMusicAPI,
                        title: String(localized: "Use the YouTube Music app's API server", bundle: .texts),
                        detail: String(
                            localized:
                                "Adds a thumbs-up button and exact seeking for the YouTube Music desktop app. Turn on its API Server plugin first; the app asks once to allow BetterNotchOut.",
                            bundle: .texts))
                },
                // Speed in browsers.
                SettingsRow(
                    id: "browserSpeed", title: String(localized: "Playback speed in browsers", bundle: .texts),
                    section: sources, keywords: ["speed", "rate", "faster", "browser", "javascript", "video"],
                    isMore: true
                ) {
                    // A toggle per browser.
                    BrowserSpeedRow(settings: settings)
                },
                // Ignored apps.
                SettingsRow(
                    id: "ignoredApps", title: String(localized: "Ignore these apps", bundle: .texts),
                    section: sources, keywords: ["ignore", "exclude", "apps", "calls"], isMore: true
                ) {
                    // The app list.
                    VStack(alignment: .leading, spacing: 4) {
                        // The list.
                        AppListRow(
                            settings: settings, key: NowPlayingSettings.ignoredApps,
                            title: String(localized: "Ignore these apps", bundle: .texts))
                        // Calls are always left out.
                        Text("Call and meeting apps are always left out.", bundle: .texts)
                            // Small.
                            .font(.caption)
                            // Dimmed.
                            .foregroundStyle(.secondary)
                    }
                },
                // Spotify's library and playlists.
                SettingsRow(
                    id: "spotify", title: String(localized: "Spotify library and playlists", bundle: .texts),
                    section: String(localized: "Spotify", bundle: .texts),
                    keywords: ["spotify", "like", "save", "heart", "playlist", "client id", "sign in", "connect"]
                ) {
                    // Client ID, connect, status.
                    SpotifyAccountRow(account: .shared)
                },
            ])
    }

    /// A label for a lyrics offset: "On time", "0.5 s earlier", "1 s later".
    /// - Parameter offset: Seconds; positive shows lines earlier.
    static func lyricsOffsetLabel(_ offset: Double) -> String {
        // No shift.
        guard offset != 0 else { return String(localized: "On time", bundle: .texts) }
        // The size of the shift, without trailing zeros.
        let amount = abs(offset).formatted(.number.precision(.fractionLength(0...2)))
        // Earlier or later.
        return offset > 0
            ? String(localized: "\(amount) s earlier", bundle: .texts)
            : String(localized: "\(amount) s later", bundle: .texts)
    }

    /// The players offered for the play button: Music, then other installed players.
    static func playerChoices() -> [SettingChoice<String>] {
        // Music is the empty default.
        var choices = [SettingChoice("", String(localized: "Music", bundle: .texts))]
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

/// A toggle for each browser installed that can change video speed through Apple Events (MUS-11).
struct BrowserSpeedRow: View {
    /// Where the list is stored.
    let settings: SettingsStore
    /// The browsers installed, looked up once.
    @State private var browsers = BrowserSpeed.installedBrowsers()

    /// The explanation, then the toggles.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // What it does and what it needs.
            Text(
                "The speed button changes video in these browsers by running a line of JavaScript in their tabs. Each needs \"Allow JavaScript from Apple Events\" turned on (Safari: Develop menu; Chrome-based browsers: View → Developer), and macOS asks once to let BetterNotchOut control it.",
                bundle: .texts
            )
            // Small print.
            .font(.callout)
            // Dimmed.
            .foregroundStyle(.secondary)
            // Wraps.
            .fixedSize(horizontal: false, vertical: true)
            // One toggle per browser.
            ForEach(browsers, id: \.self) { bundleID in
                // On when listed.
                Toggle(isOn: binding(for: bundleID)) {
                    // The browser's name.
                    Text(Self.name(of: bundleID))
                }
            }
            // None installed.
            if browsers.isEmpty {
                // Say so.
                Text("No supported browser is installed.", bundle: .texts)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
        }
    }

    /// Whether a browser is in the list, as a binding.
    /// - Parameter bundleID: The browser.
    private func binding(for bundleID: String) -> Binding<Bool> {
        // Read and write the stored list.
        Binding(
            get: {
                // Listed.
                settings[NowPlayingSettings.browserSpeedApps].contains(bundleID)
            },
            set: { isOn in
                // The current list without it.
                var apps = settings[NowPlayingSettings.browserSpeedApps].filter { $0 != bundleID }
                // Added back when on.
                if isOn { apps.append(bundleID) }
                // Store it.
                settings[NowPlayingSettings.browserSpeedApps] = apps
            })
    }

    /// A browser's name from its bundle.
    /// - Parameter bundleID: The browser.
    static func name(of bundleID: String) -> String {
        // Its location.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        // Finder's name, without ".app".
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}
