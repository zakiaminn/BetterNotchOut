// AppKit provides NSImage, NSRunningApplication and NSWorkspace.
import AppKit
// ImageIO downsamples artwork without decoding it at full size.
import ImageIO
// NotchUI provides RGBAColor.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the Now Playing types.
import SystemBridge

/// The app that's playing, as shown in the player.
struct PlayerApp: Equatable {
    /// Its bundle ID, when known.
    let bundleID: String?
    /// Its name.
    let name: String
    /// Its icon.
    let icon: NSImage?
}

/// What changed when a state arrived, so the feature knows whether to pop up or hide.
enum NowPlayingChange: Equatable {
    /// Nothing worth reacting to (a position update, the same state again).
    case none
    /// A different item started (or the first one since launch).
    case newItem
    /// The same item started or stopped playing.
    case playback
    /// Nothing is loaded any more, or the app is one we ignore.
    case cleared
}

/// What the Now Playing views show (MUS-01…03). Updated by the feature from the adapter.
@MainActor
@Observable
final class NowPlayingModel {
    /// The item's details; nil when nothing is loaded.
    private(set) var info: NowPlayingInfo?
    /// Whether it's playing.
    private(set) var isPlaying = false
    /// The artwork, downsampled for display.
    private(set) var artwork: NSImage?
    /// A color taken from the artwork, brightened to read on black; nil without artwork.
    private(set) var accent: RGBAColor?
    /// The playing app.
    private(set) var app: PlayerApp?
    /// Whether it's a podcast or audiobook, which skip by 15 seconds (MUS-10).
    private(set) var isSpokenWord = false
    /// The item's length as first reported, for looking it up: Spotify reports a song's full length
    /// and, with crossfade, a shorter one moments later.
    private(set) var fullDuration: TimeInterval?
    /// Synced lyrics for the item, sorted by time; empty when there are none or they're off.
    private(set) var lyrics: [LyricLine] = []
    /// The playback speed as far as we know: the app's own while it plays, or the one last set in a
    /// browser (browsers report 1× whatever the page does).
    private(set) var speed: Double = 1
    /// The song's thumbs-up state in YouTube Music, when its API is on and answered (MUS-09).
    private(set) var youTubeMusicLike: YouTubeMusicLike?
    /// The Spotify song's URI and whether it's saved, when signed in and Spotify plays (MUS-08).
    private(set) var spotify: SpotifyTrackState?
    /// The playlists the song can go in, with whether each holds it; nil until asked.
    private(set) var spotifyPlaylists: [SpotifyPlaylistRow]?
    /// Browsers the user let BetterNotchOut change speed in (MUS-11); the feature keeps it current.
    var browserSpeedApps: Set<String> = []
    /// Why Now Playing can't work on this Mac, or nil when it can.
    var unavailableReason: String?
    /// When the info was last applied; the views compute the position from it.
    private(set) var updatedAt = Date()

    /// Sends a command to the playing app; the feature sets it.
    @ObservationIgnored var send: @MainActor (NowPlayingCommand) -> Void = { _ in }
    /// Opens the default player when nothing is playing; the feature sets it.
    @ObservationIgnored var openPlayer: @MainActor () -> Void = {}
    /// Gives the YouTube Music song a thumbs-up, or takes it back; the feature sets it.
    @ObservationIgnored var toggleLike: @MainActor () -> Void = {}
    /// Saves the Spotify song to the library, or removes it; the feature sets it.
    @ObservationIgnored var toggleSpotifySave: @MainActor () -> Void = {}
    /// Reads the user's Spotify playlists for the song; the feature sets it.
    @ObservationIgnored var loadSpotifyPlaylists: @MainActor () -> Void = {}
    /// Adds the Spotify song to a playlist, by ID; the feature sets it.
    @ObservationIgnored var addToSpotifyPlaylist: @MainActor (String) -> Void = { _ in }
    /// Changes the playback speed; the feature sets it.
    @ObservationIgnored var changeSpeed: @MainActor (Double) -> Void = { _ in }
    /// The artwork currently decoded, so unchanged artwork isn't decoded again.
    @ObservationIgnored private var artworkID: String?
    /// The cover as it came, for showing it on a whole screen; it's only decoded when that happens.
    @ObservationIgnored private(set) var artworkData: Data?
    /// The process the app info was resolved for.
    @ObservationIgnored private var resolvedProcessID: Int32?

    /// Whether there's an item to show.
    var hasItem: Bool {
        // Any details at all.
        info != nil
    }

