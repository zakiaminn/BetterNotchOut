// NotchUI provides the island's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The emoji tab: a search field over a grid (INP-05).
struct EmojiTabView: View {
    /// What to show.
    @Bindable var model: EmojiModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the field has the keyboard.
    @FocusState private var isFocused: Bool

    /// The field over the grid.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // What to find.
            field
            // Nothing found.
            if model.entries.isEmpty, !model.query.isEmpty {
                // Say so.
                Text("No emoji called “\(model.query)”.", bundle: .module)
                    // Small.
                    .font(theme.font(.caption))
                    // Quiet.
                    .foregroundStyle(theme.secondary)
                    // Under the field's text.
                    .padding(.horizontal, 10)
            } else {
                // The grid.
                grid
            }
        }
        // Away from the edges.
        .padding(.horizontal, 12)
        // A little less above and below.
        .padding(.vertical, 8)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // On screen.
        .onAppear {
            // Ready to type.
            isFocused = true
            // Load.
            model.visibilityChanged(true)
        }
        // Gone.
        .onDisappear { model.visibilityChanged(false) }
    }

    /// The search field, with the chosen one's name at its end.
    private var field: some View {
        // Side by side.
        HStack(spacing: 8) {
            // What the field is for.
            Image(systemName: "magnifyingglass")
                // Quiet.
                .foregroundStyle(theme.secondary)
                // The field says it.
                .accessibilityHidden(true)
            // The text.
            TextField(text: $model.query, prompt: Text("Search emoji", bundle: .module)) {
                // For VoiceOver.
                Text("Search emoji", bundle: .module)
            }
            // No box of its own.
            .textFieldStyle(.plain)
            // Readable.
            .font(theme.font(.body))
            // Bright.
            .foregroundStyle(theme.primary)
            // The keyboard.
            .focused($isFocused)
            // Down and up a row.
            .onKeyPress(keys: [.downArrow, .upArrow]) { press in
                // A whole row.
                model.move(by: press.key == .upArrow ? -EmojiModel.columns : EmojiModel.columns)
                // Not for the text.
                return .handled
            }
            // Along the row.
            .onKeyPress(keys: [.leftArrow, .rightArrow, .tab]) { press in
                // Back, or on.
                model.move(by: press.key == .leftArrow || press.modifiers.contains(.shift) ? -1 : 1)
                // Not for the text.
                return .handled
            }
            // Types the chosen one.
            .onKeyPress(.return) {
                // Once its answer is there.
                model.submit()
                // Not for the text.
                return .handled
            }
            // Back a step.
            .onKeyPress(.escape) {
                // The text, then the island.
                model.cancel()
                // Not for the text.
                return .handled
            }
            // What Return types.
            if let selected = model.selected {
                // Its name.
                Text(verbatim: selected.name)
                    // Small.
                    .font(theme.font(.caption))
                    // Quiet.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
        }
        // Inside the box.
        .padding(.horizontal, 10)
        // A comfortable height.
        .padding(.vertical, 6)
        // The box.
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.subtle))
    }

    /// Every emoji, following the choice.
    private var grid: some View {
        // Scrolls to the chosen one.
        ScrollViewReader { reader in
            // Thousands of them.
            ScrollView {
                // Only the ones on screen are drawn.
                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: EmojiModel.columns), spacing: 2
                ) {
                    // Each one.
                    ForEach(Array(model.entries.enumerated()), id: \.element.id) { index, entry in
                        // Its cell.
                        cell(entry, at: index)
                    }
                }
            }
            // No bar.
            .scrollIndicators(.never)
            // The choice stays in view.
            .onChange(of: model.selection) { _, _ in if let selected = model.selected { reader.scrollTo(selected.id) } }
        }
    }

    /// One emoji.
    /// - Parameters:
    ///   - entry: The emoji.
    ///   - index: Its place.
    private func cell(_ entry: EmojiEntry, at index: Int) -> some View {
        // Types it.
        Button {
            // This one.
            model.pick(entry)
        } label: {
            // In the user's tone.
            Text(verbatim: model.tone.applied(to: entry.emoji))
                // Big enough to tell apart.
                .font(.system(size: 22))
                // Fills its cell.
                .frame(maxWidth: .infinity, minHeight: 32)
                // Lit when chosen; recent ones a little.
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(index == model.selection ? theme.accent.opacity(0.45) : .clear)
                )
                // All of it is clickable.
                .contentShape(Rectangle())
        }
        // No button chrome.
        .buttonStyle(.plain)
        // Chooses it, so its name shows.
        .onHover { if $0 { model.selection = index } }
        // Its name, not its picture.
        .accessibilityLabel(Text(verbatim: entry.name))
    }
}
