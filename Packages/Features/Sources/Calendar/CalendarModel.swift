// Foundation provides dates.
import Foundation
// NotchKit provides the settings store.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// One day of the agenda.
struct AgendaDay: Identifiable, Equatable {
    /// The day's first moment.
    let day: Date
    /// Its all-day events.
    let allDay: [CalendarEvent]
    /// Its timed events, by start.
    let timed: [CalendarEvent]

    /// Identified by the day.
    var id: Date {
        // One entry per day.
        day
    }
}

/// Everything the Calendar feature shows, merged from macOS's calendars and the remote sources
/// (CAL-01, CAL-03), plus the rules for what the island and the alert show when (CAL-04, CAL-05).
@MainActor
@Observable
final class CalendarModel {
    /// An event that lasts longer than this only counts down to its start, as an all-day event does (CAL-04).
    nonisolated static let longestOnIsland: TimeInterval = 12 * 3_600
    /// How long an event that ended can wait on the island to be dismissed.
    nonisolated static let longestAfterEnd: TimeInterval = 86_400

    /// The user's macOS calendars.
    @ObservationIgnored let store: any CalendarStoring
    /// The .ics and CalDAV sources.
    @ObservationIgnored let remote: RemoteCalendars
    /// Typed preferences.
    @ObservationIgnored let settings: SettingsStore
    /// The clock; tests replace it.
    @ObservationIgnored var now: () -> Date = { Date() }
    /// The calendar for day arithmetic.
    @ObservationIgnored var calendar = Calendar.current

    /// Whether events may be read.
    private(set) var access: CalendarAccess = .notDetermined
    /// Whether reminders may be read.
    private(set) var reminderAccess: CalendarAccess = .notDetermined
    /// macOS's calendars.
    private(set) var systemCalendars: [CalendarInfo] = []
    /// The calendar new events go to by default.
    private(set) var defaultCalendarID: String?
    /// Due reminders, shown inline (CAL-01).
    private(set) var reminders: [DueReminder] = []
    /// Every shown event in the window, by start.
    private(set) var events: [CalendarEvent] = []
    /// The last remote fetch's result.
    private(set) var remoteResult = RemoteCalendarResult()
    /// When the remote sources were last fetched.
    private(set) var lastRemoteRefresh: Date?
    /// Whether a refresh is running, for the refresh button.
    private(set) var isRefreshing = false
    /// Events the user joined or dismissed from the island; they don't come back (CAL-04).
    private(set) var dismissed: DismissedEvents
    /// Events whose full-screen alert already showed (CAL-05).
    var alertedIDs: Set<String> = []
    /// The last failed change, shown under the editor until the next one.
    var lastError: String?

    /// macOS's events in the window, before filtering.
    @ObservationIgnored private var systemEvents: [CalendarEvent] = []

    /// Creates the model; nothing is read until a refresh.
    /// - Parameters:
    ///   - store: The macOS calendars.
    ///   - remote: The .ics and CalDAV sources.
    ///   - settings: Typed preferences.
    init(store: any CalendarStoring, remote: RemoteCalendars, settings: SettingsStore) {
        // Keep the store.
        self.store = store
        // Keep the remote sources.
        self.remote = remote
        // Keep the settings.
        self.settings = settings
        // What was dismissed before the app restarted.
        dismissed = DismissedEvents(stored: settings[CalendarSettings.islandDismissed])
    }

    /// Every calendar, macOS's first.
    var allCalendars: [CalendarInfo] {
        // System, then remote.
        systemCalendars + remoteResult.calendars
    }

    /// The saved .ics subscriptions.
    var subscriptions: [ICSSubscription] {
        // Decode the setting.
        JSONSetting.decode([ICSSubscription].self, from: settings[CalendarSettings.subscriptions])
    }

    /// The saved CalDAV accounts.
    var accounts: [CalDAVAccount] {
        // Decode the setting.
        JSONSetting.decode([CalDAVAccount].self, from: settings[CalendarSettings.caldavAccounts])
    }

    /// Whether any remote source exists (the remote refresh timer runs only then).
    var hasRemoteSources: Bool {
        // Either kind.
        !subscriptions.isEmpty || !accounts.isEmpty
    }