    /// The title, or the app's name when the item has none.
    var displayTitle: String {
        // The item's own title first.
        if let title = info?.title, !title.isEmpty { return title }
        // Then the app.
        return app?.name ?? ""
    }

    /// "Artist — Album", leaving out what's missing.
    var displaySubtitle: String {
        // The non-empty parts.
        let parts = [info?.artist ?? "", info?.album ?? ""].filter { !$0.isEmpty }
        // Joined with a dash.
        return parts.joined(separator: " — ")
    }

    /// The song as the lyrics service knows it, or nil when it shouldn't be looked up: no title or
    /// artist, a podcast or audiobook, an advert, or anything playing in a browser (a video's
    /// title is browsing history, so it never leaves the Mac).
    var lyricsQuery: LyricsQuery? {
        // Needs an item.
        guard let info, !info.isAdvertisement else { return nil }
        // Needs a title and an artist.
        guard !info.title.isEmpty, !info.artist.isEmpty else { return nil }
        // Not spoken word, whatever the skip setting says.
        guard !Self.isSpokenWord(bundleID: app?.bundleID, mediaType: info.mediaType) else { return nil }
        // Not a browser, known or not.
        if let bundleID = app?.bundleID, Self.isBrowser(bundleID) { return nil }
        // The song.
        return LyricsQuery(
            title: info.title, artist: info.artist, album: info.album,
            duration: fullDuration.flatMap { $0 > 0 ? Int($0.rounded()) : nil })
    }

    /// Stores lyrics if they're still for the item playing.
    /// - Parameters:
    ///   - lines: The lines.
    ///   - query: The song they were looked up for.
    /// - Returns: Whether they were stored.
    @discardableResult
    func setLyrics(_ lines: [LyricLine], for query: LyricsQuery) -> Bool {
        // A different song by now: drop them.
        guard query == lyricsQuery else { return false }
        // Store.
        lyrics = lines
        // Stored.
        return true
    }

    /// Forgets the lyrics.
    func clearLyrics() {
        // None.
        lyrics = []
    }

    /// The lyric line showing at `date`, or nil before the first line or without lyrics.
    /// - Parameters:
    ///   - date: The moment.
    ///   - offset: Seconds to show lines early (negative: late).
    func lyricIndex(at date: Date, offset: TimeInterval) -> Int? {
        // Needs lines and a position.
        guard !lyrics.isEmpty, let position = position(at: date) else { return nil }
        // A hundredth of a second of slack, so a redraw scheduled for a line's start finds it.
        return LyricsParser.index(at: position + offset + 0.01, in: lyrics)
    }

    /// When each upcoming lyric line starts, from `date`, so a view redraws only when the line
    /// changes; empty while paused.
    /// - Parameters:
    ///   - date: Now.
    ///   - offset: Seconds to show lines early (negative: late).
    func lyricDates(from date: Date, offset: TimeInterval) -> [Date] {
        // Only while playing, with lines and a position.
        guard isPlaying, !lyrics.isEmpty, let position = position(at: date) else { return [] }
        // The speed; stopped or reversed means no schedule.
        let rate = info?.playbackRate ?? 1
        // Nothing moves.
        guard rate > 0 else { return [] }
        // Each line still to come, as a date.
        return lyrics.compactMap { line in
            // Seconds of song until the line shows.
            let ahead = line.time - offset - position
            // Already showing or past.
            guard ahead > 0 else { return nil }
            // In wall-clock time.
            return date.addingTimeInterval(ahead / rate)
        }
    }

    /// The position at `date`.
    /// - Parameter date: The moment.
    func position(at date: Date) -> TimeInterval? {
        // Worked out from the last report.
        info?.position(at: date, isPlaying: isPlaying)
    }

