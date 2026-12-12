// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The calculator tab: a field with its live result and a copy button, then the history (HOME-08).
struct CalculatorTabView: View {
    /// The shared state.
    @Bindable var model: CalculatorModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the field has the keyboard.
    @FocusState private var fieldFocused: Bool

    /// Sums the hint shows; not translated, because the calculator reads them as written.
    static let examples = "12 × (3 + 4), 200 + 10%, 10% of 80, sqrt(2), sin(30)"

    /// Field row, then the error or the history.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // The field and its result.
            inputRow
            // A failed Return explains itself under the field.
            if let error = model.submitError {
                // The reason.
                Text(error.message)
                    // Small.
                    .font(theme.font(.caption))
                    // Amber, like other warnings in the island.
                    .foregroundStyle(.orange)
                    // One line.
                    .lineLimit(1)
            }
            // Past results, or a hint before the first one.
            if model.history.isEmpty {
                // What the calculator understands; the examples stay as typed, so no "%" is in the key.
                Text("Try \(Self.examples). Return keeps a result; ans uses it.", bundle: .module)
                    // Small.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // Wrap.
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // The history list.
                historyList
            }
        }
        // Breathing room inside the tab.
        .padding(.horizontal, 12)
        // A little above and below.
        .padding(.vertical, 8)
        // Fill the tab from the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Ready to type as soon as the tab opens.
        .onAppear { fieldFocused = true }
    }

    /// The field, the live result and the copy button.
    private var inputRow: some View {
        // Side by side.
        HStack(spacing: 8) {
            // The sum.
            TextField(text: $model.input) {
                // Placeholder.
                Text("Type a sum", bundle: .module)
            }
            // No bezel; the row draws its own background.
            .textFieldStyle(.plain)
            // Body size with even digits.
            .font(theme.font(.body).monospacedDigit())
            // White text.
            .foregroundStyle(theme.primary)
            // Takes the keyboard when the tab opens.
            .focused($fieldFocused)
            // Return keeps the result.
            .onSubmit { model.submit() }
            // The live result.
            if let preview = model.previewText {
                // "= 42".
                Text(verbatim: "= \(preview)")
                    // Semibold body.
                    .font(theme.font(.body).weight(.semibold).monospacedDigit())
                    // White.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                    // Selectable, so part of it can be copied.
                    .textSelection(.enabled)
            }
            // Copies the live or newest result.
            Button {
                // Onto the clipboard.
                model.copyResult()
            } label: {
                // Two sheets.
                Image(systemName: "doc.on.doc")
                    // Caption size.
                    .font(theme.font(.caption))
            }
            // No bezel.
            .buttonStyle(.plain)
            // Dimmed.
            .foregroundStyle(theme.secondary)
            // Off when there's nothing to copy.
            .disabled(model.copyableResult == nil)
            // Named for VoiceOver and on hover.
            .help(Text("Copy Result", bundle: .module))
            // Named for VoiceOver.
            .accessibilityLabel(Text("Copy Result", bundle: .module))
        }
        // Room inside the background.
        .padding(.horizontal, 10)
        // A comfortable height.
        .padding(.vertical, 7)
        // A faint rounded background.
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.subtle))
    }

    /// Past results, newest first; click one to reuse it.
    private var historyList: some View {
        // Scrolls when longer than the tab.
        ScrollView {
            // Rows built as they scroll in.
            LazyVStack(alignment: .leading, spacing: 2) {
                // One row per result.
                ForEach(model.history) { entry in
                    // The row.
                    CalculatorHistoryRow(entry: entry, model: model)
                }
            }
        }
        // No scroll bars over the island.
        .scrollIndicators(.never)
    }
}

/// One past result: the sum on the left, what it came to on the right.
struct CalculatorHistoryRow: View {
    /// The entry.
    let entry: CalculatorHistoryEntry
    /// The shared state.
    let model: CalculatorModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A button that reuses the sum, with more in its context menu.
    var body: some View {
        // Clicking puts the sum back in the field.
        Button {
            // Reuse it.
            model.reuse(entry)
        } label: {
            // Sum and result.
            HStack {
                // The sum.
                Text(verbatim: entry.expression)
                    // Caption size.
                    .font(theme.font(.caption).monospacedDigit())
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
                    // Cut in the middle so both ends show.
                    .truncationMode(.middle)
                // Push the result right.
                Spacer(minLength: 8)
                // The result.
                Text(verbatim: model.format(entry.result))
                    // Caption size, a little heavier.
                    .font(theme.font(.caption).weight(.medium).monospacedDigit())
                    // White.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
            }
            // The whole row is clickable.
            .contentShape(Rectangle())
            // A little height per row.
            .padding(.vertical, 2)
        }
        // No bezel.
        .buttonStyle(.plain)
        // What clicking does.
        .help(Text("Edit this sum again", bundle: .module))
        // The other actions.
        .contextMenu {
            // Carry on from the result.
            Button {
                // Put the result in the field.
                model.useResult(entry)
            } label: {
                // Label.
                Text("Use Result", bundle: .module)
            }
            // Copy the result.
            Button {
                // Onto the clipboard.
                model.copy(entry)
            } label: {
                // Label.
                Text("Copy Result", bundle: .module)
            }
        }
    }
}
