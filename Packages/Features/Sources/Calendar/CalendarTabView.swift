// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Which event the inline editor is open on.
enum EditorTarget: Identifiable, Equatable {
    /// A new event.
    case new(EventDraft)
    /// An existing one.
    case edit(EventDraft)

    /// New and edited drafts never share an identity, so the editor resets between them.
    var id: String {
        // By kind and event.
        switch self {
        // One new event at a time.
        case .new: "new"
        // One editor per event.
        case .edit(let draft): "edit:\(draft.systemIdentifier ?? "")"
        }
    }
}

/// The Calendar tab: a week of events and due reminders with Join buttons, and an inline editor
/// (CAL-01, CAL-02).
struct CalendarTabView: View {
    /// What to show.
    let model: CalendarModel
    /// How many days the agenda covers.
    let days: Int
    /// Asks macOS for Calendar access.
    let onRequestAccess: () -> Void
    /// Opens System Settings for Calendar access.
    let onOpenSettings: () -> Void
    /// Re-reads every source.
    let onRefresh: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// The open editor, if any.
    @State private var editor: EditorTarget?
    /// Whether every due reminder shows, after "Show more".
    @State private var showsAllReminders = false

    /// How many due reminders show before "Show more", so a long overdue list doesn't push today's events out
    /// of sight.
    static let reminderLimit = 3

    /// The reminders to list and how many are left out.
    /// - Parameters:
    ///   - reminders: Every due reminder, in order.
    ///   - showsAll: Whether the user asked for all of them.
    /// - Returns: The ones to show, and the count hidden behind "Show more".
    static func visibleReminders(_ reminders: [DueReminder], showsAll: Bool) -> (shown: [DueReminder], hidden: Int) {
        // All of them when asked, or when they fit anyway.
        if showsAll || reminders.count <= reminderLimit { return (reminders, 0) }
        // The first few, and the rest counted.
        return (Array(reminders.prefix(reminderLimit)), reminders.count - reminderLimit)
    }