    /// Applies a state from the adapter.
    /// - Parameters:
    ///   - state: The state.
    ///   - ignored: Whether the app is one the user doesn't want shown (calls, browsers, a list).
    ///   - spokenWordSkips: Whether podcasts and audiobooks get 15-second skips.
    /// - Returns: What changed.
    @discardableResult
    func apply(_ state: NowPlayingState, ignored: Bool, spokenWordSkips: Bool) -> NowPlayingChange {
        // Ignored apps and empty states clear everything.
        guard !ignored, let newInfo = state.info else {
            // Already clear: nothing changed.
            guard hasItem else { return .none }
            // Forget the item.
            clear()
            // Report it.
            return .cleared
        }
        // Spotify may shorten a song's length right after it starts; that's still the same song.
        let trim = state.bundleID == Self.spotifyBundleID ? Self.spotifyTrim : 0
        // Compared with the last report.
        let isNewItem = info.map { !$0.isSameItem(as: newInfo, trim: trim) } ?? true
        // Lookups use the length a song starts with, which is its full one.
        if isNewItem { fullDuration = newInfo.duration }
        // Whether playback started or stopped.
        let playbackChanged = state.isPlaying != isPlaying
        // A new item's lyrics are looked up afresh.
        if isNewItem { lyrics = [] }
        // Store the details.
        info = newInfo
        // Store the playing flag.
        isPlaying = state.isPlaying
        // Restart the position clock.
        updatedAt = Date()
        // New artwork bytes replace the old ones.
        if let data = state.artwork {
            // Decode once per artwork.
            updateArtwork(data: data, id: newInfo.artworkID)
        } else if newInfo.artworkID == nil && isNewItem {
            // A new item without artwork: drop the old picture.
            clearArtwork()
        }
        // Look the app up when it changed.
        resolveApp(processID: state.processID, bundleID: state.parentBundleID ?? state.bundleID)
        // Podcasts and audiobooks, by app or media type.
        isSpokenWord = spokenWordSkips && Self.isSpokenWord(bundleID: app?.bundleID, mediaType: newInfo.mediaType)
        // A new song's rating is asked for again.
        if isNewItem { youTubeMusicLike = nil }
        // A new song's Spotify details are asked for again.
        if isNewItem { clearSpotify() }
        // A browser's page keeps its own speed, so a new item there starts at 1×.
        if isPlayingInBrowser {
            // Only a new page or video resets it.
            if isNewItem { speed = 1 }
        } else if let rate = newInfo.playbackRate, rate > 0 {
            // Native apps report their speed while playing.
            speed = rate
        } else if isNewItem {
            // Unknown for a new item that isn't playing.
            speed = 1
        }
        // Report the most important change.
        if isNewItem { return .newItem }
        // Then playback.
        return playbackChanged ? .playback : .none
    }

    /// Forgets the item, the artwork and the app.
    func clear() {
        // No details.
        info = nil
        // Not playing.
        isPlaying = false
        // No artwork.
        clearArtwork()
        // No app.
        app = nil
        // Look it up again next time.
        resolvedProcessID = nil
        // Not spoken word.
        isSpokenWord = false
        // No lyrics.
        lyrics = []
        // No length.
        fullDuration = nil
        // Normal speed.
        speed = 1
        // No rating.
        youTubeMusicLike = nil
        // No Spotify details.
        clearSpotify()
    }

    /// Whether Spotify is playing.
    var isSpotify: Bool {
        // By bundle ID.
        app?.bundleID == Self.spotifyBundleID
    }

    /// Whether Spotify plays a song whose details are still missing.
    var needsSpotifyLookup: Bool {
        // Playing there, without details.
        isSpotify && isPlaying && spotify == nil
    }

    /// Spotify's bundle ID.
    static let spotifyBundleID = "com.spotify.client"
    /// The most Spotify shortens a song's reported length by: its longest crossfade, 12 seconds,
    /// plus rounding.
    nonisolated static let spotifyTrim: TimeInterval = 13

    /// Records the Spotify song's details.
    /// - Parameter state: Its URI and saved state, or nil.
    func noteSpotify(_ state: SpotifyTrackState?) {
        // A different song: its playlists are read again.
        if state?.uri != spotify?.uri { spotifyPlaylists = nil }
        // Keep it.
        spotify = state
    }

    /// Forgets the Spotify details.
    func clearSpotify() {
        // No song.
        spotify = nil
        // No playlists.
        spotifyPlaylists = nil
    }

    /// Records the playlists the song can go in.
    /// - Parameter rows: The playlists, or nil while unknown.
    func noteSpotifyPlaylists(_ rows: [SpotifyPlaylistRow]?) {
        // Keep them.
        spotifyPlaylists = rows
    }

    /// Updates one playlist's row.
    /// - Parameters:
    ///   - id: The playlist.
    ///   - change: What to change.
    func updateSpotifyPlaylist(_ id: String, _ change: (inout SpotifyPlaylistRow) -> Void) {
        // Its row.
        guard var rows = spotifyPlaylists, let index = rows.firstIndex(where: { $0.id == id }) else { return }
        // Changed.
        change(&rows[index])
        // Shown.
        spotifyPlaylists = rows
    }

