// Foundation provides basic types.
import Foundation
// NotchKit provides SettingKey and SettingValue.
import NotchKit

/// When the closed island shows the track's title (MUS-01).
enum TrackInfoPolicy: String, CaseIterable, Sendable, SettingValue {
    /// Only the artwork and the bars.
    case never
    /// A short popup with the title whenever the track changes.
    case onChange
    /// The title beside the artwork all the time.
    case always
}

/// Where synced lyrics show (MUS-04).
enum LyricsPosition: String, CaseIterable, Sendable, SettingValue {
    /// No lyrics, and nothing is looked up.
    case off
    /// The current line in the player tab, in place of the artist.
    case player
    /// Also beside the artwork on the closed island.
    case pill
    /// Also in a strip under the notch on the closed island.
    case belowNotch
}

/// Where lyrics are looked up (MUS-04).
enum LyricsSource: String, CaseIterable, Sendable, SettingValue {
    /// LRCLIB only.
    case lrclib
    /// LRCLIB, then NetEase for songs LRCLIB doesn't have.
    case lrclibThenNetEase
    /// NetEase first (it has translations), then LRCLIB.
    case netEaseThenLrclib

    /// The providers to ask, in order.
    var providers: [LyricsProvider] {
        // By choice.
        switch self {
        // One.
        case .lrclib: [.lrclib]
        // LRCLIB first.
        case .lrclibThenNetEase: [.lrclib, .netEase]
        // NetEase first.
        case .netEaseThenLrclib: [.netEase, .lrclib]
        }
    }
}

/// What moves the bars beside the notch (MUS-07).
enum VisualizerStyle: String, CaseIterable, Sendable, SettingValue {
    /// Their own gentle rhythm, which needs no permission.
    case rhythm
    /// The Mac's audio, through a system audio tap (needs System Audio Recording).
    case live
}

/// Now Playing settings (MUS-01…06, MUS-10, MUS-13, MUS-15).
enum NowPlayingSettings {
    /// When the title shows on the closed island.
    static let trackInfo = SettingKey<TrackInfoPolicy>("nowPlaying.trackInfo", default: .onChange)
    /// Seconds after pausing before the island lets go of the activity; 0 keeps it until the app
    /// quits or something else plays.
    static let hideAfterPause = SettingKey<Double>("nowPlaying.hideAfterPause", default: 30)
    /// The choices offered for `hideAfterPause`.
    static let hideAfterPauseChoices: [Double] = [10, 30, 60, 300, 0]
    /// Show video playing in browsers, not just music and podcast apps.
    static let includeBrowsers = SettingKey<Bool>("nowPlaying.includeBrowsers", default: true)
    /// Bundle IDs whose playback is ignored, on top of call apps (MUS-15).
    static let ignoredApps = SettingKey<[String]>("nowPlaying.ignoredApps", default: [])
    /// What moves the bars (MUS-07).
    static let visualizer = SettingKey<VisualizerStyle>("nowPlaying.visualizer", default: .rhythm)
    /// Whether the YouTube Music desktop app's API server plugin is used for seeking and
    /// thumbs-up (MUS-09).
    static let youTubeMusicAPI = SettingKey<Bool>("nowPlaying.youTubeMusicAPI", default: false)
    /// The plugin's port.
    static let youTubeMusicPort = SettingKey<Int>(
        "nowPlaying.youTubeMusicPort", default: YouTubeMusicClient.defaultPort)
    /// Whether play, next and previous keys drive the app shown on the island (MUS-12).
    static let mediaKeys = SettingKey<Bool>("nowPlaying.mediaKeys", default: false)
    /// Browsers the speed control may change (MUS-11); each needs JavaScript from Apple Events.
    static let browserSpeedApps = SettingKey<[String]>("nowPlaying.browserSpeedApps", default: [])
    /// Sideways swipes over the closed island change track (BEH-07).
    static let swipeChangesTrack = SettingKey<Bool>("nowPlaying.swipeChangesTrack", default: true)
    /// Podcasts and audiobooks get 15-second skips instead of previous and next (MUS-10).
    static let spokenWordSkips = SettingKey<Bool>("nowPlaying.spokenWordSkips", default: true)
    /// Square artwork in the player instead of rounded corners (MUS-03).
    static let squareArtwork = SettingKey<Bool>("nowPlaying.squareArtwork", default: false)
    /// Tint the bars and the player's accents from the artwork (MUS-03).
    static let tintFromArtwork = SettingKey<Bool>("nowPlaying.tintFromArtwork", default: true)
    /// Where synced lyrics show; off by default because turning them on sends the song's title,
    /// artist, album and length to LRCLIB (MUS-04, PRD §11).
    static let lyrics = SettingKey<LyricsPosition>("nowPlaying.lyrics", default: .off)
    /// Seconds to shift lyrics by: positive shows each line earlier.
    static let lyricsOffset = SettingKey<Double>("nowPlaying.lyricsOffset", default: 0)
    /// The choices offered for `lyricsOffset`.
    static let lyricsOffsetChoices: [Double] = [-1, -0.5, -0.25, 0, 0.25, 0.5, 1]
    /// A floating lyrics line on the desktop (MUS-05); looks lyrics up like `lyrics`.
    static let desktopLyrics = SettingKey<Bool>("nowPlaying.desktopLyrics", default: false)
    /// Where lyrics are looked up.
    static let lyricsSource = SettingKey<LyricsSource>("nowPlaying.lyricsSource", default: .lrclib)
    /// Whether translations show under the lyrics on the desktop, where the provider has them.
    static let lyricsTranslations = SettingKey<Bool>("nowPlaying.lyricsTranslations", default: false)
    /// A small player floating above other windows (MUS-06).
    static let floatingPlayer = SettingKey<Bool>("nowPlaying.floatingPlayer", default: false)
    /// The app the play button opens when nothing is playing (MUS-13); empty means Music.
    static let defaultPlayer = SettingKey<String>("nowPlaying.defaultPlayer", default: "")
}

