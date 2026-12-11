// Foundation provides dates and UserDefaults.
import Foundation
// NotchKit provides the settings store and fake fetchers.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides the unfair lock.
import os

// The feature under test.
@testable import Calendar

/// A stand-in for macOS's calendars: the tests never read or touch the owner's real calendars.
actor FakeCalendarStore: CalendarStoring {
    /// The access answer for events.
    var events: CalendarAccess
    /// The access answer for reminders.
    var remindersAccess: CalendarAccess
    /// The calendars it claims to have.
    var calendarList: [CalendarInfo]
    /// The events it holds.
    var stored: [CalendarEvent]
    /// The reminders it holds.
    var reminderList: [DueReminder]
    /// Drafts saved, in order.
    var saved: [EventDraft] = []
    /// Identifiers deleted, in order.
    var deleted: [String] = []
    /// Reminders completed, in order.
    var completed: [String] = []

    /// Creates the fake.
    /// - Parameters:
    ///   - access: Whether events may be read.
    ///   - reminderAccess: Whether reminders may be read.
    ///   - calendars: Its calendars.
    ///   - events: Its events.
    ///   - reminders: Its reminders.
    init(
        access: CalendarAccess = .granted, reminderAccess: CalendarAccess = .granted, calendars: [CalendarInfo] = [],
        events: [CalendarEvent] = [], reminders: [DueReminder] = []
    ) {
        // Keep the event access.
        self.events = access
        // Keep the reminder access.
        self.remindersAccess = reminderAccess
        // Keep the calendars.
        self.calendarList = calendars
        // Keep the events.
        self.stored = events
        // Keep the reminders.
        self.reminderList = reminders
    }

    /// Answers the event access.
    func eventAccess() async -> CalendarAccess {
        // As set.
        events
    }

    /// Answers the reminder access.
    func reminderAccess() async -> CalendarAccess {
        // As set.
        remindersAccess
    }

    /// The calendars.
    func calendars() async -> [CalendarInfo] {
        // As set.
        calendarList
    }

    /// The first writable calendar.
    func defaultCalendarID() async -> String? {
        // The first that takes events.
        calendarList.first(where: \.allowsNewEvents)?.id
    }

    /// Events overlapping the interval.
    /// - Parameter interval: The window.
    func events(in interval: DateInterval) async -> [CalendarEvent] {
        // Overlapping only.
        stored.filter { $0.start < interval.end && $0.end > interval.start }
    }

    /// Reminders due by a date, or undated.
    /// - Parameter date: The limit.
    func dueReminders(through date: Date) async -> [DueReminder] {
        // Due by then, or with no date.
        reminderList.filter { ($0.due ?? .distantPast) <= date }
    }

    /// Records a draft and hands back an identifier.
    /// - Parameter draft: The event.
    func save(_ draft: EventDraft) async throws -> String {
        // Record it.
        saved.append(draft)
        // A made-up identifier.
        return draft.systemIdentifier ?? "fake-\(saved.count)"
    }

    /// Records a deletion.
    /// - Parameter systemIdentifier: The event.
    func deleteEvent(systemIdentifier: String) async throws {
        // Unknown events can't be deleted.
        guard stored.contains(where: { $0.systemIdentifier == systemIdentifier }) else {
            // Like EventKit.
            throw CalendarStoreError.notFound
        }
        // Record it.
        deleted.append(systemIdentifier)
        // And drop it.
        stored.removeAll { $0.systemIdentifier == systemIdentifier }
    }

    /// Records a completion.
    /// - Parameter id: The reminder.
    func completeReminder(id: String) async throws {
        // Record it.
        completed.append(id)
        // And drop it.
        reminderList.removeAll { $0.id == id }
    }
}

/// The calendar model's rules: merging, filtering, the agenda, the island, the alert and the one
/// timer that replaces polling (CAL-01, CAL-04, CAL-05).
@MainActor
@Suite("Calendar model")
struct CalendarModelTests {
    /// A fixed "now": Thursday 10 December 2026, 10:00 in Berlin.
    let now: Date
    /// Berlin's Gregorian calendar.
    let calendar: Calendar