    /// The tab.
    var body: some View {
        // Redrawn each minute so "now" and countdowns stay right while the tab is open.
        TimelineView(.everyMinute) { timeline in
            // Header, editor, agenda.
            VStack(alignment: .leading, spacing: 6) {
                // Today's date and the buttons.
                header
                // The editor, when open.
                if let editor {
                    // New or existing.
                    switch editor {
                    // Adding.
                    case .new(let draft):
                        // The editor for a new event.
                        EventEditor(model: model, draft: draft, isNew: true) { self.editor = nil }.id(editor.id)
                    // Changing.
                    case .edit(let draft):
                        // The editor for an existing event.
                        EventEditor(model: model, draft: draft, isNew: false) { self.editor = nil }.id(editor.id)
                    }
                }
                // Without access and without other sources, explain.
                if model.access != .granted && !model.hasRemoteSources {
                    // The prompt.
                    CalendarAccessView(
                        access: model.access, onRequest: onRequestAccess, onOpenSettings: onOpenSettings)
                } else {
                    // A slim note when only macOS's calendars are missing.
                    if model.access != .granted { accessNote }
                    // The agenda.
                    agenda(now: timeline.date)
                }
            }
        }
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Today's date, add, refresh and open Calendar.
    private var header: some View {
        // One row.
        HStack(spacing: 10) {
            // "Thursday 10 December".
            Text(model.now().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                // Header text.
                .font(theme.font(.header))
                // Primary.
                .foregroundStyle(theme.primary)
            // Push the buttons right.
            Spacer()
            // Add, when there's a calendar to add to.
            if model.access == .granted, let draft = model.newDraft() {
                // Plus.
                Button {
                    // Open the editor on a new event, or close it.
                    editor = editor == nil ? .new(draft) : nil
                } label: {
                    // The icon.
                    Image(systemName: "plus")
                }
                // Explained.
                .help(Text("New Event", bundle: .module))
            }
            // Refresh.
            Button(action: onRefresh) {
                // Pulses while refreshing (the turning effect needs macOS 15).
                Image(systemName: "arrow.clockwise")
                    // Pulse while busy.
                    .symbolEffect(.pulse, isActive: model.isRefreshing)
            }
            // Explained.
            .help(Text("Refresh", bundle: .module))
            // Open Calendar.
            Button {
                // Calendar itself.
                CalendarActions.openCalendarApp()
            } label: {
                // The icon.
                Image(systemName: "calendar")
            }
            // Explained.
            .help(Text("Open Calendar", bundle: .module))
        }
        // Plain icon buttons.
        .buttonStyle(.plain)
        // Secondary color.
        .foregroundStyle(theme.secondary)
    }

    /// A one-line note that macOS's calendars need access.
    private var accessNote: some View {
        // Text and button.
        HStack {
            // Why.
            Text("Your Mac's calendars need access.", bundle: .module)
                // Small.
                .font(theme.font(.caption))
                // Secondary.
                .foregroundStyle(theme.secondary)
            // Push the button right.
            Spacer()
            // Ask or open settings.
            Button(
                model.access == .denied
                    ? String(localized: "Open System Settings", bundle: .module)
                    : String(localized: "Allow Access", bundle: .module)
            ) {
                // The matching action.
                if model.access == .denied { onOpenSettings() } else { onRequestAccess() }
            }
            // Small.
            .controlSize(.small)
        }
    }

    /// The days, with today always shown and other empty days left out.
    /// - Parameter now: The moment.
    private func agenda(now: Date) -> some View {
        // The days.
        let agenda = model.agenda(days: days)
        // Scrolls when long.
        return ScrollView {
            // One section per day.
            LazyVStack(alignment: .leading, spacing: 4) {
                // Each day.
                ForEach(Array(agenda.enumerated()), id: \.element.id) { index, day in
                    // Today always; other days only with events.
                    if index == 0 || !day.allDay.isEmpty || !day.timed.isEmpty {
                        // The day.
                        daySection(day, isToday: index == 0, now: now)
                    }
                }
            }
        }
        // No scroll bars over the rows.
        .scrollIndicators(.never)
    }

    /// One day: heading, reminders (today), all-day events, timed events.
    /// - Parameters:
    ///   - day: The day.
    ///   - isToday: Whether it's today.
    ///   - now: The moment.
    @ViewBuilder
    private func daySection(_ day: AgendaDay, isToday: Bool, now: Date) -> some View {
        // The heading.
        Text(CalendarFormatting.dayTitle(day.day, calendar: model.calendar, now: now))
            // Small caps style.
            .font(theme.font(.caption).weight(.semibold))
            // Secondary.
            .foregroundStyle(theme.secondary)
            // Room above.
            .padding(.top, isToday ? 0 : 4)
        // Today's due reminders.
        if isToday {
            // The first few, unless the user asked for all.
            let visible = Self.visibleReminders(model.reminders, showsAll: showsAllReminders)
            // Each reminder.
            ForEach(visible.shown) { reminder in
                // The row.
                ReminderRow(reminder: reminder, now: now) { done in
                    // Mark it done.
                    Task { await model.complete(done) }
                }
            }
            // The rest, behind one button.
            if visible.hidden > 0 {
                // Shows them all.
                Button {
                    // Expand in place.
                    showsAllReminders = true
                } label: {
                    // "Show 4 more".
                    Text("Show \(visible.hidden) more", bundle: .module)
                        // Small.
                        .font(theme.font(.caption))
                        // Dimmed.
                        .foregroundStyle(theme.secondary)
                }
                // No button chrome.
                .buttonStyle(.plain)
            }
        }
        // All-day events, then timed ones.
        ForEach(day.allDay + day.timed) { event in
            // The row.
            EventRow(
                event: event, now: now,
                onEdit: { event in
                    // Open the editor on it.
                    if let draft = model.draft(editing: event) { editor = .edit(draft) }
                },
                onDelete: { event in
                    // Delete it.
                    Task { await model.delete(event) }
                })
        }
        // An empty today.
        if isToday && day.allDay.isEmpty && day.timed.isEmpty && model.reminders.isEmpty {
            // Nothing planned.
            Text("Nothing else today.", bundle: .module)
                // Small.
                .font(theme.font(.caption))
                // Faint.
                .foregroundStyle(theme.subtle)
        }
    }
}
