// NotchKit provides the Home card size.
import NotchKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Reminders tab: the quick-add field with its date preview and destination menu, then the
/// due and overdue tasks.
struct RemindersTabView: View {
    /// The shared state.
    @Bindable var model: RemindersModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Field over list.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // Quick-add only makes sense once the list can load.
            if model.phase == .ready {
                // Field, menu and button.
                RemindersAddBar(model: model)
                // A faint line under the field.
                Divider().overlay(theme.subtle)
            }
            // The list or what's in its way.
            RemindersContent(model: model, maximumRows: nil)
        }
        // Count this view as on screen, which loads the tasks.
        .onAppear {
            // Load if needed.
            model.viewAppeared()
        }
        // And no longer on screen.
        .onDisappear {
            // Stop counting it.
            model.viewDisappeared()
        }
    }
}

/// The Reminders card on Home: a header and the tasks that fit.
struct RemindersCardView: View {
    /// The shared state.
    let model: RemindersModel
    /// The card's size on the grid.
    let span: HomeCardSpan
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// How many tasks fit in a card covering `rows` grid rows: two per row, less one for the header.
    /// - Parameter rows: Rows covered.
    static func visibleRows(rows: Int) -> Int {
        // At least one.
        max(1, rows * 2 - 1)
    }

    /// Header and tasks.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // Title and count.
            HStack {
                // The name.
                Text("Reminders", bundle: .texts)
                    // Emphasized.
                    .font(theme.font(.caption).weight(.semibold))
                // Push the count right.
                Spacer(minLength: 4)
                // How many are due, once loaded.
                if model.phase == .ready {
                    // The count.
                    Text(model.tasks.count, format: .number)
                        // Caption size.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                        // Digits don't jiggle.
                        .monospacedDigit()
                }
            }
            // The tasks or what's in their way.
            RemindersContent(model: model, maximumRows: Self.visibleRows(rows: span.rows))
            // Keep everything at the top.
            Spacer(minLength: 0)
        }
        // Count this view as on screen, which loads the tasks.
        .onAppear {
            // Load if needed.
            model.viewAppeared()
        }
        // And no longer on screen.
        .onDisappear {
            // Stop counting it.
            model.viewDisappeared()
        }
    }
}

/// The task list, or the access button, token hint, spinner or error in its place.
struct RemindersContent: View {
    /// The shared state.
    let model: RemindersModel
    /// The most rows to show, or nil for all of them in a scroll view.
    let maximumRows: Int?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One view per phase.
    var body: some View {
        // Pick by phase.
        switch model.phase {
        // Not loaded yet.
        case .idle, .loading:
            // A small spinner.
            ProgressView()
                // Small.
                .controlSize(.small)
                // Centered.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Access not allowed.
        case .needsAccess:
            // Explanation and button.
            RemindersMessage(
                text: String(localized: "BetterNotchOut needs access to show your reminders.", bundle: .texts),
                buttonTitle: model.accessWasDenied
                    ? String(localized: "Open System Settings", bundle: .texts)
                    : String(localized: "Allow access", bundle: .texts)
            ) {
                // Already refused: macOS won't ask again, so open the pane.
                if model.accessWasDenied {
                    // Privacy & Security → Reminders.
                    model.openPrivacySettings()
                } else {
                    // macOS's own prompt.
                    model.run {
                        // Ask, then load.
                        await model.requestAccess()
                    }
                }
            }
        // No Todoist token.
        case .needsToken:
            // Where to add one.
            RemindersMessage(
                text: String(localized: "Click to add your Todoist API token in Settings.", bundle: .texts),
                buttonTitle: nil, action: nil
            )
            // There.
            .opensSettings(at: RemindersFeature.settingsPlace("todoistToken"))
        // Loading failed.
        case .failed(let message):
            // The reason and a retry.
            RemindersMessage(text: message, buttonTitle: String(localized: "Try again", bundle: .texts)) {
                // Reload.
                model.run {
                    // Fresh tasks.
                    await model.refresh()
                }
            }
        // Loaded.
        case .ready:
            // The tasks.
            RemindersList(model: model, maximumRows: maximumRows)
        }
    }
}

/// The loaded tasks, each with a complete button.
struct RemindersList: View {
    /// The shared state.
    let model: RemindersModel
    /// The most rows to show, or nil for all of them in a scroll view.
    let maximumRows: Int?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Notice, then rows.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // A problem with the last action.
            if let notice = model.notice {
                // In orange.
                Text(notice)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Stands out.
                    .foregroundStyle(.orange)
                    // Up to two lines.
                    .lineLimit(2)
            }
            // Nothing due.
            if model.tasks.isEmpty {
                // All clear.
                Text("Nothing due today.", bundle: .texts)
                    // Caption size.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
            } else if let maximumRows {
                // A card: only what fits.
                ForEach(model.tasks.prefix(maximumRows)) { task in
                    // One row.
                    RemindersRow(model: model, task: task)
                }
            } else {
                // The tab: everything, scrolling.
                ScrollView {
                    // Rows.
                    VStack(alignment: .leading, spacing: 4) {
                        // One row per task.
                        ForEach(model.tasks) { task in
                            // One row.
                            RemindersRow(model: model, task: task)
                        }
                    }
                }
                // No scroll bars over the island.
                .scrollIndicators(.never)
            }
        }
    }
}

