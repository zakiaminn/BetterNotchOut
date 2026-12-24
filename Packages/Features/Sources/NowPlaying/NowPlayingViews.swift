// AppKit provides NSColor.
import AppKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI
// SystemBridge provides the commands.
import SystemBridge

/// The artwork, or the app's icon, or a note symbol, clipped to a rounded square.
struct ArtworkView: View {
    /// The shared state.
    let model: NowPlayingModel
    /// The side length in points.
    let size: CGFloat
    /// Square corners instead of rounded ones (MUS-03).
    var square = false

    /// The picture.
    var body: some View {
        // The best picture available.
        Group {
            // Artwork first.
            if let artwork = model.artwork {
                // Fill the square.
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else if let icon = model.app?.icon {
                // Then the app's icon, which has its own shape.
                Image(nsImage: icon).resizable().aspectRatio(contentMode: .fit)
            } else {
                // Then a note on a faint tile.
                Image(systemName: "music.note")
                    // A size that suits the tile.
                    .font(.system(size: size * 0.45, weight: .semibold))
                    // Dimmed.
                    .foregroundStyle(.white.opacity(0.7))
                    // Centered on the tile.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // The tile.
                    .background(.white.opacity(0.12))
            }
        }
        // The square.
        .frame(width: size, height: size)
        // Rounded unless square was asked for.
        .clipShape(RoundedRectangle(cornerRadius: square ? 2 : size * 0.22, style: .continuous))
        // Decorative: the title says what's playing.
        .accessibilityHidden(true)
    }
}

/// The bars in the artwork's color (or white in monochrome).
struct NowPlayingBars: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Whether to tint from the artwork.
    let tinted: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The bars.
    var body: some View {
        // Animated while playing.
        EqualizerBars(isAnimating: model.isPlaying, color: color)
            // Decorative.
            .accessibilityHidden(true)
    }

    /// The bars' color.
    private var color: NSColor {
        // White in monochrome, without tinting, or without artwork.
        guard tinted, !theme.monochrome, let accent = model.accent else { return .white }
        // The artwork's color.
        return NSColor(
            srgbRed: CGFloat(accent.red), green: CGFloat(accent.green), blue: CGFloat(accent.blue), alpha: 1)
    }
}

/// The lyric line showing now (MUS-04), or `fallback` before the first line and for songs without
/// lyrics. Redraws only when a line starts, on a schedule built from the line times, so lyrics cost
/// one redraw per line rather than a timer.
struct LyricLineText: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Seconds to show lines early (negative: late).
    let offset: TimeInterval
    /// What to show when no line is.
    let fallback: String
    /// The font.
    let font: Font
    /// The lyric's color.
    let color: Color
    /// The fallback's color.
    let fallbackColor: Color
    /// The translation's font, to show it under the line; nil leaves translations out.
    var translationFont: Font?

    /// The line, redrawn as each one starts.
    var body: some View {
        // Now, then every upcoming line start; just now while paused.
        let now = Date()
        // Each redraw shows the line at that moment.
        TimelineView(.explicit([now] + model.lyricDates(from: now, offset: offset))) { context in
            // The line showing.
            let index = model.lyricIndex(at: context.date, offset: offset)
            // Its words.
            let line = index.map { model.lyrics[$0].text }
            // Its translation, when wanted and there is one.
            let translation = translationFont == nil ? nil : index.flatMap { model.lyrics[$0].translation }
            // A gap between lines shows a note; no line shows the fallback.
            let text = line.map { $0.isEmpty ? "♪" : $0 } ?? fallback
            // The line, with its translation under it.
            VStack(spacing: 2) {
                // The words.
                lineText(text, isLyric: line != nil)
                // The translation.
                if let translation, let translationFont, !translation.isEmpty {
                    // Smaller and dimmer.
                    Text(translation)
                        // The given font.
                        .font(translationFont)
                        // Dimmer than the line.
                        .foregroundStyle(color.opacity(0.75))
                        // One line.
                        .lineLimit(1)
                        // Cut at the end.
                        .truncationMode(.tail)
                }
            }
            // Cross-fade the translation too.
            .animation(.easeOut(duration: 0.2), value: translation)
        }
    }

    /// One line of words, cut off at the end.
    /// - Parameters:
    ///   - text: The words.
    ///   - isLyric: A lyric (its color) rather than the fallback (dimmer).
    private func lineText(_ text: String, isLyric: Bool) -> some View {
        // One line, cut off at the end.
        Text(text)
            // The given font.
            .font(font)
            // Lyrics in their color, the fallback in its own.
            .foregroundStyle(isLyric ? color : fallbackColor)
            // One line.
            .lineLimit(1)
            // Cut at the end.
            .truncationMode(.tail)
            // Cross-fade from line to line.
            .contentTransition(.opacity)
            // Over a short fade.
            .animation(.easeOut(duration: 0.2), value: text)
    }
}

