// SwiftUI provides the view types.
import SwiftUI

/// The last row of a long page: a click shows the settings most people never need, and another one puts them away.
///
/// A button and not a `DisclosureGroup`: that one has no headings inside, only its small arrow can be clicked, and it
/// doesn't react when it's pressed through the accessibility interface.
struct MoreOptionsRow: View {
    /// What waits there.
    let sections: [SettingsSection]
    /// Whether it shows.
    @Binding var isOpen: Bool
    /// Which way the arrow turns.
    @Environment(\.layoutDirection) private var direction

    /// The arrow, the name, and what to expect.
    var body: some View {
        // The whole row.
        Button {
            // Open or closed.
            isOpen.toggle()
        } label: {
            // Side by side.
            HStack(spacing: 10) {
                // Points at the words, and down to the settings once they're there.
                Image(systemName: "chevron.forward")
                    // Small.
                    .font(.system(size: 11, weight: .semibold))
                    // Quieter than the words.
                    .foregroundStyle(.secondary)
                    // Down, whichever side it points to when closed.
                    .rotationEffect(.degrees(isOpen ? (direction == .rightToLeft ? -90 : 90) : 0))
                    // Only the arrow moves; the rows are there at once.
                    .animation(.easeOut(duration: 0.15), value: isOpen)
                    // Always as wide, so the words stay in place.
                    .frame(width: 14)
                // Two lines.
                VStack(alignment: .leading, spacing: 2) {
                    // The name.
                    Text("More options", bundle: .texts)
                    // The headings, so nobody has to open it to find out.
                    if !topics.isEmpty {
                        // As many as fit.
                        Text(topics)
                            // Small, as below a switch.
                            .font(.subheadline)
                            // Quiet.
                            .foregroundStyle(.secondary)
                            // The row stays low.
                            .lineLimit(1)
                    }
                }
                // Up to the edge.
                Spacer(minLength: 0)
            }
            // The gaps too.
            .contentShape(.rect)
        }
        // Looks like a row, not like a button.
        .buttonStyle(.plain)
        // VoiceOver says which of the two it is.
        .accessibilityValue(isOpen ? Text("Expanded", bundle: .texts) : Text("Collapsed", bundle: .texts))
    }

    /// The headings, one after the other.
    private var topics: String {
        // With the commas of the language.
        sections.compactMap(\.title).formatted(.list(type: .and, width: .narrow))
    }
}
