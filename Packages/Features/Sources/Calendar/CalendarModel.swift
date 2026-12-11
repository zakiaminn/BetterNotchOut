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
    var dismissedIDs: Set<String> = []
    /// Events whose full-screen alert already showed (CAL-05).
    var alertedIDs: Set<String> = []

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

    /// The event the closed island shows now, if any (CAL-04): the first timed event whose
    /// countdown has started and that the island hasn't let go of yet.
    func islandEvent() -> CalendarEvent? {
        // Off, nothing.
        guard settings[CalendarSettings.islandEnabled] else { return nil }
        // The moment.
        let current = now()
        // The lead time.
        let lead = TimeInterval(settings[CalendarSettings.islandLeadMinutes] * 60)
        // When the island lets go.
        let ending = settings[CalendarSettings.islandEnd]
        // The first that qualifies.
        return events.first { event in
            // Timed, not declined, not dismissed.
            guard !event.isAllDay, !event.isDeclined, !dismissedIDs.contains(event.id) else { return false }
            // The countdown has started.
            guard current >= event.start.addingTimeInterval(-lead) else { return false }
            // And hasn't been let go of.
            switch ending {
            // Gone at the start.
            case .atStart: return current < event.start
            // Gone at the end.
            case .atEnd: return current < event.end
            // Stays until dismissed, but not for events that ended over a day ago.
            case .untilDismissed: return current < event.end.addingTimeInterval(86_400)
            }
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
    /// ending. The feature sets one timer for it instead of polling (PRD rule 1).
    func nextChange() -> Date? {
        // The moment.
        let current = now()
        // The lead times.
        let islandLead = TimeInterval(settings[CalendarSettings.islandLeadMinutes] * 60)
        // Alert lead.
        let alertLead = TimeInterval(settings[CalendarSettings.alertMinutesBefore] * 60)
        // Every interesting moment of timed events in the next two days.
        let horizon = current.addingTimeInterval(2 * 86_400)
        // Collect them.
        let moments = events.filter { !$0.isAllDay && !$0.isDeclined }.flatMap { event in
            // Countdown, alert, start, end, the alert window's close.
            [
                event.start.addingTimeInterval(-islandLead), event.start.addingTimeInterval(-alertLead), event.start,
                event.end, event.start.addingTimeInterval(300),
            ]
        }
        // The earliest still ahead.
        let next = moments.filter { $0 > current && $0 < horizon }.min()
        // Midnight also changes the agenda's days.
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: current))
        // Whichever is sooner.
        return [next, midnight].compactMap { $0 }.min()
    }
}