/// The current lyric in a strip under the notch on the closed island (MUS-04 "below notch").
struct NowPlayingLyricStrip: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Seconds to show lines early.
    let offset: TimeInterval
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One centered line.
    var body: some View {
        // Redrawn as each line starts; the title stands in before the first line.
        LyricLineText(
            model: model, offset: offset, fallback: model.displayTitle, font: theme.font(.pill),
            color: theme.primary, fallbackColor: theme.secondary
        )
        // Clear of the rounded corners.
        .padding(.horizontal, 14)
        // Centered, a little above the bottom edge.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Off the bottom edge.
        .padding(.bottom, 3)
        // Read as one line.
        .accessibilityElement(children: .combine)
    }
}

/// The left wing of the closed island: artwork, then the title or the current lyric when the user
/// wants text beside it.
struct NowPlayingLeadingWing: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Whether the title shows beside the artwork.
    let showsTitle: Bool
    /// Whether the current lyric shows beside the artwork (the title stands in between lines).
    var showsLyrics = false
    /// Seconds to show lines early.
    var lyricsOffset: TimeInterval = 0
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Artwork, then the text.
    var body: some View {
        // Side by side.
        HStack(spacing: 6) {
            // The artwork, small.
            ArtworkView(model: model, size: 20 * theme.layoutScale)
            // The current lyric, or the title.
            if showsLyrics {
                // Redrawn as each line starts.
                LyricLineText(
                    model: model, offset: lyricsOffset, fallback: model.displayTitle, font: theme.font(.pill),
                    color: theme.primary, fallbackColor: theme.secondary)
                // Push everything left.
                Spacer(minLength: 0)
            } else if showsTitle {
                // One line, cut off at the end.
                Text(model.displayTitle)
                    // Pill text.
                    .font(theme.font(.pill))
                    // White.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                    // Fade out rather than leaving a hard edge.
                    .truncationMode(.tail)
                // Push everything left.
                Spacer(minLength: 0)
            }
        }
        // A little air from the rounded edge.
        .padding(.leading, showsTitle || showsLyrics ? 10 : 0)
        // Fill the wing.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // One element for VoiceOver.
        .accessibilityElement(children: .ignore)
        // What's playing.
        .accessibilityLabel(Text("Now playing: \(model.displayTitle)", bundle: .texts))
    }
}

/// The right wing of the closed island: the bars.
struct NowPlayingTrailingWing: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Whether to tint from the artwork.
    let tinted: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The bars, small, near the outer edge: centered in the narrow wing, and level with the
    /// artwork on the other side when the wing is wide for a title or lyrics.
    var body: some View {
        // The bars.
        NowPlayingBars(model: model, tinted: tinted)
            // Small.
            .frame(width: 16 * theme.layoutScale, height: 13 * theme.layoutScale)
            // Toward the outer edge.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            // The same inset as the title on the other side (centers them in the narrow wing).
            .padding(.trailing, 10)
    }
}

