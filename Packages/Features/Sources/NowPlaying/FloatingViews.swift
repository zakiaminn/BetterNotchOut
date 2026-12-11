// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The small player that floats above other windows (MUS-06): the mini player with a progress bar,
/// on its own dark rounded background, with a button to put it away.
struct FloatingPlayerView: View {
    /// The window's size.
    static let size = CGSize(width: 360, height: 84)

    /// The shared state.
    let model: NowPlayingModel
    /// Square artwork.
    let squareArtwork: Bool
    /// Whether to tint from the artwork.
    let tinted: Bool
    /// Turns the floating player off.
    let onClose: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over the window, to show the close button.
    @State private var isHovering = false

    /// Artwork, titles, controls and progress.
    var body: some View {
        // Player above a thin progress bar.
        VStack(spacing: 6) {
            // The same row as the hover view.
            NowPlayingMiniPlayer(model: model, squareArtwork: squareArtwork)
                // The mini player leaves room for the island's rounded bottom; not needed here.
                .padding(.bottom, -6)
            // Progress, redrawn once a second while playing.
            TimelineView(.animation(minimumInterval: 1, paused: !model.isPlaying)) { context in
                // The length, when known.
                let duration = model.info?.duration ?? 0
                // The position now.
                let position = model.position(at: model.isPlaying ? context.date : model.updatedAt) ?? 0
                // Drag to seek.
                ProgressScrubber(
                    fraction: duration > 0 ? position / duration : 0, tint: tint, isEnabled: duration > 0
                ) { fraction in
                    // Seek to the chosen point.
                    model.send(.seek(fraction * duration))
                }
            }
            // Lined up with the text.
            .padding(.horizontal, 16)
        }
        // Fill the window.
        .frame(width: Self.size.width, height: Self.size.height)
        // The dark rounded card.
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                // Solid black, like the island, so nothing behind shows through the text.
                .fill(.black)
                // A faint edge so it reads on dark wallpapers.
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        // Hairline.
                        .strokeBorder(.white.opacity(0.1), lineWidth: 1))
        )
        // The close button, top right, on hover.
        .overlay(alignment: .topTrailing) {
            // Only while the pointer is over it.
            if isHovering {
                // A small round button.
                Button(action: onClose) {
                    // An x.
                    Image(systemName: "xmark")
                        // Small and bold.
                        .font(.system(size: 8, weight: .bold))
                        // Dimmed white.
                        .foregroundStyle(.white.opacity(0.8))
                        // A round target.
                        .frame(width: 16, height: 16)
                        // On a faint disc.
                        .background(.white.opacity(0.15), in: Circle())
                }
                // No button chrome.
                .buttonStyle(.plain)
                // In from the corner.
                .padding(6)
                // Says what it does.
                .help(Text("Hide the floating player", bundle: .module))
                // Named for VoiceOver.
                .accessibilityLabel(Text("Hide the floating player", bundle: .module))
            }
        }
        // Track the pointer.
        .onHover { hovering in
            // Show or hide the close button.
            isHovering = hovering
        }
        // Dark controls and text, whatever the system appearance.
        .environment(\.colorScheme, .dark)
    }

    /// The accent for the progress bar.
    private var tint: Color {
        // White in monochrome or without tinting.
        guard tinted, !theme.monochrome, let accent = model.accent else { return theme.primary }
        // The artwork's color.
        return accent.color
    }
}

/// One floating line of lyrics on the desktop (MUS-05), like subtitles.
struct DesktopLyricsView: View {
    /// The window's size: taller with a translation line.
    /// - Parameter showsTranslations: Whether translations show.
    static func size(showsTranslations: Bool) -> CGSize {
        // Room for one or two lines.
        CGSize(width: 760, height: showsTranslations ? 90 : 60)
    }

    /// The shared state.
    let model: NowPlayingModel
    /// Seconds to show lines early.
    let offset: TimeInterval
    /// Whether translations show under the lines.
    var showsTranslations = false

    /// The current line on a soft dark capsule.
    var body: some View {
        // The line, redrawn as each one starts; the title before the first line.
        LyricLineText(
            model: model, offset: offset, fallback: model.displayTitle,
            font: .system(size: 24, weight: .semibold, design: .rounded), color: .white,
            fallbackColor: .white.opacity(0.6),
            translationFont: showsTranslations ? .system(size: 17, weight: .medium, design: .rounded) : nil
        )
        // Long lines shrink before they're cut.
        .minimumScaleFactor(0.6)
        // Readable over any wallpaper.
        .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
        // Room around the words.
        .padding(.horizontal, 24)
        // Its natural height, so the capsule hugs the words.
        .fixedSize(horizontal: false, vertical: true)
        // A soft backing.
        .padding(.vertical, 8)
        // A rounded backing that also fits two lines.
        .background(.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        // Centered in the window.
        .frame(
            width: Self.size(showsTranslations: showsTranslations).width,
            height: Self.size(showsTranslations: showsTranslations).height
        )
        // One element for VoiceOver.
        .accessibilityElement(children: .combine)
    }
}
