// NotchKit provides the Home card size.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Quick Notes tab: a text editor, where the note goes, and Save to Notes.
struct QuickNotesTabView: View {
    /// The shared state.
    @Bindable var model: QuickNotesModel
    /// Starts a save.
    let save: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Editor over the action row.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // The editor, with a placeholder while empty.
            TextEditor(text: $model.draft)
                // Body size.
                .font(theme.font(.body))
                // Let the island show through.
                .scrollContentBackground(.hidden)
                // Light text on the dark island.
                .foregroundStyle(theme.primary)
                // The placeholder sits where typing starts.
                .overlay(alignment: .topLeading) {
                    // Only while empty.
                    if model.draft.isEmpty {
                        // The hint.
                        Text("Jot something down…", bundle: .module)
                            // Body size.
                            .font(theme.font(.body))
                            // Dimmed.
                            .foregroundStyle(theme.secondary)
                            // Line up with the editor's first character.
                            .padding(.leading, 5)
                            // Clicks go to the editor.
                            .allowsHitTesting(false)
                    }
                }
            // Status and actions.
            HStack(spacing: 8) {
                // Where it goes, or how the last save went.
                QuickNotesStatusText(model: model)
                // Push the buttons right.
                Spacer(minLength: 4)
                // Throw the draft away.
                Button {
                    // Empty it.
                    model.clear()
                } label: {
                    // Label.
                    Text("Clear", bundle: .module)
                }
                // Small.
                .controlSize(.small)
                // Nothing to clear.
                .disabled(model.draft.isEmpty)
                // Save it.
                Button(action: save) {
                    // Label.
                    Text("Save to Notes", bundle: .module)
                }
                // Small.
                .controlSize(.small)
                // The main action.
                .keyboardShortcut(.return, modifiers: .command)
                // Nothing to save, or saving.
                .disabled(!model.canSave)
            }
        }
        // Keep the latest text when the tab closes.
        .onDisappear {
            // Write it now.
            model.persistDraft()
        }
    }
}

/// The Quick Notes card on Home: a small field and a save button.
struct QuickNotesCardView: View {
    /// The shared state.
    @Bindable var model: QuickNotesModel
    /// The card's size on the grid.
    let span: HomeCardSpan
    /// Starts a save.
    let save: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Field and button.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // Title and save button.
            HStack {
                // The name.
                Text("Quick Notes", bundle: .module)
                    // Emphasized.
                    .font(theme.font(.caption).weight(.semibold))
                    // Never cut short by the status beside it.
                    .layoutPriority(1)
                // A one-row card has no room for a line below the field.
                if span.rows == 1 {
                    // How the last save went, cut short when it's long.
                    QuickNotesStatusText(model: model).lineLimit(1)
                }
                // Push the button right.
                Spacer(minLength: 4)
                // Save to Notes.
                Button(action: save) {
                    // A tray-with-arrow symbol.
                    Image(systemName: "square.and.arrow.down")
                        // Its size.
                        .font(.system(size: 12, weight: .semibold))
                }
                // No bezel.
                .buttonStyle(.plain)
                // Nothing to save, or saving.
                .disabled(!model.canSave)
                // Tooltip.
                .help(String(localized: "Save to Notes", bundle: .module))
                // VoiceOver.
                .accessibilityLabel(Text("Save to Notes", bundle: .module))
            }
            // The note, growing to the card's height.
            TextField(text: $model.draft, axis: .vertical) {
                // Placeholder.
                Text("Jot something down…", bundle: .module)
            }
            // No bezel on the dark island.
            .textFieldStyle(.plain)
            // Caption size, to fit.
            .font(theme.font(.caption))
            // As many lines as the card allows.
            .lineLimit(max(1, span.rows * 3 - 2))
            // Taller cards have room for it here.
            if span.rows > 1 {
                // How the last save went.
                QuickNotesStatusText(model: model)
            }
            // Keep everything at the top.
            Spacer(minLength: 0)
        }
    }
}

/// Where the note goes, or how the last save went.
struct QuickNotesStatusText: View {
    /// The shared state.
    let model: QuickNotesModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One caption line.
    var body: some View {
        // Pick by status.
        Group {
            // One line per state.
            switch model.status {
            // Where it will go.
            case .idle:
                // e.g. "Saves to the Notes folder".
                Text("Saves to the \(model.folder) folder", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
            // Running.
            case .saving:
                // Saving…
                Text("Saving…", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
            // Done.
            case .saved:
                // Saved.
                Text("Saved to Notes", bundle: .module)
                    // Accent.
                    .foregroundStyle(theme.accent)
            // Failed.
            case .failed(let message):
                // The reason.
                Text(message)
                    // Stands out.
                    .foregroundStyle(.orange)
            }
        }
        // Caption size.
        .font(theme.font(.caption))
        // Up to two lines.
        .lineLimit(2)
    }
}