    /// Whether the YouTube Music desktop app is playing.
    var isYouTubeMusic: Bool {
        // By bundle ID.
        app?.bundleID == YouTubeMusicClient.bundleID
    }

    /// Records the song's rating from YouTube Music.
    /// - Parameter like: The rating, or nil when unknown.
    func noteYouTubeMusicLike(_ like: YouTubeMusicLike?) {
        // Keep it.
        youTubeMusicLike = like
    }

    /// Whether the item plays in a web browser.
    var isPlayingInBrowser: Bool {
        // By the app's bundle ID.
        app?.bundleID.map(Self.isBrowser) ?? false
    }

    /// Whether the speed control applies: any app but a browser, and browsers the user opted in.
    var canChangeSpeed: Bool {
        // Only with an item.
        guard hasItem else { return false }
        // Browsers need the user's go-ahead, and a way to run JavaScript.
        if isPlayingInBrowser {
            // Opted in and supported.
            return app?.bundleID.map { browserSpeedApps.contains($0) && BrowserSpeed.supported[$0] != nil } ?? false
        }
        // Native apps take MediaRemote's speed command.
        return true
    }

    /// Records a speed set in a browser, which won't report it back.
    /// - Parameter rate: The speed the page now plays at.
    func noteBrowserSpeed(_ rate: Double) {
        // Remember it.
        speed = rate
    }

    /// Whether an app's playback should be left out (MUS-15 and the user's choices).
    /// - Parameters:
    ///   - bundleIDs: The app's bundle ID and its parent's.
    ///   - includeBrowsers: Whether browser video counts.
    ///   - ignoredApps: The user's own list.
    static func isIgnored(bundleIDs: [String?], includeBrowsers: Bool, ignoredApps: [String]) -> Bool {
        // The known IDs.
        let ids = bundleIDs.compactMap { $0 }
        // Calls never take over.
        if ids.contains(where: MediaApps.calls.contains) { return true }
        // Browsers only when wanted.
        if !includeBrowsers && ids.contains(where: isBrowser) { return true }
        // The user's list.
        return ids.contains(where: ignoredApps.contains)
    }

    /// Whether an app is a web browser: one we know, a helper of one ("com.google.Chrome.helper"),
    /// or any app that opens web links. The last catches browsers missing from the list, so their
    /// playback (browsing history) is never sent for lyrics.
    /// - Parameter bundleID: The app's bundle ID.
    static func isBrowser(_ bundleID: String) -> Bool {
        // Known browsers.
        if MediaApps.browsers.contains(bundleID) { return true }
        // Their helper processes.
        if MediaApps.browsers.contains(where: { bundleID.hasPrefix($0 + ".") }) { return true }
        // Anything that opens https links.
        return webLinkHandlers.contains(bundleID)
    }

    /// Bundle IDs of the apps that can open https links, looked up once per launch.
    static let webLinkHandlers: Set<String> = {
        // Any https address will do.
        guard let url = URL(string: "https://example.com") else { return [] }
        // The apps Launch Services offers for it.
        let apps = NSWorkspace.shared.urlsForApplications(toOpen: url)
        // Their bundle IDs.
        return Set(apps.compactMap { Bundle(url: $0)?.bundleIdentifier })
    }()

    /// Whether an item is a podcast or audiobook.
    /// - Parameters:
    ///   - bundleID: The playing app.
    ///   - mediaType: MediaRemote's media type, if given.
    static func isSpokenWord(bundleID: String?, mediaType: String?) -> Bool {
        // Known podcast and audiobook apps.
        if let bundleID, MediaApps.spokenWord.contains(bundleID) { return true }
        // Or a media type that says so.
        let type = mediaType?.lowercased() ?? ""
        // Podcasts and audiobooks.
        return type.contains("podcast") || type.contains("audiobook")
    }

    /// Decodes new artwork, downsampled, and takes its accent color.
    /// - Parameters:
    ///   - data: The image bytes.
    ///   - id: Its identity.
    private func updateArtwork(data: Data, id: String?) {
        // Same artwork as before: keep it.
        if let id, id == artworkID, artwork != nil { return }
        // Remember which artwork this is.
        artworkID = id
        // Downsample to at most 192 px (the player shows it at up to 96 pt on Retina).
        guard let image = Self.downsample(data, maxPixels: 192) else {
            // Undecodable: no artwork.
            clearArtwork()
            // Done.
            return
        }
        // Wrap for SwiftUI at half the pixel size, so it's sharp on Retina.
        artwork = NSImage(cgImage: image, size: NSSize(width: image.width / 2, height: image.height / 2))
        // Its color.
        accent = Self.accentColor(of: image)
        // The original, still packed.
        artworkData = data
    }