/// One wing when another activity shares the island: the artwork alone.
struct NowPlayingMinimal: View {
    /// The shared state.
    let model: NowPlayingModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The artwork, centered.
    var body: some View {
        // Small artwork.
        ArtworkView(model: model, size: 18 * theme.layoutScale)
            // Centered.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // One element for VoiceOver.
            .accessibilityElement(children: .ignore)
            // What's playing.
            .accessibilityLabel(Text("Now playing: \(model.displayTitle)", bundle: .texts))
    }
}

/// A round transport button: previous, play/pause, next, skips, shuffle, repeat.
/// The playback speed, stepping 1×, 1.25×, 1.5×, 1.75×, 2× and back on each click (MUS-11).
struct SpeedButton: View {
    /// The shared state.
    let model: NowPlayingModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// "1.5×", as a button.
    var body: some View {
        // The next speed after the current one.
        Button {
            // Step on.
            model.changeSpeed(Self.next(after: model.speed))
        } label: {
            // The current speed.
            Text(Self.label(model.speed))
                // Small digits that don't jiggle.
                .font(theme.font(.caption).monospacedDigit().weight(.semibold))
                // A generous hit area.
                .frame(minWidth: 34, minHeight: 26)
                // The whole area is clickable.
                .contentShape(Rectangle())
        }
        // No bezel.
        .buttonStyle(.plain)
        // Accent when not at normal speed.
        .foregroundStyle(abs(model.speed - 1) > 0.01 ? theme.accent : theme.primary)
        // What VoiceOver reads.
        .accessibilityLabel(Text("Playback speed", bundle: .texts))
        // And the current value.
        .accessibilityValue(Text(Self.label(model.speed)))
        // The tooltip.
        .help(Text("Playback speed", bundle: .texts))
    }

    /// The speed after `speed` in the cycle, back to 1× after 2×.
    /// - Parameter speed: The current speed.
    static func next(after speed: Double) -> Double {
        // The first offered speed above this one, or 1× again.
        BrowserSpeed.speeds.first { $0 > speed + 0.01 } ?? 1
    }

    /// "1×", "1.25×", "1.5×".
    /// - Parameter speed: The speed.
    static func label(_ speed: Double) -> String {
        // Up to two decimals, no trailing zeros.
        speed.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }
}

struct TransportButton: View {
    /// The SF Symbol.
    let systemImage: String
    /// What VoiceOver reads and the tooltip shows.
    let label: String
    /// The symbol's size.
    var size: CGFloat = 15
    /// Whether it's switched on (shuffle, repeat).
    var isActive = false
    /// What it does.
    let action: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The button.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // The symbol.
            Image(systemName: systemImage)
                // Its size.
                .font(.system(size: size, weight: .semibold))
                // A generous hit area.
                .frame(width: size + 14, height: size + 14)
                // The whole square is clickable.
                .contentShape(Rectangle())
        }
        // No bezel.
        .buttonStyle(.plain)
        // Accent when on, white otherwise.
        .foregroundStyle(isActive ? theme.accent : theme.primary)
        // Tooltip.
        .help(label)
        // VoiceOver.
        .accessibilityLabel(Text(label))
    }
}

/// Previous, play/pause and next, or 15-second skips for podcasts (MUS-10).
struct TransportControls: View {
    /// The shared state.
    let model: NowPlayingModel
    /// The play/pause symbol's size; the others are smaller.
    var size: CGFloat = 18