    /// Builds the fixed clock.
    init() {
        // Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        // In Berlin.
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin") ?? .gmt
        // Keep it.
        self.calendar = calendar
        // 10 Dec 2026, 10:00.
        now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 10)) ?? .distantPast
    }

    /// A throwaway settings store.
    func makeSettings() -> SettingsStore {
        // A unique suite name.
        let suiteName = "CalendarModelTests.\(UUID().uuidString)"
        // Fresh suites always exist; standard only avoids a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// A model over a fake store, on the fixed clock.
    /// - Parameters:
    ///   - store: The fake.
    ///   - settings: The settings.
    ///   - http: Answers for remote sources.
    ///   - secrets: The secret store.
    func makeModel(
        _ store: FakeCalendarStore, settings: SettingsStore,
        http: any HTTPFetching = FixtureFetcher(respond: { _ in nil }),
        secrets: any SecretStore = MemorySecretStore()
    ) -> CalendarModel {
        // The model.
        let model = CalendarModel(
            store: store, remote: RemoteCalendars(http: http, secrets: secrets), settings: settings)
        // On the fixed clock.
        let fixed = now
        // Return it.
        model.now = { fixed }
        // Berlin days.
        model.calendar = calendar
        // Ready.
        return model
    }

    /// A calendar for fixtures.
    /// - Parameter id: Its ID.
    func info(_ id: String) -> CalendarInfo {
        // Writable, system.
        CalendarInfo(
            id: id, title: id, accountTitle: "Local", colorHex: "#FF0000", source: .system, allowsNewEvents: true)
    }

    /// An event starting some minutes from now.
    /// - Parameters:
    ///   - title: Its title.
    ///   - minutes: Minutes from now to its start.
    ///   - length: Its length in minutes.
    ///   - calendarID: Its calendar.
    ///   - link: Whether it has a meeting link.
    ///   - declined: Whether it was declined.
    ///   - allDay: Whether it lasts all day.
    func event(
        _ title: String, in minutes: Double, length: Double = 30, calendarID: String = "work", link: Bool = false,
        declined: Bool = false, allDay: Bool = false
    ) -> CalendarEvent {
        // Its start.
        let start = now.addingTimeInterval(minutes * 60)
        // The fixture link, when wanted.
        let meeting = link ? URL(string: "https://zoom.us/j/123").map { MeetingLink(service: .zoom, url: $0) } : nil
        // Build it.
        return CalendarEvent(
            id: "system:\(title)", title: title, start: start, end: start.addingTimeInterval(length * 60),
            isAllDay: allDay, location: nil, notes: nil, url: meeting?.url, calendarID: calendarID,
            calendarTitle: calendarID, colorHex: nil, source: .system, systemIdentifier: title, isEditable: true,
            isDeclined: declined, meetingLink: meeting)
    }

    /// Up Next counts down today, and names the day for later events instead of counting hours.
    @Test func upNextLineNamesLaterDays() {
        // In 25 minutes: the time and a countdown.
        let standup = event("Standup", in: 25)
        // The line for it.
        let soon = CalendarFormatting.upNextLine(for: standup, now: now, calendar: calendar)
        // Ends with the countdown, however this Mac's language writes minutes.
        #expect(soon.hasSuffix(" · \(CalendarFormatting.countdown(to: standup, now: now))"))
        // Tomorrow at 9:00.
        let tomorrow = CalendarFormatting.upNextLine(for: event("Review", in: 23 * 60), now: now, calendar: calendar)
        // Named, not counted.
        #expect(tomorrow.hasPrefix("Tomorrow · "))
        // Sunday at 1:00, 63 hours away.
        let later = event("Lecture", in: 63 * 60)
        // The line for it.
        let line = CalendarFormatting.upNextLine(for: later, now: now, calendar: calendar)
        // The weekday in Berlin.
        let weekday = later.start.formatted(
            Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide))
        // Starts with the weekday and has no countdown.
        #expect(line.hasPrefix("\(weekday) · ") && !line.contains(" in "))
        // Ten days out: the month and day instead of a weekday.
        let far = CalendarFormatting.dayName(now.addingTimeInterval(10 * 86_400), calendar: calendar, now: now)
        // Not a weekday name.
        #expect(far != weekday && !far.isEmpty)
        // Running: how long is left.
        let call = event("Call", in: -5, length: 30)
        // The line for it.
        let running = CalendarFormatting.upNextLine(for: call, now: now, calendar: calendar)
        // Ends with the time left, which differs from the countdown to a start.
        #expect(running.hasSuffix(" · \(CalendarFormatting.countdown(to: call, now: now))"))
        // And it is the "left" form, not "in".
        #expect(CalendarFormatting.countdown(to: call, now: now) != CalendarFormatting.countdown(to: standup, now: now))
    }

    /// A long due list shows three reminders and counts the rest until the user asks for all of them.
    @Test func limitsDueReminders() {
        // Five overdue reminders.
        let reminders = (1...5).map { index in
            // One an hour further back each.
            DueReminder(
                id: "r\(index)", title: "Reminder \(index)", due: now.addingTimeInterval(Double(-index) * 3600),
                hasTime: true, listTitle: "Home", colorHex: nil)
        }
        // Collapsed.
        let collapsed = CalendarTabView.visibleReminders(reminders, showsAll: false)
        // The first three, in order.
        #expect(collapsed.shown.map(\.id) == ["r1", "r2", "r3"])
        // Two behind "Show more".
        #expect(collapsed.hidden == 2)
        // Expanded: all five.
        #expect(CalendarTabView.visibleReminders(reminders, showsAll: true).shown.count == 5)
        // Three fit without a button.
        #expect(CalendarTabView.visibleReminders(Array(reminders.prefix(3)), showsAll: false).hidden == 0)
    }

    /// Without access, nothing is read and the model says so.
    @Test func withoutAccessShowsNothing() async {
        // A store that refuses.
        let store = FakeCalendarStore(
            access: .denied, reminderAccess: .notDetermined, calendars: [info("work")],
            events: [event("Standup", in: 5)])
        // The model.
        let model = makeModel(store, settings: makeSettings())
        // Refresh.
        await model.refreshAll()
        // Denied.
        #expect(model.access == .denied)
        // Not asked yet.
        #expect(model.reminderAccess == .notDetermined)
        // Nothing shown.
        #expect(model.events.isEmpty && model.systemCalendars.isEmpty && model.reminders.isEmpty)
    }

    /// Hidden calendars and declined events drop out; turning declined events on brings them back.
    @Test func hidesCalendarsAndDeclined() async {
        // Three events in two calendars, one declined.
        let store = FakeCalendarStore(
            calendars: [info("work"), info("home")],
            events: [
                event("Standup", in: 5), event("Gym", in: 60, calendarID: "home"),
                event("Optional", in: 120, declined: true),
            ])
        // The settings.
        let settings = makeSettings()
        // Hide "home".
        settings[CalendarSettings.hiddenCalendars] = ["home"]
        // The model.
        let model = makeModel(store, settings: settings)
        // Refresh.
        await model.refreshAll()
        // Only the standup.
        #expect(model.events.map(\.title) == ["Standup"])
        // Show declined events.
        settings[CalendarSettings.showDeclined] = true
        // Re-filter.
        model.rebuild()
        // The declined one is back.
        #expect(model.events.map(\.title) == ["Standup", "Optional"])
        // The default calendar is the first writable one.
        #expect(model.defaultCalendarID == "work")
    }

    /// The agenda puts all-day events first and spreads a multi-day event across its days.
    @Test func agendaSplitsDays() async {
        // Today's first moment.
        let today = calendar.startOfDay(for: now)
        // A two-day all-day event from today.
        var trip = event("Trip", in: 0, allDay: true)
        // Starts at midnight.
        trip.start = today
        // Ends two days later.
        trip.end = calendar.date(byAdding: .day, value: 2, to: today) ?? today
        // A store with it and two timed events, one tomorrow.
        let store = FakeCalendarStore(
            calendars: [info("work")], events: [event("Review", in: 120), trip, event("Lunch", in: 26 * 60)])
        // The model.
        let model = makeModel(store, settings: makeSettings())
        // Refresh.
        await model.refreshAll()
        // Three days.
        let days = model.agenda(days: 3)
        // Today: the trip and the review.
        #expect(days[0].allDay.map(\.title) == ["Trip"] && days[0].timed.map(\.title) == ["Review"])
        // Tomorrow: the trip and lunch.
        #expect(days[1].allDay.map(\.title) == ["Trip"] && days[1].timed.map(\.title) == ["Lunch"])
        // The day after: nothing.
        #expect(days[2].allDay.isEmpty && days[2].timed.isEmpty)
        // The month grid's dots.
        #expect(model.hasEvents(on: now) && !model.hasEvents(on: days[2].day))
    }

    /// The island picks up an event at the lead time, lets go when it should, and forgets dismissed ones.
    @Test func islandFollowsLeadAndEnd() async {
        // One event 8 minutes ahead, one 40 minutes ahead.
        let store = FakeCalendarStore(
            calendars: [info("work")], events: [event("Standup", in: 8), event("Planning", in: 40)])
        // The settings.
        let settings = makeSettings()
        // The model.
        let model = makeModel(store, settings: settings)
        // Refresh.
        await model.refreshAll()
        // Default lead is 10 minutes: the standup shows.
        #expect(model.islandEvent()?.title == "Standup")
        // With a 5-minute lead, nothing yet.
        settings[CalendarSettings.islandLeadMinutes] = 5
        // Nothing.
        #expect(model.islandEvent() == nil)
        // Back to 10.
        settings[CalendarSettings.islandLeadMinutes] = 10
        // Dismiss the standup.
        model.dismissedIDs.insert("system:Standup")
        // Planning is 40 minutes away: still nothing.
        #expect(model.islandEvent() == nil)
        // Turned off, nothing either way.
        settings[CalendarSettings.islandEnabled] = false
        // Nothing.
        #expect(model.islandEvent() == nil)
    }

    /// "At start" lets go at the start, "at end" at the end, "until dismissed" keeps it.
    @Test func islandEndModes() async {
        // An event that started 5 minutes ago and runs 30.
        let store = FakeCalendarStore(calendars: [info("work")], events: [event("Running", in: -5)])
        // The settings.
        let settings = makeSettings()
        // The model.
        let model = makeModel(store, settings: settings)
        // Refresh.
        await model.refreshAll()
        // Default "at end": still showing.
        #expect(model.islandEvent()?.title == "Running")
        // "At start": gone.
        settings[CalendarSettings.islandEnd] = .atStart
        // Gone.
        #expect(model.islandEvent() == nil)
        // "Until dismissed", an hour after it ended.
        settings[CalendarSettings.islandEnd] = .untilDismissed
        // Move the clock past the end.
        let later = now.addingTimeInterval(60 * 60)
        // Use it.
        model.now = { later }
        // Still showing.
        #expect(model.islandEvent()?.title == "Running")
    }

    /// The alert needs to be on, waits for the lead, needs a link when asked, and shows once.
    @Test func alertRules() async {
        // One with a link a minute away, one without.
        let store = FakeCalendarStore(
            calendars: [info("work")],
            events: [event("Call", in: 0.5, link: true), event("Desk", in: 0.5), event("Later", in: 30, link: true)])
        // The settings.
        let settings = makeSettings()
        // The model.
        let model = makeModel(store, settings: settings)
        // Refresh.
        await model.refreshAll()
        // Off by default.
        #expect(model.dueAlerts().isEmpty)
        // Turn it on.
        settings[CalendarSettings.alertEnabled] = true
        // Only the call (it has a link; "Later" is too far off).
        #expect(model.dueAlerts().map(\.title) == ["Call"])
        // Without the link rule, the desk event too.
        settings[CalendarSettings.alertOnlyWithLink] = false
        // Both.
        #expect(model.dueAlerts().map(\.title) == ["Call", "Desk"])
        // Once shown, never again.
        model.alertedIDs.formUnion(["system:Call", "system:Desk"])
        // None.
        #expect(model.dueAlerts().isEmpty)
    }

    /// The one timer goes off at the next countdown, alert or edge, else at midnight.
    @Test func nextChangeIsTheSoonestMoment() async {
        // An event 30 minutes ahead.
        let store = FakeCalendarStore(calendars: [info("work")], events: [event("Review", in: 30)])
        // The model.
        let model = makeModel(store, settings: makeSettings())
        // Refresh.
        await model.refreshAll()
        // The countdown starts 10 minutes before: 20 minutes from now.
        #expect(model.nextChange() == now.addingTimeInterval(20 * 60))
        // With no events, the next midnight.
        let empty = makeModel(FakeCalendarStore(calendars: [info("work")]), settings: makeSettings())
        // Refresh.
        await empty.refreshAll()
        // Midnight.
        #expect(empty.nextChange() == calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)))
    }

    /// Due reminders are read only with access and the setting on, overdue first.
    @Test func remindersFollowAccessAndSetting() async {
        // Two due reminders, one overdue.
        let reminders = [
            DueReminder(
                id: "b", title: "Send invoice", due: now.addingTimeInterval(3600), hasTime: true, listTitle: "Work",
                colorHex: nil),
            DueReminder(
                id: "a", title: "Call bank", due: now.addingTimeInterval(-3600), hasTime: true, listTitle: "Home",
                colorHex: nil),
        ]
        // The store.
        let store = FakeCalendarStore(calendars: [info("work")], reminders: reminders)
        // The settings.
        let settings = makeSettings()
        // The model.
        let model = makeModel(store, settings: settings)
        // Refresh.
        await model.refreshAll()
        // Overdue first.
        #expect(model.reminders.map(\.id) == ["a", "b"])
        // Turned off.
        settings[CalendarSettings.showReminders] = false
        // Refresh.
        await model.refreshSystem()
        // None.
        #expect(model.reminders.isEmpty)
    }

    /// Without remote sources there is no network at all; with an .ics source its events merge in.
    @Test func remoteSourcesMergeAndStayOffline() async {
        // Every request is recorded.
        let requests = CalendarRequestLog()
        // A feed with one event an hour from now.
        let feed = """
            BEGIN:VCALENDAR
            X-WR-CALNAME:Team
            BEGIN:VEVENT
            UID:team-1
            DTSTART:20261210T100000Z
            DTEND:20261210T110000Z
            SUMMARY:Team sync
            END:VEVENT
            END:VCALENDAR
            """
        // Answer only the feed's host.
        let http = FixtureFetcher(respond: { request in
            // Record it.
            requests.append(request.url?.absoluteString ?? "")
            // The feed.
            return request.url?.host() == "calendar.example.com" ? .text(feed) : nil
        })
        // Secrets kept in memory.
        let secrets = MemorySecretStore()
        // The settings.
        let settings = makeSettings()
        // The model.
        let model = makeModel(
            FakeCalendarStore(calendars: [info("work")]), settings: settings, http: http, secrets: secrets)
        // Refresh with no sources.
        await model.refreshAll()
        // No network.
        #expect(requests.all.isEmpty)
        // Add a subscription; its link goes to the Keychain stand-in, not the settings.
        let subscription = ICSSubscription(id: "s1", title: "Team")
        // Store the link.
        secrets.setSecret("webcal://calendar.example.com/team.ics", for: subscription.secretAccount)
        // Save the subscription.
        settings[CalendarSettings.subscriptions] = JSONSetting.encode([subscription])
        // Refresh.
        await model.refreshAll()
        // One request, to the https form.
        #expect(requests.all == ["https://calendar.example.com/team.ics"])
        // The event merged in.
        #expect(model.events.map(\.title) == ["Team sync"])
        // The link never reached the settings.
        #expect(!settings[CalendarSettings.subscriptions].contains("calendar.example.com"))
    }

    /// Typed lines become drafts in the right calendar; saving, deleting and completing go
    /// through the store (the fake: nothing real is touched), and bad drafts are refused.
    @Test func changesGoThroughTheStore() async {
        // A read-only calendar first, then a writable one.
        let readOnly = CalendarInfo(
            id: "holidays", title: "Holidays", accountTitle: "Other", colorHex: nil, source: .system,
            allowsNewEvents: false)
        // An editable event and a due reminder.
        let store = FakeCalendarStore(
            calendars: [readOnly, info("work")], events: [event("Review", in: 30)],
            reminders: [
                DueReminder(id: "r1", title: "Pay rent", due: now, hasTime: false, listTitle: "Home", colorHex: nil)
            ])
        // The settings.
        let settings = makeSettings()
        // The model.
        let model = makeModel(store, settings: settings)
        // Refresh.
        await model.refreshAll()
        // Only the writable calendar is offered.
        #expect(model.writableCalendars.map(\.id) == ["work"])
        // A typed line.
        let parsed = model.parse("Lunch with Sam tomorrow at 1pm")
        // Its draft goes to the writable calendar.
        let draft = parsed.flatMap { model.draft(from: $0) }
        // Read correctly.
        #expect(draft?.title == "Lunch with Sam" && draft?.calendarID == "work")
        // Save it.
        if let draft { #expect(await model.save(draft)) }
        // The store got it.
        #expect(await store.saved.map(\.title) == ["Lunch with Sam"])
        // A draft with no title is refused before reaching the store.
        let untitled = EventDraft(
            systemIdentifier: nil, title: "  ", start: now, end: now, isAllDay: false, calendarID: "work")
        // Refused.
        #expect(await model.save(untitled) == false && model.lastError != nil)
        // An event can be edited and deleted.
        let review = model.events.first { $0.title == "Review" }
        // Its draft keeps its identifier.
        #expect(review.flatMap { model.draft(editing: $0) }?.systemIdentifier == "Review")
        // Delete it.
        if let review { #expect(await model.delete(review)) }
        // The store deleted it, and it's gone from the model.
        #expect(await store.deleted == ["Review"] && !model.events.contains { $0.title == "Review" })
        // Complete the reminder.
        if let reminder = model.reminders.first { await model.complete(reminder) }
        // The store completed it, and it's gone.
        #expect(await store.completed == ["r1"] && model.reminders.isEmpty)
    }
}

/// A thread-safe list of requested URLs.
final class CalendarRequestLog: Sendable {
    /// The URLs, behind a lock.
    private let storage = OSAllocatedUnfairLock<[String]>(initialState: [])

    /// Adds one.
    /// - Parameter url: The URL.
    func append(_ url: String) {
        // Under the lock.
        storage.withLock { $0.append(url) }
    }

    /// Every URL so far.
    var all: [String] {
        // Under the lock.
        storage.withLock { $0 }
    }
}