/// Which apps count as what, by bundle ID.
enum MediaApps {
    /// Call and meeting apps: their audio never takes over Now Playing (MUS-15).
    static let calls: Set<String> = [
        // FaceTime.
        "com.apple.FaceTime",
        // Zoom.
        "us.zoom.xos",
        // Microsoft Teams (new and classic).
        "com.microsoft.teams2", "com.microsoft.teams",
        // Webex.
        "Cisco-Systems.Spark", "com.webex.meetingmanager",
        // Slack huddles.
        "com.tinyspeck.slackmacgap",
        // Discord.
        "com.hnc.Discord",
        // Skype.
        "com.skype.skype",
        // WhatsApp.
        "net.whatsapp.WhatsApp", "desktop.WhatsApp",
        // Telegram.
        "ru.keepcoder.Telegram",
    ]

    /// Web browsers, so their video can be left out when the user wants.
    static let browsers: Set<String> = [
        // Safari and its web content processes.
        "com.apple.Safari", "com.apple.WebKit.GPU",
        // Chrome.
        "com.google.Chrome",
        // Brave.
        "com.brave.Browser",
        // Edge.
        "com.microsoft.edgemac",
        // Firefox.
        "org.mozilla.firefox",
        // Arc.
        "company.thebrowser.Browser",
        // Opera.
        "com.operasoftware.Opera",
        // Vivaldi.
        "com.vivaldi.Vivaldi",
        // Orion.
        "com.kagi.kagimacOS",
        // Zen.
        "app.zen-browser.zen",
    ]

    /// Podcast and audiobook apps, which get 15-second skips (MUS-10).
    static let spokenWord: Set<String> = [
        // Apple Podcasts.
        "com.apple.podcasts",
        // Apple Books.
        "com.apple.iBooksX",
        // Audible.
        "com.audible.iphone",
        // Pocket Casts.
        "au.com.shiftyjelly.PocketCasts",
        // Overcast.
        "fm.overcast.overcast",
        // Castro.
        "co.supertop.Castro-2",
    ]

    /// Players offered as the default app (MUS-13), by bundle ID.
    static let players: [String] = [
        // Apple Music.
        "com.apple.Music",
        // Spotify.
        "com.spotify.client",
        // Apple Podcasts.
        "com.apple.podcasts",
        // TIDAL.
        "com.tidal.desktop",
        // Deezer.
        "com.deezer.deezer-desktop",
        // YouTube Music's desktop app.
        "com.github.th-ch.youtube-music",
    ]
}