    /// The three buttons.
    var body: some View {
        // Side by side.
        HStack(spacing: 4) {
            // Back.
            if model.isSpokenWord {
                // 15 seconds back.
                TransportButton(
                    systemImage: "gobackward.15", label: String(localized: "Back 15 Seconds", bundle: .texts),
                    size: size * 0.8
                ) { model.send(.skipBackward) }
            } else {
                // Previous track.
                TransportButton(
                    systemImage: "backward.fill", label: String(localized: "Previous", bundle: .texts),
                    size: size * 0.8
                ) { model.send(.previousTrack) }
            }
            // Play or pause; opens the default player when nothing is loaded.
            TransportButton(
                systemImage: model.isPlaying ? "pause.fill" : "play.fill",
                label: model.isPlaying
                    ? String(localized: "Pause", bundle: .texts) : String(localized: "Play", bundle: .texts),
                size: size
            ) {
                // Something loaded: toggle it.
                if model.hasItem { model.send(.togglePlayPause) } else { model.openPlayer() }
            }
            // Forward.
            if model.isSpokenWord {
                // 15 seconds forward.
                TransportButton(
                    systemImage: "goforward.15", label: String(localized: "Forward 15 Seconds", bundle: .texts),
                    size: size * 0.8
                ) { model.send(.skipForward) }
            } else {
                // Next track.
                TransportButton(
                    systemImage: "forward.fill", label: String(localized: "Next", bundle: .texts), size: size * 0.8
                ) { model.send(.nextTrack) }
            }
        }
        // Back is on the left everywhere.
        .keepsLeftOnLeft()
    }
}

/// The hover view: a mini player below the notch (MUS-02).
struct NowPlayingMiniPlayer: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Square artwork.
    let squareArtwork: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Artwork, titles, buttons.
    var body: some View {
        // One row.
        HStack(spacing: 12) {
            // The artwork.
            ArtworkView(model: model, size: 44 * theme.layoutScale, square: squareArtwork)
            // Title over subtitle.
            VStack(alignment: .leading, spacing: 2) {
                // The title.
                Text(model.displayTitle)
                    // Body, semibold.
                    .font(theme.font(.body).weight(.semibold))
                    // White.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                // Artist and album.
                Text(model.displaySubtitle)
                    // Caption.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
            // Room between the text and the buttons.
            Spacer(minLength: 8)
            // The controls.
            TransportControls(model: model, size: 17 * theme.layoutScale)
        }
        // Inner padding.
        .padding(.horizontal, 16)
        // A little space above the rounded bottom.
        .padding(.bottom, 6)
    }
}

/// A thin progress bar the user can drag to seek (MUS-03).
struct ProgressScrubber: View {
    /// The position, 0…1.
    let fraction: Double
    /// The bar's color.
    let tint: Color
    /// Whether dragging seeks.
    let isEnabled: Bool
    /// Called with the chosen fraction when the drag ends.
    let onSeek: (Double) -> Void
    /// The fraction under the finger while dragging.
    @State private var dragFraction: Double?

    /// Track and fill.
    var body: some View {
        // Needs its width to map drags.
        GeometryReader { proxy in
            // The fraction to draw.
            let shown = min(max(dragFraction ?? fraction, 0), 1)
            // Track under fill.
            ZStack(alignment: .leading) {
                // The track.
                Capsule().fill(.white.opacity(0.18))
                // The fill.
                Capsule().fill(tint).frame(width: proxy.size.width * shown)
            }
            // Taller while dragging, so it's easy to see.
            .frame(height: dragFraction == nil ? 4 : 6)
            // Centered vertically in the hit area.
            .frame(maxHeight: .infinity)
            // The whole area takes drags.
            .contentShape(Rectangle())
            // Drag to seek.
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        // Only when seeking is possible.
                        guard isEnabled, proxy.size.width > 0 else { return }
                        // Follow the finger.
                        dragFraction = value.location.x / proxy.size.width
                    }
                    .onEnded { value in
                        // Only when seeking is possible.
                        guard isEnabled, proxy.size.width > 0 else { return }
                        // Seek where the finger lifted.
                        onSeek(min(max(value.location.x / proxy.size.width, 0), 1))
                        // Back to following playback.
                        dragFraction = nil
                    })
        }
        // A comfortable hit area.
        .frame(height: 14)
        // Songs run from the left everywhere.
        .keepsLeftOnLeft()
        // VoiceOver adjusts it like a slider.
        .accessibilityElement()
        // Its name.
        .accessibilityLabel(Text("Position", bundle: .texts))
        // Its value.
        .accessibilityValue(Text("\(Int(fraction * 100)) percent", bundle: .texts))
    }
}