    /// The window fetched: from the start of this month (or yesterday, if earlier) to six weeks
    /// ahead, enough for the agenda, the month card and the menu.
    func window() -> DateInterval {
        // Today's first moment.
        let today = calendar.startOfDay(for: now())
        // The first of this month.
        let monthStart = calendar.dateInterval(of: .month, for: today)?.start ?? today
        // Yesterday.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        // Six weeks ahead.
        let end = calendar.date(byAdding: .day, value: 42, to: today) ?? today
        // The earlier start.
        return DateInterval(start: min(monthStart, yesterday), end: end)
    }

    /// Re-reads macOS's calendars and reminders.
    func refreshSystem() async {
        // The current permission states.
        access = await store.eventAccess()
        // Reminders too.
        reminderAccess = await store.reminderAccess()
        // Events, when allowed.
        if access == .granted {
            // The calendars.
            systemCalendars = await store.calendars()
            // The default calendar.
            defaultCalendarID = await store.defaultCalendarID()
            // The events.
            systemEvents = await store.events(in: window())
        } else {
            // Nothing to show.
            systemCalendars = []
            // No events.
            systemEvents = []
        }
        // Reminders due by the end of today, when allowed and wanted.
        if reminderAccess == .granted && settings[CalendarSettings.showReminders] {
            // Tomorrow's first moment.
            let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now())) ?? now()
            // Fetch.
            reminders = await store.dueReminders(through: endOfToday).sorted {
                // Overdue first, undated last.
                ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture)
            }
        } else {
            // None.
            reminders = []
        }
        // Merge and filter.
        rebuild()
    }

    /// Re-fetches the .ics and CalDAV sources.
    func refreshRemote() async {
        // No sources, nothing to fetch (and no network at all).
        guard hasRemoteSources else {
            // Forget old results.
            remoteResult = RemoteCalendarResult()
            // Merge and filter.
            rebuild()
            // Done.
            return
        }
        // Show progress.
        isRefreshing = true
        // Fetch every source.
        remoteResult = await remote.fetch(subscriptions: subscriptions, accounts: accounts, interval: window())
        // Remember when.
        lastRemoteRefresh = now()
        // Done.
        isRefreshing = false
        // Merge and filter.
        rebuild()
    }

    /// Re-reads everything.
    func refreshAll() async {
        // macOS first: it's local and quick.
        await refreshSystem()
        // Then the network sources.
        await refreshRemote()
    }

    /// Merges system and remote events, drops hidden calendars and (unless wanted) declined events.
    func rebuild() {
        // Hidden calendars.
        let hidden = Set(settings[CalendarSettings.hiddenCalendars])
        // Whether declined events show.
        let showDeclined = settings[CalendarSettings.showDeclined]
        // Merge, filter and sort.
        let merged = (systemEvents + remoteResult.events).filter { event in
            // Not hidden, and not declined unless wanted.
            !hidden.contains(event.calendarID) && (showDeclined || !event.isDeclined)
        }.sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        // Only write real changes, so views don't redraw for nothing.
        if merged != events { events = merged }
    }

    /// The agenda: one entry per day from today, all-day events first (CAL-01).
    /// - Parameter count: How many days.
    func agenda(days count: Int) -> [AgendaDay] {
        // Today's first moment.
        let today = calendar.startOfDay(for: now())
        // Each day.
        return (0..<max(count, 1)).compactMap { offset in
            // The day.
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                let next = calendar.date(byAdding: .day, value: 1, to: day)
            else { return nil }
            // Events touching the day.
            let touching = events.filter {
                $0.start < next && ($0.end > day || ($0.end == $0.start && $0.start >= day))
            }
            // Split into all-day and timed.
            return AgendaDay(
                day: day, allDay: touching.filter(\.isAllDay), timed: touching.filter { !$0.isAllDay })
        }
    }

    /// Whether a day has any event, for the month grid's dots.
    /// - Parameter day: Any moment in the day.
    func hasEvents(on day: Date) -> Bool {
        // The day's bounds.
        let start = calendar.startOfDay(for: day)
        // Its end.
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else { return false }
        // Any event touching it.
        return events.contains { $0.start < end && $0.end > start }
    }

    /// Timed events that haven't ended, not declined, earliest first: what "Up Next" shows.
    /// - Parameter limit: The most to return.
    func upNext(limit: Int) -> [CalendarEvent] {
        // The moment.
        let current = now()
        // Timed, not over, not declined.
        return Array(events.filter { !$0.isAllDay && !$0.isDeclined && $0.end > current }.prefix(limit))
    }

    /// What comes next, for whoever shows or opens a single event: the menu bar's title and the shortcuts. In the
    /// island's order, and without long events that are running, which would hide every meeting for days.
    func nextEvents() -> [CalendarEvent] {
        // The moment.
        let current = now()
        // Everything that isn't over.
        return inTurn(upNext(limit: .max).filter { $0.start > current || !isLong($0) }, at: current)
    }

    /// The meeting the Join shortcut opens: the one on the island, else the next one with a link.
    func eventToJoin() -> CalendarEvent? {
        // What the user sees, if it can be joined.
        if let shown = islandEvent(), shown.meetingLink != nil { return shown }
        // One of the next few; a meeting far ahead isn't meant.
        return nextEvents().prefix(10).first { $0.meetingLink != nil }
    }

    /// The event the closed island shows now, if any (CAL-04): of the timed events whose countdown has started
    /// and that the island hasn't let go of yet, the one whose turn it is.
    func islandEvent() -> CalendarEvent? {
        // Off, nothing.
        guard settings[CalendarSettings.islandEnabled] else { return nil }
        // The moment.
        let current = now()
        // The lead time.
        let lead = TimeInterval(settings[CalendarSettings.islandLeadMinutes] * 60)
        // When the island lets go.
        let ending = settings[CalendarSettings.islandEnd]
        // All that qualify.
        let candidates = events.filter { event in
            // Timed, not declined.
            guard !event.isAllDay, !event.isDeclined else { return false }
            // The countdown has started.
            guard current >= event.start.addingTimeInterval(-lead) else { return false }
            // And hasn't been let go of. A long event goes at its start, whatever the user chose.
            switch isLong(event) ? .atStart : ending {
            // Gone at the start.
            case .atStart: guard current < event.start else { return false }
            // Gone at the end.
            case .atEnd: guard current < event.end else { return false }
            // Stays until dismissed, but not for events that ended over a day ago.
            case .untilDismissed:
                guard current < event.end.addingTimeInterval(Self.longestAfterEnd) else { return false }
            }
            // Not dismissed.
            return !dismissed.contains(event)
        }
        // Whose turn it is.
        return inTurn(candidates, at: current).first
    }

    /// Whether an event is too long to stay on the island while it runs.
    /// - Parameter event: The event.
    func isLong(_ event: CalendarEvent) -> Bool {
        // The Mac's time zone.
        let zone = calendar.timeZone
        // How far the clock was moved while the event runs. Counted by the clock on the wall, as calendars show
        // it, a night from 20:00 to 8:00 has 12 hours, also when summer time ends in it.
        let moved = zone.secondsFromGMT(for: event.end) - zone.secondsFromGMT(for: event.start)
        // Exactly the limit isn't long yet.
        return event.end.timeIntervalSince(event.start) + TimeInterval(moved) > Self.longestOnIsland
    }

    /// Puts events in the order in which they get a place that only one can have.
    ///
    /// A meeting whose countdown has started goes first, the soonest one before the others. Then those that are
    /// running, the last one to start first, so nothing changes at the moment a meeting begins. Then those further
    /// ahead. Those that are over come last, and the last one to end is the first of them, for the same reason.
    /// - Parameters:
    ///   - events: The events, by start. Those with an equal claim stay in this order.
    ///   - current: The moment.
    private func inTurn(_ events: [CalendarEvent], at current: Date) -> [CalendarEvent] {
        // The lead time.
        let lead = TimeInterval(settings[CalendarSettings.islandLeadMinutes] * 60)
        // Which group an event is in, then its place there; the lowest goes first.
        func turn(of event: CalendarEvent) -> (Int, TimeInterval, TimeInterval) {
            // Its start, in seconds.
            let start = event.start.timeIntervalSince1970
            // Still ahead: counting down already, or later than anything that's running.
            if current < event.start { return (current >= event.start.addingTimeInterval(-lead) ? 0 : 2, start, 0) }
            // Running.
            if current < event.end { return (1, -start, 0) }
            // Over.
            return (3, -event.end.timeIntervalSince1970, -start)
        }
        // Sorting keeps the order of equals.
        return events.sorted { turn(of: $0) < turn(of: $1) }
    }

    /// Lets go of an event for good: it was dismissed or joined.
    /// - Parameter event: The event.
    func dismiss(_ event: CalendarEvent) {
        // Remember it.
        dismissed.insert(event)
        // Also after a restart.
        storeDismissed()
    }

    /// Forgets the dismissed events that can't come back.
    func tidyDismissed() {
        // By their dates.
        dismissed.tidy(events: events, now: now())
        // And in the settings.
        storeDismissed()
    }

    /// Writes down what was dismissed; nothing is written when nothing changed.
    private func storeDismissed() {
        // The list, or no setting at all.
        if let stored = dismissed.stored {
            // Written.
            settings[CalendarSettings.islandDismissed] = stored
        } else {
            // Taken away.
            settings.reset(CalendarSettings.islandDismissed)
        }
    }

    /// Events whose full-screen alert is due now and hasn't shown yet (CAL-05).
    func dueAlerts() -> [CalendarEvent] {
        // Off, nothing.
        guard settings[CalendarSettings.alertEnabled] else { return [] }
        // The moment.
        let current = now()
        // How early.
        let lead = TimeInterval(settings[CalendarSettings.alertMinutesBefore] * 60)
        // Whether a link is needed.
        let needsLink = settings[CalendarSettings.alertOnlyWithLink]
        // Timed, not declined, not alerted, in the alert's window (from the lead time to five
        // minutes after the start, so a Mac waking just after the start still alerts).
        return events.filter { event in
            // The basics.
            !event.isAllDay && !event.isDeclined && !alertedIDs.contains(event.id)
                // A link when required.
                && (!needsLink || event.meetingLink != nil)
                // In the window.
                && current >= event.start.addingTimeInterval(-lead)
                && current < event.start.addingTimeInterval(300)
        }
    }

    /// The next moment anything shown changes: a countdown or alert starting, an event starting or
    /// ending. The feature sets one timer for it instead of polling.
    func nextChange() -> Date? {
        // The moment.
        let current = now()
        // The lead times.
        let islandLead = TimeInterval(settings[CalendarSettings.islandLeadMinutes] * 60)
        // Alert lead.
        let alertLead = TimeInterval(settings[CalendarSettings.alertMinutesBefore] * 60)
        // Whether events stay on the island after their end.
        let staysAfterEnd = settings[CalendarSettings.islandEnd] == .untilDismissed
        // Every interesting moment of timed events in the next two days.
        let horizon = current.addingTimeInterval(2 * 86_400)
        // Collect them.
        let moments = events.filter { !$0.isAllDay && !$0.isDeclined }.flatMap { event in
            // Countdown, alert, start, end, the alert window's close.
            [
                event.start.addingTimeInterval(-islandLead), event.start.addingTimeInterval(-alertLead), event.start,
                event.end, event.start.addingTimeInterval(300),
            ]
                // And when the island lets go of one that nobody dismissed.
                + (staysAfterEnd ? [event.end.addingTimeInterval(Self.longestAfterEnd)] : [])
        }
        // The earliest still ahead.
        let next = moments.filter { $0 > current && $0 < horizon }.min()
        // Midnight also changes the agenda's days.
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: current))
        // Whichever is sooner.
        return [next, midnight].compactMap { $0 }.min()
    }

    // MARK: Changes (CAL-02)

    /// macOS calendars that take new events, for the editor's picker.
    var writableCalendars: [CalendarInfo] {
        // Only system calendars that allow changes; remote ones are read-only.
        systemCalendars.filter { $0.source == .system && $0.allowsNewEvents }
    }

    /// The calendar new events go to: the chosen default if still writable, else macOS's default.
    var calendarForNewEvents: String? {
        // The user's choice.
        let chosen = settings[CalendarSettings.defaultCalendar]
        // Still there and writable.
        if writableCalendars.contains(where: { $0.id == chosen }) { return chosen }
        // macOS's default, if writable, else the first writable one.
        return writableCalendars.first { $0.id == defaultCalendarID }?.id ?? writableCalendars.first?.id
    }

    /// Reads a typed line into a new event (title, date, time and length).
    /// - Parameter text: What the user typed.
    func parse(_ text: String) -> ParsedEvent? {
        // The default length.
        let length = TimeInterval(max(settings[CalendarSettings.defaultDuration], 5) * 60)
        // Parse against the model's clock and calendar.
        return NaturalLanguageEvent.parse(text, now: now(), defaultDuration: length, calendar: calendar)
    }

    /// A draft for a new event from a parsed line.
    /// - Parameter parsed: The parsed line.
    func draft(from parsed: ParsedEvent) -> EventDraft? {
        // Somewhere to put it.
        guard let calendarID = calendarForNewEvents else { return nil }
        // The draft.
        return EventDraft(
            systemIdentifier: nil, title: parsed.title, start: parsed.start, end: parsed.end,
            isAllDay: parsed.isAllDay, calendarID: calendarID, location: nil, notes: nil)
    }

    /// A blank draft for a new event: the next full hour, the default length, the default calendar.
    func newDraft() -> EventDraft? {
        // Somewhere to put it.
        guard let calendarID = calendarForNewEvents else { return nil }
        // The next full hour.
        let start =
            calendar.nextDate(after: now(), matching: DateComponents(minute: 0), matchingPolicy: .nextTime) ?? now()
        // The default length.
        let length = TimeInterval(max(settings[CalendarSettings.defaultDuration], 5) * 60)
        // The draft.
        return EventDraft(
            systemIdentifier: nil, title: "", start: start, end: start.addingTimeInterval(length), isAllDay: false,
            calendarID: calendarID)
    }

    /// A draft for changing an existing event; nil unless it may be changed here.
    /// - Parameter event: The event.
    func draft(editing event: CalendarEvent) -> EventDraft? {
        // Only one-off events in writable system calendars.
        guard event.isEditable, let identifier = event.systemIdentifier else { return nil }
        // The draft.
        return EventDraft(
            systemIdentifier: identifier, title: event.title, start: event.start, end: event.end,
            isAllDay: event.isAllDay, calendarID: event.calendarID, location: event.location, notes: event.notes)
    }

    /// Saves a draft and re-reads the calendars.
    /// - Parameter draft: The event.
    /// - Returns: Whether it saved.
    @discardableResult
    func save(_ draft: EventDraft) async -> Bool {
        // A title is required.
        let title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing to save without one.
        guard !title.isEmpty else {
            // Explain.
            lastError = String(localized: "Give the event a title.", bundle: .texts)
            // Not saved.
            return false
        }
        // The end can't come before the start.
        guard draft.end >= draft.start else {
            // Explain.
            lastError = String(localized: "The event ends before it starts.", bundle: .texts)
            // Not saved.
            return false
        }
        // The trimmed draft.
        var cleaned = draft
        // Trimmed title.
        cleaned.title = title
        // Save it.
        do {
            // Through the store.
            _ = try await store.save(cleaned)
            // No error any more.
            lastError = nil
        } catch {
            // Explain.
            lastError = error.localizedDescription
            // Not saved.
            return false
        }
        // Show the change.
        await refreshSystem()
        // Saved.
        return true
    }

    /// Deletes a one-off event and re-reads the calendars.
    /// - Parameter event: The event.
    /// - Returns: Whether it was deleted.
    @discardableResult
    func delete(_ event: CalendarEvent) async -> Bool {
        // Only events that may be changed here.
        guard event.isEditable, let identifier = event.systemIdentifier else { return false }
        // Delete it.
        do {
            // Through the store.
            try await store.deleteEvent(systemIdentifier: identifier)
            // No error any more.
            lastError = nil
        } catch {
            // Explain.
            lastError = error.localizedDescription
            // Not deleted.
            return false
        }
        // Show the change.
        await refreshSystem()
        // Deleted.
        return true
    }

    /// Marks a due reminder done and re-reads the list.
    /// - Parameter reminder: The reminder.
    func complete(_ reminder: DueReminder) async {
        // Hide it at once so the click feels instant.
        reminders.removeAll { $0.id == reminder.id }
        // Mark it done.
        do {
            // Through the store.
            try await store.completeReminder(id: reminder.id)
        } catch {
            // Explain.
            lastError = error.localizedDescription
        }
        // Re-read.
        await refreshSystem()
    }
}