    /// Forgets the artwork and its color.
    private func clearArtwork() {
        // No picture.
        artwork = nil
        // No color.
        accent = nil
        // No original.
        artworkData = nil
        // No identity.
        artworkID = nil
    }

    /// Finds the playing app's name and icon.
    /// - Parameters:
    ///   - processID: The process MediaRemote named.
    ///   - bundleID: The bundle ID MediaRemote named (the parent's first).
    private func resolveApp(processID: Int32?, bundleID: String?) {
        // Already resolved for this process.
        if let processID, processID == resolvedProcessID, app != nil { return }
        // Remember the process.
        resolvedProcessID = processID
        // The running app, if the process is one.
        let running = processID.flatMap { NSRunningApplication(processIdentifier: $0) }
        // The bundle ID: MediaRemote's, or the process's own.
        let id = bundleID ?? running?.bundleIdentifier
        // The app's location, for its name and icon.
        let url = running?.bundleURL ?? id.flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
        // The name: the running app's, the bundle's, or the ID.
        let name =
            running?.localizedName ?? url.map { FileManager.default.displayName(atPath: $0.path) }
            ?? id ?? ""
        // The icon.
        let icon = running?.icon ?? url.map { NSWorkspace.shared.icon(forFile: $0.path) }
        // Store it.
        app = PlayerApp(bundleID: id, name: name.replacingOccurrences(of: ".app", with: ""), icon: icon)
    }

    /// Decodes an image at no more than `maxPixels` on its longer side.
    /// - Parameters:
    ///   - data: The encoded bytes.
    ///   - maxPixels: The longest side wanted.
    static func downsample(_ data: Data, maxPixels: Int) -> CGImage? {
        // Don't cache the full-size decode.
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        // Open the bytes.
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        // A thumbnail at the wanted size, rotated upright, decoded now.
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary
        // Make it.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// The image's average color, made bright enough to read on the black island.
    /// - Parameter image: The artwork.
    static func accentColor(of image: CGImage) -> RGBAColor? {
        // One RGBA pixel.
        var pixel: [UInt8] = [0, 0, 0, 0]
        // Draw the whole image into it; Core Graphics averages while scaling.
        let drawn = pixel.withUnsafeMutableBytes { buffer -> Bool in
            // A 1×1 sRGB bitmap over the pixel.
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            // Smooth scaling averages the pixels.
            context.interpolationQuality = .medium
            // Draw.
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            // Done.
            return true
        }
        // No context, no color.
        guard drawn else { return nil }
        // The average as a color.
        let average = NSColor(
            srgbRed: CGFloat(pixel[0]) / 255, green: CGFloat(pixel[1]) / 255, blue: CGFloat(pixel[2]) / 255, alpha: 1)
        // Its hue, saturation and brightness.
        var hue: CGFloat = 0
        // Saturation.
        var saturation: CGFloat = 0
        // Brightness.
        var brightness: CGFloat = 0
        // Split it up.
        average.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: nil)
        // Bright enough for black, a little more vivid, never neon.
        let adjusted = NSColor(
            hue: hue, saturation: min(saturation * 1.2, 0.85), brightness: max(brightness, 0.75), alpha: 1)
        // Back to sRGB components.
        guard let rgb = adjusted.usingColorSpace(.sRGB) else { return nil }
        // As the island's color type.
        return RGBAColor(
            red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    }
}

/// The playing Spotify song's details (MUS-08).
struct SpotifyTrackState: Equatable, Sendable {
    /// Its URI.
    let uri: String
    /// Whether it's saved in the library; nil when Spotify didn't say.
    var isSaved: Bool?
}

/// One playlist in the "Add to playlist" list.
struct SpotifyPlaylistRow: Equatable, Identifiable, Sendable {
    /// The playlist.
    let playlist: SpotifyPlaylist
    /// Whether it holds the song; nil while unknown or too long to check.
    var contains: Bool?
    /// Whether it's still being checked.
    var isChecking = true
    /// Whether the song is being added.
    var isAdding = false
    /// Whether a click adds the song: checked, and not found there. A playlist too long to check
    /// can still be added to.
    var canAdd: Bool { !isChecking && !isAdding && contains != true }
    /// The playlist ID.
    var id: String { playlist.id }
}
