// NotchKit provides HomeCardSpan.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The Obsidian card: the note's name and progress, then its checkboxes (HOME-05).
struct ObsidianCardView: View {
    /// The shared state.
    let model: ObsidianModel
    /// The card's size on the grid.
    let span: HomeCardSpan
    /// Runs when the card comes on screen.
    let onAppear: @MainActor () -> Void
    /// Runs when it leaves.
    let onDisappear: @MainActor () -> Void
    /// Ticks or unticks a task.
    let onToggle: @MainActor (ObsidianTask) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Header, then the list or a message.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // Name and progress.
            header
            // The body for the current state.
            content
        }
        // Fill the card from the top left.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Start reading and watching.
        .onAppear { onAppear() }
        // Stop watching.
        .onDisappear { onDisappear() }
    }

    /// The note's name and how many boxes are ticked.
    private var header: some View {
        // Side by side.
        HStack(spacing: 6) {
            // A checklist symbol.
            Image(systemName: "checklist")
                // Caption size.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Decorative.
                .accessibilityHidden(true)
            // The note's name, or the feature's before one is chosen.
            Text(verbatim: model.noteName.isEmpty ? String(localized: "Obsidian", bundle: .texts) : model.noteName)
                // Semibold caption.
                .font(theme.font(.caption).weight(.semibold))
                // White.
                .foregroundStyle(theme.primary)
                // One line.
                .lineLimit(1)
            // Push the count right.
            Spacer(minLength: 4)
            // "3/7" once read.
            if model.status == .ready, !model.tasks.isEmpty {
                // Ticked of total.
                Text(verbatim: "\(model.doneCount)/\(model.tasks.count)")
                    // Caption with even digits.
                    .font(theme.font(.caption).monospacedDigit())
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // Read as "3 of 7 done".
                    .accessibilityLabel(
                        Text("\(model.doneCount) of \(model.tasks.count) done", bundle: .texts))
            }
        }
    }

    /// The list, or what's in the way.
    @ViewBuilder private var content: some View {
        // One view per state.
        switch model.status {
        // Nothing chosen.
        case .notConfigured:
            // Where to choose.
            message(ObsidianError.notConfigured.message)
                // There.
                .opensSettings(at: ObsidianFeature.settingsPlace("vault"))
        // Not read yet.
        case .loading:
            // A small spinner.
            ProgressView()
                // Small.
                .controlSize(.small)
                // Centered.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Couldn't read.
        case .failed(let error):
            // Why.
            message(error.message)
        // Read.
        case .ready:
            // The checkboxes, or that there are none.
            if model.tasks.isEmpty {
                // Nothing to tick.
                message(String(localized: "This note has no checkboxes.", bundle: .texts))
            } else {
                // The list.
                taskList
            }
        }
    }

    /// Every checkbox, scrolling when there are more than fit, and a refused tick's reason.
    private var taskList: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // Scrolls when long.
            ScrollView {
                // One row per task.
                VStack(alignment: .leading, spacing: 3) {
                    // In note order.
                    ForEach(model.tasks) { task in
                        // The row.
                        ObsidianTaskRow(
                            task: task, isPending: model.pendingLines.contains(task.line),
                            lineLimit: span.rows > 1 ? 2 : 1, onToggle: onToggle)
                    }
                }
                // Full width, so rows line up.
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // No scroll bar over the island.
            .scrollIndicators(.never)
            // A refused or failed tick.
            if let notice = model.notice {
                // Why.
                Text(notice.message)
                    // Small.
                    .font(theme.font(.caption))
                    // Amber.
                    .foregroundStyle(.orange)
                    // Up to two lines.
                    .lineLimit(2)
            }
        }
    }

    /// A short dimmed message in place of the list.
    /// - Parameter text: The message.
    private func message(_ text: String) -> some View {
        // The words.
        Text(text)
            // Small.
            .font(theme.font(.caption))
            // Dimmed.
            .foregroundStyle(theme.secondary)
            // Wrap.
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One checkbox line: the box and its words, indented by nesting.
struct ObsidianTaskRow: View {
    /// The task.
    let task: ObsidianTask
    /// Whether its tick is being written.
    let isPending: Bool
    /// How many lines the words may take.
    let lineLimit: Int
    /// Ticks or unticks it.
    let onToggle: @MainActor (ObsidianTask) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A button with the box and the words.
    var body: some View {
        // Clicking ticks or unticks.
        Button {
            // Write it.
            onToggle(task)
        } label: {
            // Box, then words.
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                // Ticked or empty.
                Image(systemName: task.isDone ? "checkmark.square.fill" : "square")
                    // Caption size.
                    .font(theme.font(.caption))
                    // Accent when ticked.
                    .foregroundStyle(task.isDone ? theme.accent : theme.secondary)
                // The words, exactly as written in the note.
                Text(verbatim: task.text)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Ticked ones are crossed out.
                    .strikethrough(task.isDone)
                    // And dimmed.
                    .foregroundStyle(task.isDone ? theme.secondary : theme.primary)
                    // As many lines as the card's height allows.
                    .lineLimit(lineLimit)
            }
            // Nested tasks sit further in, up to a point.
            .padding(.leading, CGFloat(min(task.depth, 4)) * 12)
            // The whole row is clickable.
            .contentShape(Rectangle())
        }
        // No bezel.
        .buttonStyle(.plain)
        // Faded while the tick is written.
        .opacity(isPending ? 0.5 : 1)
        // Not clickable twice at once.
        .disabled(isPending)
        // Read as a checkbox.
        .accessibilityAddTraits(.isToggle)
        // With its state.
        .accessibilityValue(
            task.isDone ? Text("Done", bundle: .texts) : Text("Not done", bundle: .texts))
    }
}
