// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The user's Spotify playlists, over the player tab, with a checkmark on the ones that already
/// hold the song (MUS-08). A click adds the song; checked playlists can't be clicked, so nothing
/// is added twice or removed by accident.
struct SpotifyPlaylistList: View {
    /// The shared state.
    let model: NowPlayingModel
    /// Goes back to the player.
    let close: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A back button and the song, over the playlists.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 4) {
            // Back and what's being added.
            HStack(spacing: 4) {
                // Back to the player.
                TransportButton(
                    systemImage: "chevron.left", label: String(localized: "Back to the player", bundle: .module),
                    size: 11, action: close)
                // The song.
                Text("Add \(model.displayTitle) to…", bundle: .module)
                    // Caption, a little heavier.
                    .font(theme.font(.caption).weight(.semibold))
                    // White.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                // Fill the row.
                Spacer(minLength: 0)
            }
            // The playlists.
            content
        }
        // Inner padding, like the player's.
        .padding(.horizontal, 20)
        // A little vertical air.
        .padding(.vertical, 8)
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Read the playlists when the list opens.
        .onAppear { model.loadSpotifyPlaylists() }
    }

    /// The playlists in two columns, or why there are none.
    @ViewBuilder private var content: some View {
        // Read.
        if let rows = model.spotifyPlaylists {
            // None the user can add to.
            if rows.isEmpty {
                // Say so.
                note(Text("No playlists you can add to", bundle: .module))
            } else {
                // Scrolls inside the tab.
                ScrollView(.vertical, showsIndicators: false) {
                    // Two columns, so more fit in the short tab.
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], alignment: .leading,
                        spacing: 2
                    ) {
                        // One button each.
                        ForEach(rows) { row in
                            // Adds the song.
                            SpotifyPlaylistButton(row: row) { model.addToSpotifyPlaylist(row.id) }
                        }
                    }
                }
            }
        } else {
            // Still asking.
            ProgressView()
                // Small.
                .controlSize(.small)
                // Centered.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // VoiceOver.
                .accessibilityLabel(Text("Loading playlists", bundle: .module))
        }
    }

    /// A dimmed line in the middle.
    /// - Parameter text: The line.
    private func note(_ text: Text) -> some View {
        // Caption.
        text.font(theme.font(.caption))
            // Dimmed.
            .foregroundStyle(theme.secondary)
            // Centered.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One playlist: its name and whether it holds the song.
struct SpotifyPlaylistButton: View {
    /// The playlist and its state.
    let row: SpotifyPlaylistRow
    /// Adds the song.
    let add: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A mark and the name.
    var body: some View {
        // Adds on click.
        Button(action: add) {
            // Mark, then name.
            HStack(spacing: 6) {
                // Checked, adding, or a plus.
                mark
                    // Same width for all, so names line up.
                    .frame(width: 14)
                // The name.
                Text(row.playlist.name)
                    // Caption.
                    .font(theme.font(.caption))
                    // One line.
                    .lineLimit(1)
                // Fill the column.
                Spacer(minLength: 0)
            }
            // A comfortable height.
            .frame(minHeight: 22)
            // The whole row is clickable.
            .contentShape(Rectangle())
        }
        // No bezel.
        .buttonStyle(.plain)
        // White; a disabled button dims by itself.
        .foregroundStyle(theme.primary)
        // Nothing to do when it holds the song, or while that's unknown.
        .disabled(!row.canAdd)
        // The full name, which may be cut off.
        .help(row.playlist.name)
        // VoiceOver: the name.
        .accessibilityLabel(Text(row.playlist.name))
        // VoiceOver: whether it's there.
        .accessibilityValue(value)
    }

    /// The mark before the name.
    @ViewBuilder private var mark: some View {
        // Asking or adding.
        if row.isAdding || row.isChecking {
            // A small spinner.
            ProgressView()
                // Tiny.
                .controlSize(.mini)
        } else {
            // A checkmark or a plus.
            Image(systemName: row.contains == true ? "checkmark" : "plus")
                // Small and clear.
                .font(.system(size: 10, weight: .semibold))
        }
    }

    /// What VoiceOver says after the name.
    private var value: Text {
        // By state.
        if row.isAdding { return Text("Adding", bundle: .module) }
        // Still asking.
        if row.isChecking { return Text("Checking", bundle: .module) }
        // It's there, or not.
        return row.contains == true ? Text("Already has this song", bundle: .module) : Text(verbatim: "")
    }
}
