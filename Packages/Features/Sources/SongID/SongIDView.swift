// Foundation provides date formatting.
import Foundation
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Songs tab: an Identify button, then the history or the bookmarks.
struct SongIDView: View {
    /// The library and progress.
    let model: SongIDModel
    /// Starts identifying.
    let onIdentify: @MainActor () -> Void
    /// Bookmarks a song or removes its bookmark.
    let onBookmark: @MainActor (UUID) -> Void
    /// Showing bookmarks instead of history.
    @State private var showsBookmarks = false
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The header and the list.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // Identify, and the list picker.
            HStack {
                // Identify.
                Button {
                    // Start.
                    onIdentify()
                } label: {
                    // Icon and words.
                    Label(
                        model.isListening
                            ? String(localized: "Listening…", bundle: .module)
                            : String(localized: "Identify", bundle: .module),
                        systemImage: "waveform.and.magnifyingglass")
                }
                // Island style.
                .buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 4)
                // A pill.
                .background(Capsule().fill(theme.primary.opacity(0.15)))
                // Not twice.
                .disabled(model.isListening)
                // Push the picker right.
                Spacer()
                // History or bookmarks.
                Picker(selection: $showsBookmarks) {
                    // History.
                    Text("History", bundle: .module).tag(false)
                    // Bookmarks.
                    Text("Bookmarks", bundle: .module).tag(true)
                } label: {
                    // Hidden label.
                    Text("Show", bundle: .module)
                }
                // Segmented, unlabeled.
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            // The songs.
            let songs = showsBookmarks ? model.library.bookmarks : model.library.history
            // None yet.
            if songs.isEmpty {
                // Explain.
                Text(
                    showsBookmarks
                        ? String(localized: "Star a song in the history to keep it here.", bundle: .module)
                        : String(localized: "Songs you identify show up here. They stay on this Mac.", bundle: .module)
                )
                // Small and dim.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else {
                // The list.
                ScrollView {
                    // One per row.
                    VStack(spacing: 4) {
                        // Each song.
                        ForEach(songs) { song in
                            // Its row.
                            row(song)
                        }
                    }
                }
            }
        }
        // Body text.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Padding.
        .padding(.horizontal, 12)
    }

    /// One song's row.
    /// - Parameter song: The song.
    private func row(_ song: SongMatch) -> some View {
        // Whether it's starred.
        let starred = model.library.isBookmarked(song.id)
        // Title and artist, time, star.
        return HStack(spacing: 8) {
            // Words.
            VStack(alignment: .leading, spacing: 0) {
                // The title.
                Text(song.title).lineLimit(1)
                // The artist.
                if let artist = song.artist {
                    Text(artist).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(1)
                }
            }
            // Push the rest right.
            Spacer(minLength: 4)
            // When.
            Text(song.date, format: .relative(presentation: .named)).font(theme.font(.caption)).foregroundStyle(
                theme.secondary)
            // The star.
            Button {
                // Toggle it.
                onBookmark(song.id)
            } label: {
                // Filled when starred.
                Image(systemName: starred ? "star.fill" : "star")
            }
            // No chrome.
            .buttonStyle(.plain)
            // Named for VoiceOver.
            .accessibilityLabel(
                starred ? Text("Remove bookmark", bundle: .module) : Text("Bookmark", bundle: .module))
        }
    }
}
