// NotchUI provides the island's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Greetings that are written one after the other below the notch.
struct GreetingView: View {
    /// The card's size.
    static let size = CGSize(width: 300, height: 92)
    /// How long one word stays.
    static let pace = 0.95

    /// The words.
    let words: [GreetingWord]
    /// Which one shows.
    @State private var index = 0
    /// How much of it is written, from 0 to 1.
    @State private var written = 0.0
    /// Whether the user wants less motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// How long the whole greeting takes, in seconds.
    /// - Parameter count: How many words.
    static func duration(of count: Int) -> Double {
        // Each word, and a moment for the last.
        Double(count) * pace + 0.5
    }

    /// One word at a time.
    var body: some View {
        // The word.
        Text(verbatim: words[index].text)
            // Large and friendly; macOS finds a font for every script.
            .font(.system(size: 44 * theme.layoutScale, weight: .semibold, design: .rounded))
            // Long ones get smaller.
            .lineLimit(1).minimumScaleFactor(0.5)
            // A soft shine, or plain in a monochrome island.
            .foregroundStyle(shine)
            // Written from its beginning, which is on the right in some languages.
            .mask(alignment: .leading) { pen }
            // A new word is a new view, so nothing slides from one to the next.
            .id(index)
            // Each language in its own direction.
            .environment(\.layoutDirection, direction)
            // Off the edges.
            .padding(.horizontal, 20).padding(.bottom, 10)
            // In the middle.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // One word is enough for VoiceOver.
            .accessibilityElement().accessibilityLabel(Text(verbatim: words[0].text))
            // As long as the popup is up.
            .task { await write() }
    }

    /// Writes the words one after the other.
    private func write() async {
        // Without motion, the user's own greeting just stands there.
        guard !reduceMotion else {
            written = 1
            return
        }
        // Each word.
        for next in words.indices {
            // The next one, not written yet.
            (index, written) = (next, 0)
            // Written in about half its time.
            withAnimation(.easeInOut(duration: Self.pace * 0.55)) { written = 1 }
            // Until the next one.
            do { try await Task.sleep(for: .seconds(Self.pace)) } catch { return }
        }
    }

    /// What's been written so far, with a soft edge.
    private var pen: some View {
        // As wide as the word.
        GeometryReader { room in
            // A little wider than the word, so its soft edge ends outside.
            LinearGradient(
                stops: [.init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading,
                endPoint: .trailing
            )
            // From nothing to all of it.
            .frame(width: room.size.width * 1.25 * written)
            // Letters that hang below the line too.
            .padding(.vertical, -10)
        }
    }

    /// The color of the words.
    private var shine: AnyShapeStyle {
        // As the island is set.
        theme.monochrome
            ? AnyShapeStyle(theme.primary)
            : AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color(red: 1, green: 0.72, blue: 0.42), Color(red: 0.98, green: 0.45, blue: 0.6), theme.accent,
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    /// Whether the word is read from the right.
    private var direction: LayoutDirection {
        // By its language.
        Locale.Language(identifier: words[index].language).characterDirection == .rightToLeft
            ? .rightToLeft : .leftToRight
    }
}
