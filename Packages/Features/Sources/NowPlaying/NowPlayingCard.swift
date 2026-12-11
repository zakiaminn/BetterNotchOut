// NotchKit provides the Home card span.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Now Playing card on Home: artwork, title and controls, larger artwork in taller cards (HOME-02).
struct NowPlayingCard: View {
    /// The shared state.
    let model: NowPlayingModel
    /// The card's size.
    let span: HomeCardSpan
    /// Square artwork.
    let squareArtwork: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Artwork beside the text in short cards, above it in tall ones.
    var body: some View {
        // Tall cards stack; short ones sit side by side.
        if span.rows > 1 && span.columns > 1 {
            // Artwork over text and controls.
            VStack(alignment: .leading, spacing: 8) {
                // Large artwork.
                ArtworkView(model: model, size: 56 * theme.layoutScale, square: squareArtwork)
                // Title and subtitle.
                titles
                // Push the controls down.
                Spacer(minLength: 0)
                // The controls.
                TransportControls(model: model, size: 18 * theme.layoutScale)
            }
        } else {
            // One row.
            HStack(spacing: 8) {
                // Small artwork.
                ArtworkView(model: model, size: 36 * theme.layoutScale, square: squareArtwork)
                // Title and subtitle, when there's room.
                if span.columns > 1 { titles }
                // Push the controls right.
                Spacer(minLength: 0)
                // The controls.
                TransportControls(model: model, size: 15 * theme.layoutScale)
            }
            // Centered in the row.
            .frame(maxHeight: .infinity)
        }
    }

    /// The title over the artist, or a calm line when nothing plays.
    private var titles: some View {
        // Title over subtitle.
        VStack(alignment: .leading, spacing: 1) {
            // The title, or "Not playing".
            Text(model.hasItem ? model.displayTitle : String(localized: "Not Playing", bundle: .module))
                // Body, semibold.
                .font(theme.font(.body).weight(.semibold))
                // White.
                .foregroundStyle(theme.primary)
                // One line.
                .lineLimit(1)
            // The artist and album.
            if model.hasItem {
                // Dimmed.
                Text(model.displaySubtitle)
                    // Caption.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
        }
    }
}