/// The Now Playing tab: the full player (MUS-03).
struct NowPlayingTabView: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Square artwork.
    let squareArtwork: Bool
    /// Whether to tint from the artwork.
    let tinted: Bool
    /// Whether the current lyric replaces the artist line (MUS-04).
    var showsLyrics = false
    /// Seconds to show lines early.
    var lyricsOffset: TimeInterval = 0
    /// Whether the Spotify playlist list covers the player (MUS-08).
    @State private var showsPlaylists = false
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Artwork beside titles, progress and controls; or a message when nothing plays.
    var body: some View {
        // Nothing can work: say why.
        if let reason = model.unavailableReason {
            // A centered message.
            message(systemImage: "exclamationmark.triangle", text: reason)
        } else if showsPlaylists, let spotify = model.spotify {
            // The song's playlists, over the player; a menu would close the island under it.
            SpotifyPlaylistList(model: model) { showsPlaylists = false }
                // A different song: back to the player.
                .onChange(of: spotify.uri) { showsPlaylists = false }
                // The details went away with the song: the same.
                .onDisappear { showsPlaylists = false }
        } else if model.hasItem {
            // The player.
            player
        } else {
            // Nothing loaded: offer to start the default player.
            VStack(spacing: 10) {
                // Explain.
                message(
                    systemImage: "music.note", text: String(localized: "Nothing is playing", bundle: .texts))
                // A play button opens the default player.
                TransportControls(model: model, size: 18 * theme.layoutScale)
            }
        }
    }

    /// The full player.
    private var player: some View {
        // Artwork on the left, everything else on the right.
        HStack(alignment: .center, spacing: 16) {
            // Big artwork.
            ArtworkView(model: model, size: 92 * theme.layoutScale, square: squareArtwork)
            // Titles, progress, controls.
            VStack(alignment: .leading, spacing: 6) {
                // Title.
                Text(model.displayTitle)
                    // Header weight.
                    .font(theme.font(.body).weight(.semibold))
                    // White.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                // The current lyric when there are lyrics, else artist and album.
                if showsLyrics && !model.lyrics.isEmpty {
                    // Redrawn as each line starts; artist and album before the first line.
                    LyricLineText(
                        model: model, offset: lyricsOffset, fallback: model.displaySubtitle,
                        font: theme.font(.caption).weight(.medium), color: tint, fallbackColor: theme.secondary)
                } else {
                    // Artist and album.
                    Text(model.displaySubtitle)
                        // Caption.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                        // One line.
                        .lineLimit(1)
                }
                // Progress, updated once a second while playing.
                progress
                // The controls, centered under the progress bar.
                HStack(spacing: 6) {
                    // Shuffle, when the app reports it.
                    if let shuffle = model.info?.shuffleMode, shuffle > 0 {
                        // Shuffle.
                        TransportButton(
                            systemImage: "shuffle", label: String(localized: "Shuffle", bundle: .texts), size: 12,
                            isActive: shuffle >= 2
                        ) { model.send(.advanceShuffle) }
                    }
                    // Push to the middle.
                    Spacer(minLength: 0)
                    // Previous, play/pause, next.
                    TransportControls(model: model, size: 19 * theme.layoutScale)
                    // Push to the middle.
                    Spacer(minLength: 0)
                    // Thumbs-up in YouTube Music, when its API answered (MUS-09).
                    if let like = model.youTubeMusicLike {
                        // Filled when liked.
                        TransportButton(
                            systemImage: like == .like ? "hand.thumbsup.fill" : "hand.thumbsup",
                            label: String(localized: "Like", bundle: .texts), size: 12, isActive: like == .like
                        ) { model.toggleLike() }
                    }
                    // Saving and playlists in Spotify, once its API knows the song (MUS-08).
                    if let spotify = model.spotify {
                        // The heart, when Spotify said whether it's saved.
                        if let isSaved = spotify.isSaved {
                            // Filled when saved.
                            TransportButton(
                                systemImage: isSaved ? "heart.fill" : "heart",
                                label: isSaved
                                    ? String(localized: "Remove from your Spotify library", bundle: .texts)
                                    : String(localized: "Save to your Spotify library", bundle: .texts),
                                size: 12, isActive: isSaved
                            ) { model.toggleSpotifySave() }
                        }
                        // The playlist list.
                        TransportButton(
                            systemImage: "text.badge.plus",
                            label: String(localized: "Add to a Spotify playlist", bundle: .texts), size: 12
                        ) { showsPlaylists = true }
                    }
                    // Playback speed, where it can change (MUS-11).
                    if model.canChangeSpeed {
                        // Steps through 1× to 2×.
                        SpeedButton(model: model)
                    }
                    // Repeat, when the app reports it.
                    if let repeatMode = model.info?.repeatMode, repeatMode > 0 {
                        // Repeat one or all.
                        TransportButton(
                            systemImage: repeatMode == 2 ? "repeat.1" : "repeat",
                            label: String(localized: "Repeat", bundle: .texts), size: 12, isActive: repeatMode >= 2
                        ) { model.send(.advanceRepeat) }
                    }
                }
            }
        }
        // Inner padding.
        .padding(.horizontal, 20)
        // A little vertical air.
        .padding(.vertical, 10)
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The progress bar with elapsed and remaining time.
    private var progress: some View {
        // Ticks once a second, only while playing and while the tab is on screen.
        TimelineView(.animation(minimumInterval: 1, paused: !model.isPlaying)) { context in
            // The length, when known.
            let duration = model.info?.duration ?? 0
            // The position now.
            let position = model.position(at: model.isPlaying ? context.date : model.updatedAt) ?? 0
            // Bar above the two times.
            VStack(spacing: 2) {
                // The bar.
                ProgressScrubber(
                    fraction: duration > 0 ? position / duration : 0, tint: tint, isEnabled: duration > 0
                ) { fraction in
                    // Seek to the chosen point.
                    model.send(.seek(fraction * duration))
                }
                // Elapsed and remaining.
                HStack {
                    // Elapsed.
                    Text(Self.format(position))
                    // Space between.
                    Spacer()
                    // Remaining, when the length is known.
                    Text(duration > 0 ? "-" + Self.format(max(duration - position, 0)) : "")
                }
                // Small digits that don't jiggle.
                .font(theme.font(.caption).monospacedDigit())
                // Dimmed.
                .foregroundStyle(theme.secondary)
            }
        }
    }

    /// The accent for the progress bar.
    private var tint: Color {
        // White in monochrome or without tinting.
        guard tinted, !theme.monochrome, let accent = model.accent else { return theme.primary }
        // The artwork's color.
        return accent.color
    }

    /// A symbol over a line of text, centered.
    /// - Parameters:
    ///   - systemImage: The symbol.
    ///   - text: The text.
    private func message(systemImage: String, text: String) -> some View {
        // Stacked.
        VStack(spacing: 6) {
            // The symbol.
            Image(systemName: systemImage)
                // Header size.
                .font(theme.font(.header))
            // The text.
            Text(text)
                // Caption.
                .font(theme.font(.caption))
                // Centered lines.
                .multilineTextAlignment(.center)
        }
        // Dimmed.
        .foregroundStyle(theme.secondary)
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Inner padding.
        .padding(.horizontal, 20)
    }

    /// Formats seconds as m:ss, or h:mm:ss past an hour.
    /// - Parameter seconds: The time.
    static func format(_ seconds: TimeInterval) -> String {
        // Whole seconds, never negative.
        let total = Int(max(seconds, 0).rounded(.down))
        // Hours.
        let hours = total / 3600
        // Minutes within the hour.
        let minutes = (total % 3600) / 60
        // Seconds within the minute.
        let secs = total % 60
        // Long items show hours.
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, secs) }
        // Otherwise m:ss.
        return String(format: "%d:%02d", minutes, secs)
    }
}