/// One task: a complete button, the title, and its due time and list.
struct RemindersRow: View {
    /// The shared state.
    let model: RemindersModel
    /// The task.
    let task: TaskRow
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Button, title, details.
    var body: some View {
        // The current moment, for "overdue" and the label.
        let now = model.now()
        // Whether it's late.
        let overdue = task.isOverdue(now: now, calendar: model.calendar)
        // A row.
        HStack(spacing: 6) {
            // Complete.
            Button {
                // Tick it off.
                model.run {
                    // Complete it.
                    await model.complete(task)
                }
            } label: {
                // An empty circle.
                Image(systemName: "circle")
                    // Its size.
                    .font(.system(size: 13, weight: .semibold))
                    // A comfortable hit area.
                    .frame(width: 20, height: 20)
                    // The whole square is clickable.
                    .contentShape(Rectangle())
            }
            // No bezel.
            .buttonStyle(.plain)
            // Dimmed.
            .foregroundStyle(theme.secondary)
            // Tooltip.
            .help(String(localized: "Complete", bundle: .texts))
            // VoiceOver.
            .accessibilityLabel(Text("Complete \(task.title)", bundle: .texts))
            // Title over details.
            VStack(alignment: .leading, spacing: 0) {
                // The title.
                Text(task.title)
                    // Body size.
                    .font(theme.font(.body))
                    // Bright.
                    .foregroundStyle(theme.primary)
                    // One line.
                    .lineLimit(1)
                // Due label and list.
                Text(details(now: now))
                    // Caption size.
                    .font(theme.font(.caption))
                    // Late tasks in red, others dimmed.
                    .foregroundStyle(overdue ? Color.red : theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
            // Push left.
            Spacer(minLength: 0)
        }
    }

    /// "Yesterday · Work", or just one of them.
    /// - Parameter now: The current moment.
    private func details(now: Date) -> String {
        // The parts that exist.
        [task.dueLabel(now: now, calendar: model.calendar), task.detail.isEmpty ? nil : task.detail]
            // Drop the missing ones.
            .compactMap { $0 }
            // A middle dot between them.
            .joined(separator: " · ")
    }
}

/// The quick-add field, the destination menu, the add button and the date preview.
struct RemindersAddBar: View {
    /// The shared state.
    @Bindable var model: RemindersModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Field row over preview.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 2) {
            // Field, menu, button.
            HStack(spacing: 6) {
                // Where the task is typed.
                TextField(text: $model.draft) {
                    // Placeholder.
                    Text("Add a task, like “Call the bank tomorrow at 10”", bundle: .texts)
                }
                // No bezel on the dark island.
                .textFieldStyle(.plain)
                // Body size.
                .font(theme.font(.body))
                // Return adds it.
                .onSubmit {
                    // Send it.
                    model.run {
                        // Add the previewed task.
                        await model.add()
                    }
                }
                // Where it goes.
                Menu {
                    // The default list or the Inbox.
                    Button {
                        // Clear the choice.
                        model.setDestination("")
                    } label: {
                        // Label.
                        Text("Default", bundle: .texts)
                    }
                    // Each list or project.
                    ForEach(model.destinations) { destination in
                        // Pick it.
                        Button(destination.name) {
                            // Save it.
                            model.setDestination(destination.id)
                        }
                    }
                } label: {
                    // The current choice.
                    Text(model.destinationName)
                        // Caption size.
                        .font(theme.font(.caption))
                }
                // A compact menu.
                .menuStyle(.borderlessButton)
                // No arrow.
                .menuIndicator(.hidden)
                // Only as wide as its label.
                .fixedSize()
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Tooltip.
                .help(String(localized: "Where new tasks go", bundle: .texts))
                // Add.
                Button {
                    // Send it.
                    model.run {
                        // Add the previewed task.
                        await model.add()
                    }
                } label: {
                    // A plus.
                    Image(systemName: "plus.circle.fill")
                        // Its size.
                        .font(.system(size: 14, weight: .semibold))
                }
                // No bezel.
                .buttonStyle(.plain)
                // Greyed out while blank or sending.
                .disabled(model.preview == nil || model.isAdding)
                // Tooltip.
                .help(String(localized: "Add", bundle: .texts))
                // VoiceOver.
                .accessibilityLabel(Text("Add", bundle: .texts))
            }
            // The date read from the text, before anything is added.
            if let preview = model.preview, let due = preview.due {
                // e.g. "Due tomorrow, 10:00".
                Text(
                    "Due \(DueLabel.text(for: due, hasTime: preview.hasTime, now: model.now(), calendar: model.calendar))",
                    bundle: .texts
                )
                // Caption size.
                .font(theme.font(.caption))
                // Accent, so it reads as understood.
                .foregroundStyle(theme.accent)
            }
        }
    }
}

/// A short message with an optional button, centered in the space.
struct RemindersMessage: View {
    /// The message.
    let text: String
    /// The button's title, or nil for no button.
    let buttonTitle: String?
    /// What the button does.
    let action: (() -> Void)?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Text over button.
    var body: some View {
        // A centered column.
        VStack(spacing: 6) {
            // The message.
            Text(text)
                // Caption size.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Centered lines.
                .multilineTextAlignment(.center)
            // The button, when there is one.
            if let buttonTitle, let action {
                // A small bordered button.
                Button(buttonTitle, action: action)
                    // Small.
                    .controlSize(.small)
            }
        }
        // Fill the space, centered.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
