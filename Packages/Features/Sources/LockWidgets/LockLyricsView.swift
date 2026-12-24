// NotchKit provides the lyrics and their timing.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// The lyrics across the screen: the line that's being sung, with a few before and after it.
struct LockLyricsView: View {
    /// What's playing.
    let music: MusicGlance
    /// How large the words are.
    let size: LockLyricsSize
    /// Whether the translation is under the current line.
    let showsTranslation: Bool
    /// Whether movement is unwelcome.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Which lines are on screen.
    /// - Parameters:
    ///   - index: The line that's being sung; nil before the first.
    ///   - count: How many there are.
    ///   - before: How many earlier ones stay.
    ///   - after: How many later ones can be read ahead.
    static func window(around index: Int?, count: Int, before: Int = 1, after: Int = 3) -> Range<Int> {
        // Nothing to show.
        guard count > 0 else { return 0..<0 }
        // Before the first line, the beginning is shown.
        let current = min(max(index ?? 0, 0), count - 1)
        // Inside the song.
        return max(0, current - before)..<min(count, current + after + 1)
    }

    /// Moves on when the next line starts, and does nothing in between.
    var body: some View {
        // The changes to come; none while it's paused.
        let dates = music.isPlaying ? music.lyricDates(Date()) : []
        // One update per line.
        TimelineView(.explicit([.now] + dates)) { context in
            // The line at this moment.
            let index = music.lyricIndex(music.isPlaying ? context.date : Date())
            // The lines around it.
            VStack(spacing: size.points * 0.45) {
                // Each line keeps its identity while it moves up.
                ForEach(Self.window(around: index, count: music.lyrics.count), id: \.self) { line in
                    // Its words.
                    row(music.lyrics[line], isCurrent: line == index)
                        // It fades at the edges.
                        .transition(.opacity)
                }
            }
            // Gently, or at once.
            .animation(reduceMotion ? nil : .smooth(duration: 0.45), value: index)
        }
        // In the middle of the room there is, and never past it.
        .frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
        // Readable on any wallpaper.
        .shadow(color: .black.opacity(0.5), radius: 6, y: 1)
    }

    /// One line.
    /// - Parameters:
    ///   - lyric: Its words.
    ///   - isCurrent: Whether it's being sung.
    private func row(_ lyric: GlanceLyric, isCurrent: Bool) -> some View {
        // The words above their translation.
        VStack(spacing: 4) {
            // A note where nobody sings.
            Text(verbatim: lyric.text.isEmpty ? "♪" : lyric.text)
                // The current one is larger.
                .font(.system(size: size.points * (isCurrent ? 1 : 0.72), weight: .bold, design: .rounded))
                // Long lines wrap once and then get smaller.
                .lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
            // What it means.
            if isCurrent, showsTranslation, let translation = lyric.translation, !translation.isEmpty {
                // Smaller.
                Text(verbatim: translation).font(.system(size: size.points * 0.5, weight: .medium, design: .rounded))
                    // Quieter.
                    .foregroundStyle(.white.opacity(0.8)).lineLimit(2).multilineTextAlignment(.center)
            }
        }
        // The others step back.
        .opacity(isCurrent ? 1 : 0.4)
    }
}
