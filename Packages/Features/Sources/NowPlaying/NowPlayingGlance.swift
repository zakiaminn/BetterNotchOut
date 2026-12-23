// AppKit provides the cover's NSImage.
import AppKit
// NotchKit provides what widgets can show.
import NotchKit

extension NowPlayingModel {
    /// The longest side of the cover on a whole screen, in pixels.
    private static let largeArtworkPixels = 1400

    /// What's playing, for the lock screen and the desktop widgets; nil when nothing is.
    /// - Parameter lyricsOffset: How far the words run ahead, in seconds.
    func glance(lyricsOffset: TimeInterval) -> MusicGlance? {
        // Something, playing or paused.
        guard hasItem else { return nil }
        // Its parts.
        return MusicGlance(
            title: displayTitle, subtitle: displaySubtitle, artwork: artwork,
            largeArtwork: { [weak self] in self?.largeArtwork() }, accent: accent, isPlaying: isPlaying,
            duration: fullDuration,
            lyrics: lyrics.map { GlanceLyric(time: $0.time, text: $0.text, translation: $0.translation) },
            position: { [weak self] in self?.position(at: $0) },
            lyricIndex: { [weak self] in self?.lyricIndex(at: $0, offset: lyricsOffset) },
            lyricDates: { [weak self] in self?.lyricDates(from: $0, offset: lyricsOffset) ?? [] },
            control: { [weak self] control in
                // The same buttons as in the notch.
                switch control {
                // Pause or go on.
                case .playPause: self?.send(.togglePlayPause)
                // Forward.
                case .next: self?.send(.nextTrack)
                // Back.
                case .previous: self?.send(.previousTrack)
                }
            })
    }

    /// The cover as large as the player sent it, up to a whole screen.
    private func largeArtwork() -> NSImage? {
        // Decoded when it's asked for; only the small one is kept decoded.
        guard let artworkData, let image = Self.downsample(artworkData, maxPixels: Self.largeArtworkPixels) else {
            // The small one is better than none.
            return artwork
        }
        // At its own size.
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
