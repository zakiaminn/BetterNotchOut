// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the view.
import SwiftUI

/// A message from outside the app: symbol, title, text, and where it came from.
struct IslandMessageCard: View {
    /// The card's width.
    private static let width: CGFloat = 420
    /// About how many characters fit on a line, on the safe side.
    private static let lineLength = (title: 40, text: 48)

    /// The message.
    let message: IslandMessage
    /// Where it came from.
    let source: IslandMessage.Source
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The size a message needs.
    /// - Parameter message: The message.
    static func size(for message: IslandMessage) -> CGSize {
        // Rows of the title and the text; a line break starts a new one.
        func rows(_ text: String, _ length: Int) -> Int {
            // Each line on its own.
            text.split(separator: "\n", omittingEmptySubsequences: false).reduce(0) {
                // Rounded up.
                $0 + max(1, ($1.count + length - 1) / length)
            }
        }
        // The title.
        let title = CGFloat(rows(message.title, lineLength.title)) * 18
        // The text, not without end.
        let text = message.text.isEmpty ? 0 : CGFloat(min(rows(message.text, lineLength.text), 12)) * 16
        // With the source, the bar and the space around.
        return CGSize(width: width, height: title + text + (message.progress == nil ? 0 : 12) + 38)
    }

    /// Symbol beside words.
    var body: some View {
        // Side by side.
        HStack(alignment: .top, spacing: 12) {
            // The symbol.
            Image(systemName: message.symbol).font(.system(size: 20, weight: .medium)).frame(width: 28)
                // The title says it.
                .accessibilityHidden(true)
            // The words, never read as a format or link.
            VStack(alignment: .leading, spacing: 2) {
                // Where from.
                Text(verbatim: source.label).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                // The title.
                Text(verbatim: message.title).font(theme.font(.body).weight(.semibold))
                // More.
                if !message.text.isEmpty { Text(verbatim: message.text).font(theme.font(.body)) }
                // How far.
                if let progress = message.progress {
                    // A bar.
                    IslandMeter(level: progress, higherIsBetter: true).padding(.top, 4)
                        // In words.
                        .accessibilityHidden(false).accessibilityElement()
                        // Percent.
                        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
                }
            }
            // As wide as there is room.
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Bright.
        .foregroundStyle(theme.primary)
        // Away from the edges.
        .padding(.horizontal, 16).padding(.vertical, 8)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Read as one.
        .accessibilityElement(children: .combine)
    }
}
