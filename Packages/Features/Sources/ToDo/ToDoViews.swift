// NotchKit provides the Home card size.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The To-Do tab: an add field and the list, which can be ticked, deleted and dragged into order.
struct ToDoTabView: View {
    /// The shared checklist.
    @Bindable var model: ToDoModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Add field over the list.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // The add field and its button.
            HStack(spacing: 6) {
                // Where new lines are typed.
                TextField(text: $model.draft) {
                    // Placeholder.
                    Text("Add a to-do", bundle: .module)
                }
                // No bezel on the dark island.
                .textFieldStyle(.plain)
                // Body size.
                .font(theme.font(.body))
                // Return adds it.
                .onSubmit {
                    // Add the line.
                    model.addDraft()
                }
                // The add button.
                ToDoIconButton(
                    systemImage: "plus.circle.fill", label: String(localized: "Add", bundle: .module)
                ) {
                    // Add the line.
                    model.addDraft()
                }
                // Greyed out while the field is blank.
                .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            // A faint line under the field.
            Divider().overlay(theme.subtle)
            // The list, or a note when it's empty.
            if model.list.items.isEmpty {
                // Nothing yet.
                Text("Nothing to do. Type above and press Return.", bundle: .module)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // Fill the rest, centered.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // A list, so lines can be dragged into order.
                List {
                    // One row per line.
                    ForEach(model.list.items) { item in
                        // Tick, title and delete.
                        ToDoRow(
                            item: item,
                            toggle: {
                                // Flip it.
                                model.toggle(item.id)
                            },
                            delete: {
                                // Remove it.
                                model.delete(item.id)
                            }
                        )
                        // No row background on the dark island.
                        .listRowBackground(Color.clear)
                        // No separators.
                        .listRowSeparator(.hidden)
                        // Tight rows.
                        .listRowInsets(EdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0))
                    }
                    // Dragging reorders.
                    .onMove { offsets, destination in
                        // Save the new order.
                        model.move(fromOffsets: offsets, toOffset: destination)
                    }
                }
                // No chrome.
                .listStyle(.plain)
                // Let the island show through.
                .scrollContentBackground(.hidden)
            }
        }
        // Ticked lines whose time has come go before the list is seen.
        .onAppear {
            // Clear what's due.
            model.sweep()
        }
    }
}

/// The To-Do card on Home: the lines that fit, tickable.
struct ToDoCardView: View {
    /// The shared checklist.
    let model: ToDoModel
    /// The card's size on the grid.
    let span: HomeCardSpan
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// How many lines fit in a card covering `rows` grid rows: two per row, less one for the header.
    /// - Parameter rows: Rows covered.
    static func visibleLines(rows: Int) -> Int {
        // At least one line.
        max(1, rows * 2 - 1)
    }

    /// A header and as many lines as fit.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // Title and open count.
            HStack {
                // The name.
                Text("To-Do", bundle: .module)
                    // Emphasized.
                    .font(theme.font(.caption).weight(.semibold))
                // Push the count right.
                Spacer(minLength: 4)
                // How many are open.
                Text(model.list.openCount, format: .number)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // Digits don't jiggle.
                    .monospacedDigit()
            }
            // The lines, or a note.
            if model.list.items.isEmpty {
                // Nothing yet.
                Text("Nothing to do.", bundle: .module)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
            } else {
                // As many lines as the card's height allows.
                ForEach(model.list.items.prefix(Self.visibleLines(rows: span.rows))) { item in
                    // Tick and title; deleting happens in the tab.
                    ToDoRow(
                        item: item,
                        toggle: {
                            // Flip it.
                            model.toggle(item.id)
                        }, delete: nil)
                }
            }
            // Keep everything at the top.
            Spacer(minLength: 0)
        }
        // Ticked lines whose time has come go before the card is seen.
        .onAppear {
            // Clear what's due.
            model.sweep()
        }
    }
}

/// One line: a tick button, the title and, in the tab, a delete button.
struct ToDoRow: View {
    /// The line.
    let item: ToDoItem
    /// Ticks or unticks it.
    let toggle: () -> Void
    /// Deletes it, or nil to hide the button.
    let delete: (() -> Void)?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Tick, title, delete.
    var body: some View {
        // A row.
        HStack(spacing: 6) {
            // The tick.
            ToDoIconButton(
                systemImage: item.isDone ? "checkmark.circle.fill" : "circle",
                label: item.isDone
                    ? String(localized: "Mark as not done", bundle: .module)
                    : String(localized: "Mark as done", bundle: .module),
                tint: item.isDone ? theme.accent : theme.secondary,
                action: toggle)
            // The title.
            Text(item.title)
                // Body size.
                .font(theme.font(.body))
                // Ticked lines are struck through.
                .strikethrough(item.isDone, color: theme.secondary)
                // And dimmed.
                .foregroundStyle(item.isDone ? theme.secondary : theme.primary)
                // One line, cut at the end.
                .lineLimit(1)
            // Push the delete button right.
            Spacer(minLength: 4)
            // Delete, in the tab only.
            if let delete {
                // A small cross.
                ToDoIconButton(
                    systemImage: "xmark", label: String(localized: "Delete", bundle: .module), tint: theme.secondary,
                    size: 10, action: delete)
            }
        }
        // One element for VoiceOver, with the tick as its action.
        .accessibilityElement(children: .combine)
    }
}

/// A borderless symbol button with a tooltip and a VoiceOver label.
struct ToDoIconButton: View {
    /// The SF Symbol.
    let systemImage: String
    /// What VoiceOver reads and the tooltip shows.
    let label: String
    /// The symbol's color, or nil for the theme's primary.
    var tint: Color?
    /// The symbol's size.
    var size: CGFloat = 14
    /// What it does.
    let action: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The button.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // The symbol.
            Image(systemName: systemImage)
                // Its size.
                .font(.system(size: size, weight: .semibold))
                // A comfortable hit area.
                .frame(width: size + 8, height: size + 8)
                // The whole square is clickable.
                .contentShape(Rectangle())
        }
        // No bezel.
        .buttonStyle(.plain)
        // The chosen color.
        .foregroundStyle(tint ?? theme.primary)
        // Tooltip.
        .help(label)
        // VoiceOver.
        .accessibilityLabel(Text(label))
    }
}
