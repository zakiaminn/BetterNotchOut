// Foundation provides dates.
import Foundation
// NotchKit provides the settings store.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Calendar

/// Which event gets the one place on the island, how long it keeps it, and what stays away after a restart
/// (CAL-04). All events are made up, and so is the clock.
@MainActor
@Suite("Calendar on the island")
struct CalendarIslandTests {
    /// Berlin's calendar, which moves its clocks in March and October.
    let calendar: Calendar
    /// The clock at the start of each test: Thursday 10 December 2026, 10:00 in Berlin.
    let now: Date
    /// Settings that outlive a model, as the real ones outlive the app.
    let settings = SettingsStore(defaults: MemoryDefaults())

    /// Builds the calendar and the clock.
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

    // MARK: Made-up things

    /// An event with an ID as the real store makes it: the start is part of it.
    /// - Parameters:
    ///   - title: Its title.
    ///   - start: When it starts.
    ///   - end: When it ends.
    ///   - link: Whether it has a meeting link.
    ///   - declined: Whether it was declined.
    ///   - allDay: Whether it lasts all day.
    func event(
        _ title: String, from start: Date, to end: Date, link: Bool = false, declined: Bool = false,
        allDay: Bool = false
    ) -> CalendarEvent {
        // A made-up link, when wanted.
        let meeting = link ? URL(string: "https://zoom.us/j/123").map { MeetingLink(service: .zoom, url: $0) } : nil
        // Build it.
        return CalendarEvent(
            id: "system:\(title):\(start.timeIntervalSince1970)", title: title, start: start, end: end,
            isAllDay: allDay, location: "Room 4", notes: nil, url: meeting?.url, calendarID: "work",
            calendarTitle: "Work", colorHex: nil, source: .system, systemIdentifier: title, isEditable: true,
            isDeclined: declined, meetingLink: meeting)
    }

    /// An event given in minutes from 10:00.
    /// - Parameters:
    ///   - title: Its title.
    ///   - from: Minutes to its start.
    ///   - to: Minutes to its end.
    ///   - link: Whether it has a meeting link.
    func event(_ title: String, _ from: Double, _ to: Double, link: Bool = false) -> CalendarEvent {
        // Counted from the clock.
        event(title, from: now + from * 60, to: now + to * 60, link: link)
    }

    /// An event with times that began two days ago and ends tomorrow evening.
    /// - Parameter link: Whether it has a meeting link.
    func conference(link: Bool = false) -> CalendarEvent {
        // Three and a half days.
        event("Conference", -2 * 1_440, 1.5 * 1_440, link: link)
    }

    /// A model that has read some events, as after a start of the app.
    /// - Parameter events: The events.
    func model(_ events: [CalendarEvent]) async -> CalendarModel {
        // A stand-in for macOS's calendars.
        let store = FakeCalendarStore(events: events)
        // The model, with the settings of this test.
        let model = CalendarModel(
            store: store, remote: RemoteCalendars(http: FixtureFetcher { _ in nil }, secrets: MemorySecretStore()),
            settings: settings)
        // Berlin's days.
        model.calendar = calendar
        // At 10:00.
        set(model, to: now)
        // Read them.
        await model.refreshAll()
        // Ready.
        return model
    }

    /// Moves a model's clock.
    /// - Parameters:
    ///   - model: The model.
    ///   - date: The new time.
    func set(_ model: CalendarModel, to date: Date) {
        // It stands still there.
        model.now = { date }
    }

    /// The title on the island some minutes after 10:00.
    /// - Parameters:
    ///   - model: The model.
    ///   - minutes: How many minutes; they may have a fraction.
    func shown(_ model: CalendarModel, at minutes: Double = 0) -> String? {
        // Move the clock.
        set(model, to: now + minutes * 60)
        // Look.
        return model.islandEvent()?.title
    }

    // MARK: Whose turn it is

    /// The bug itself: a meeting inside an event that lasts for days gets its countdown and its ring.
    @Test func aLongEventDoesNotHideAMeeting() async {
        // A conference since the day before yesterday, and a standup at 10:15.
        let model = await model([conference(), event("Standup", 15, 45)])
        // Nothing yet: the conference is no longer shown, and the standup's countdown hasn't started.
        #expect(shown(model) == nil)
        // From ten minutes before.
        #expect(shown(model, at: 5) == "Standup")
        // While it runs.
        #expect(shown(model, at: 30) == "Standup")
        // Afterwards nothing again.
        #expect(shown(model, at: 45) == nil)
    }

    /// A countdown goes before what's running, and the soonest start before the others.
    @Test func aCountdownGoesFirst() async {
        // A workshop until 12:00, and two meetings soon.
        let model = await model([event("Workshop", -60, 120), event("Review", 8, 38), event("Standup", 5, 20)])
        // The one that starts first.
        #expect(shown(model) == "Standup")
        // It has started: the other countdown goes before anything that's running.
        #expect(shown(model, at: 5) == "Review")
        // With both dismissed, the workshop is still there.
        model.dismiss(event("Standup", 5, 20))
        // The other one as well.
        model.dismiss(event("Review", 8, 38))
        // The one that's running.
        #expect(shown(model, at: 5) == "Workshop")
    }

    /// The island doesn't jump back to the older event the moment a meeting starts, and returns to it afterwards.
    @Test func theLatestStartStays() async {
        // A workshop from 9:00 to 12:00 and a call from 10:10 to 10:30.
        let model = await model([event("Workshop", -60, 120), event("Call", 10, 30)])
        // Before the countdown.
        #expect(shown(model, at: -1) == "Workshop")
        // Counting down.
        #expect(shown(model) == "Call")
        // At the very moment it starts, and a second before it ends.
        #expect(shown(model, at: 10) == "Call" && shown(model, at: 30 - 1.0 / 60) == "Call")
        // Over: the workshop again.
        #expect(shown(model, at: 30) == "Workshop")
        // And nothing after that.
        #expect(shown(model, at: 120) == nil)
    }

    /// Two that start together keep their order when they start, so the island doesn't change then.
    @Test func equalStartsKeepTheirOrder() async {
        // At 10:05, one longer than the other.
        let model = await model([event("Beta", 5, 60), event("Alpha", 5, 30)])
        // By title while they count down, and while both run.
        #expect(shown(model) == "Alpha" && shown(model, at: 5) == "Alpha" && shown(model, at: 29) == "Alpha")
        // Then the longer one.
        #expect(shown(model, at: 30) == "Beta")
    }

    /// Ended events that wait to be dismissed come after everything else, the last one to end before the others.
    @Test func endedOnesComeLast() async {
        // They stay until they're dismissed.
        settings[CalendarSettings.islandEnd] = .untilDismissed
        // The workshop goes on after the call; the review comes later.
        let model = await model([
            event("Workshop", -60, 60), event("Call", 0, 30), event("Lunch", -90, -10), event("Review", 120, 150),
        ])
        // The call is over, but the workshop still runs.
        #expect(shown(model, at: 30) == "Workshop")
        // All three are over. The workshop ended last, so nothing changes at that moment.
        #expect(shown(model, at: 60) == "Workshop")
        // A countdown goes before them.
        #expect(shown(model, at: 110) == "Review")
        // Dismissed one by one, the next takes its place.
        model.dismiss(event("Review", 120, 150))
        // Back to the workshop.
        #expect(shown(model, at: 111) == "Workshop")
        // Dismissed.
        model.dismiss(event("Workshop", -60, 60))
        // The call ended after lunch.
        #expect(shown(model, at: 111) == "Call")
    }

    // MARK: Long events

    /// Exactly twelve hours is an ordinary event; a minute more, and it only counts down.
    @Test func twelveHoursIsTheLimit() async {
        // From 10:05 to 22:05.
        let twelve = await model([event("Shift", 5, 5 + 720)])
        // It counts down and runs to its end.
        #expect(shown(twelve) == "Shift" && shown(twelve, at: 5) == "Shift" && shown(twelve, at: 724) == "Shift")
        // From 10:05 to 22:06.
        let more = await model([event("Hackathon", 5, 5 + 721)])
        // It counts down to its start and is gone then.
        #expect(shown(more) == "Hackathon" && shown(more, at: 4.9) == "Hackathon" && shown(more, at: 5) == nil)
    }

    /// Whatever the user chose about the end, a long event leaves when it starts, and an ordinary one follows it.
    @Test(arguments: UpcomingIslandEnd.allCases)
    func longEventsLeaveAtTheirStart(end: UpcomingIslandEnd) async {
        // The choice.
        settings[CalendarSettings.islandEnd] = end
        // A trip from 10:05 for two days, and a call on the way.
        let model = await model([event("Trip", 5, 2 * 1_440), event("Call", 60, 90)])
        // It counts down with each choice.
        #expect(shown(model) == "Trip")
        // Gone at its start.
        #expect(shown(model, at: 5) == nil)
        // The call counts down.
        #expect(shown(model, at: 55) == "Call")
        // While it runs, unless the user only wants the countdown.
        #expect(shown(model, at: 75) == (end == .atStart ? nil : "Call"))
        // After its end only when it waits to be dismissed.
        #expect(shown(model, at: 90) == (end == .untilDismissed ? "Call" : nil))
        // A day later it's gone in any case, and the trip never came back, not even after its end.
        #expect(shown(model, at: 90 + 1_440) == nil && shown(model, at: 2 * 1_440 + 1) == nil)
    }

    /// A night is as long as the clock on the wall says, also when the clocks are changed in it.
    @Test func nightsAreCountedByTheClock() async {
        // An empty model is enough.
        let model = await model([])
        // From 20:00 to a time on the next morning.
        func night(_ year: Int, _ month: Int, _ day: Int, until hour: Int, _ minute: Int = 0) -> CalendarEvent {
            // The evening.
            let evening = DateComponents(year: year, month: month, day: day, hour: 20)
            // The morning; the 32nd would be the 1st.
            let morning = DateComponents(year: year, month: month, day: day + 1, hour: hour, minute: minute)
            // The shift.
            return event(
                "Night", from: calendar.date(from: evening) ?? now, to: calendar.date(from: morning) ?? now)
        }
        // An ordinary night, over midnight.
        #expect(!model.isLong(night(2026, 12, 10, until: 8)) && model.isLong(night(2026, 12, 10, until: 8, 1)))
        // Summer time ends on 25 October: thirteen hours pass, but the calendar says twelve.
        let autumn = night(2026, 10, 24, until: 8)
        // The clock was really changed.
        #expect(autumn.end.timeIntervalSince(autumn.start) == 13 * 3_600)
        // As on any other night.
        #expect(!model.isLong(autumn) && model.isLong(night(2026, 10, 24, until: 8, 1)))
        // It begins on 28 March: eleven hours pass.
        let spring = night(2027, 3, 27, until: 8)
        // The clock was really changed.
        #expect(spring.end.timeIntervalSince(spring.start) == 11 * 3_600)
        // As on any other night.
        #expect(!model.isLong(spring) && model.isLong(night(2027, 3, 27, until: 8, 1)))
    }

    /// A shift over midnight stays on the island until the morning.
    @Test func midnightChangesNothing() async {
        // From 20:00 to 8:00, given in minutes from 10:00.
        let model = await model([event("Night", 600, 1_320)])
        // The evening, midnight and the last minute.
        #expect(
            shown(model, at: 595) == "Night" && shown(model, at: 840) == "Night" && shown(model, at: 1_319) == "Night")
        // Over.
        #expect(shown(model, at: 1_320) == nil)
    }

    /// Declined and all-day events never get the place, however soon they start.
    @Test(arguments: UpcomingIslandEnd.allCases)
    func declinedAndAllDayStayAway(end: UpcomingIslandEnd) async {
        // The choice.
        settings[CalendarSettings.islandEnd] = end
        // Declined events are in the lists.
        settings[CalendarSettings.showDeclined] = true
        // Both begin before the call.
        let model = await model([
            event("Declined", from: now + 60, to: now + 1_800, link: true, declined: true),
            event("Holiday", from: now + 120, to: now + 86_520, link: true, allDay: true),
            event("Call", 5, 35, link: true),
        ])
        // All three were read.
        #expect(model.events.count == 3)
        // Only the call.
        #expect(shown(model) == "Call" && model.nextEvents().map(\.title) == ["Call"])
        // Dismissed, nothing follows it.
        model.dismiss(event("Call", 5, 35, link: true))
        // Before and after the others started.
        #expect(shown(model) == nil && shown(model, at: 4) == nil)
    }

    // MARK: At the right moment

    /// The one timer is enough: between two of its moments, what's on the island never changes.
    @Test(arguments: UpcomingIslandEnd.allCases)
    func theTimerCoversEveryChange(end: UpcomingIslandEnd) async {
        // The choice.
        settings[CalendarSettings.islandEnd] = end
        // Events that overlap, follow each other, last for days and end at midnight.
        let model = await model([
            conference(), event("Workshop", -60, 120), event("Call", 30, 60), event("Review", 45, 75),
            event("Shift", 300, 1_020), event("Dinner", 540, 840), event("Trip", 700, 5_000),
            event("Late", 1_500, 1_530),
        ])
        // What the feature would show, and when it looks again.
        var (posted, next) = (model.islandEvent(), model.nextChange() ?? .distantFuture)
        // How often it changed.
        var changes = 0
        // Where it was wrong, and how often the timer went off.
        var (wrong, looks): ([Double], Int) = ([], 0)
        // Every five minutes for three days; all the events begin and end on one of them.
        for minute in stride(from: 0.0, through: 3 * 1_440, by: 5) {
            // The time.
            let date = now + minute * 60
            // Move the clock.
            set(model, to: date)
            // The timer went off.
            if date >= next {
                // What's on the island from here on.
                let event = model.islandEvent()
                // Something else than before.
                if event != posted { changes += 1 }
                // Shown until the next moment.
                (posted, next) = (event, model.nextChange() ?? .distantFuture)
                // Counted.
                looks += 1
            }
            // Somebody who looks right now sees the same.
            if model.islandEvent() != posted { wrong.append(minute) }
        }
        // Never late.
        #expect(wrong == [])
        // It did change, with each choice.
        #expect(changes >= 9)
        // A handful of moments per event, and no polling.
        #expect(looks < 60)
    }

    // MARK: What stays away

    /// Dismissed is dismissed, also after a restart, until the event is over; then it's forgotten.
    @Test func dismissedSurvivesARestart() async {
        // A workshop until 12:00.
        let workshop = event("Workshop", -60, 120)
        // The first run.
        let first = await model([workshop])
        // There.
        #expect(shown(first) == "Workshop")
        // Dismissed.
        first.dismiss(workshop)
        // The app starts again.
        let second = await model([workshop])
        // Still away.
        #expect(shown(second) == nil && shown(second, at: 119) == nil)
        // It ended, and the user now wants to dismiss events by hand: this one was already.
        settings[CalendarSettings.islandEnd] = .untilDismissed
        // Tidying up an hour later doesn't forget it.
        set(second, to: now + 180 * 60)
        // As after every look.
        second.tidyDismissed()
        // Also in a third run.
        let third = await model([workshop])
        // Away until the last minute in which it could be there.
        #expect(shown(third, at: 180) == nil && shown(third, at: 120 + 1_439) == nil)
        // It can't come back any more.
        set(third, to: now + (120 + 1_440) * 60)
        // Forgotten.
        third.tidyDismissed()
        // Nothing is left, not even an empty setting.
        #expect(settings.defaults.object(forKey: CalendarSettings.islandDismissed.name) == nil)
        // And the island is still empty.
        #expect(third.islandEvent() == nil)
    }

    /// An event that's moved shows again. One that only got longer is the same event.
    @Test func movedEventsShowAgain() async {
        // Dismissed at 10:00.
        await model([event("Call", 5, 35), event("Workshop", -60, 30)]).dismiss(event("Call", 5, 35))
        // The workshop too.
        let first = await model([event("Call", 5, 35), event("Workshop", -60, 30)])
        // Both are away.
        first.dismiss(event("Workshop", -60, 30))
        // Nothing left.
        #expect(shown(first) == nil)
        // The call now begins at 10:08, and the workshop goes on until 20:00.
        let second = await model([event("Call", 8, 38), event("Workshop", -60, 600)])
        // The feature tidies up at every look.
        second.tidyDismissed()
        // Moved: there again.
        #expect(shown(second) == "Call")
        // Later the workshop is still away, although its old end is long past.
        #expect(shown(second, at: 500) == nil)
        // A day after both old ends, when the first dates are over.
        set(second, to: now + (35 + 1_441) * 60)
        // Tidied.
        second.tidyDismissed()
        // Only the workshop is remembered, because it ended later.
        #expect(second.dismissed.contains(event("Workshop", -60, 600)))
        // The call isn't, whose time is over too.
        #expect(!second.dismissed.contains(event("Call", 5, 35)))
    }

    /// Each occurrence of a repeating event is dismissed on its own.
    @Test func occurrencesAreSeparate() async {
        // Today's and tomorrow's standup.
        let model = await model([event("Standup", 5, 20), event("Standup", 1_445, 1_460)])
        // Today's is dismissed.
        model.dismiss(event("Standup", 5, 20))
        // Tomorrow's counts down.
        #expect(shown(model) == nil && shown(model, at: 1_440) == "Standup")
    }

    /// What's stored says nothing about the event.
    @Test func onlyFingerprintsAreStored() async {
        // With a title, a place and a link.
        let secret = event("Interview", 5, 35, link: true)
        // Dismissed.
        await model([secret]).dismiss(secret)
        // The setting's text.
        let stored = settings[CalendarSettings.islandDismissed]
        // Something is there.
        #expect(stored.contains(Fingerprint.of(secret.id)))
        // Not the title, the place, the link or the ID.
        for word in ["Interview", "Room", "zoom", "system"] { #expect(!stored.contains(word)) }
        // A list with a fingerprint and a date.
        let entries = try? JSONSerialization.jsonObject(with: Data(stored.utf8)) as? [[String: Any]]
        // Nothing else.
        #expect(entries?.map { Set($0.keys) } == [["event", "until"]])
    }

    /// Damaged text in the settings is no reason to fail.
    @Test func damagedTextIsIgnored() async {
        // Not JSON.
        settings[CalendarSettings.islandDismissed] = "{not json"
        // Nothing was dismissed.
        #expect(await shown(model([event("Call", 5, 35)])) == "Call")
    }

    /// A subscribed event without a UID has the same ID after every download, so it stays dismissed.
    @Test func eventsWithoutAUIDKeepTheirID() {
        // A file as such servers write it: the time stamp is new every time.
        func feed(stamp: String, title: String = "Team sync", start: String = "20261210T100000Z") -> String {
            // One event, no UID.
            """
            BEGIN:VCALENDAR
            BEGIN:VEVENT
            DTSTAMP:\(stamp)
            DTSTART:\(start)
            DTEND:20261210T110000Z
            SUMMARY:\(title)
            END:VEVENT
            END:VCALENDAR
            """
        }
        // The calendar it belongs to.
        let info = CalendarInfo(
            id: "ics:s1", title: "Team", accountTitle: "", colorHex: nil, source: .ics, allowsNewEvents: false)
        // Two weeks around it.
        let window = DateInterval(start: now - 7 * 86_400, end: now + 7 * 86_400)
        // The IDs of a file's events.
        func ids(_ text: String) -> [String] {
            // As a download makes them.
            RemoteCalendars.events(from: [ICSParser.parse(text)], calendar: info, interval: window).map(\.id)
        }
        // Two downloads.
        let first = ids(feed(stamp: "20261210T080000Z"))
        // The same ID, and there is one.
        #expect(first.count == 1 && first == ids(feed(stamp: "20261210T083000Z")))
        // Another event has another one.
        #expect(first != ids(feed(stamp: "20261210T080000Z", title: "Retro")))
        // So does a moved one.
        #expect(first != ids(feed(stamp: "20261210T080000Z", start: "20261210T103000Z")))
    }

    // MARK: Join, open and the menu bar

    /// "Join next meeting" means the meeting that's shown or about to start, never the long event.
    @Test func joinMeansTheMeeting() async {
        // Everything has a link, and the conference would be the first by its start.
        let model = await model([
            conference(link: true), event("Review", 40, 70, link: true), event("Standup", 5, 15, link: true),
        ])
        // The one that counts down.
        #expect(model.eventToJoin()?.title == "Standup")
        // Dismissed or joined, it can still be joined again.
        model.dismiss(event("Standup", 5, 15, link: true))
        // Nothing else is near.
        #expect(shown(model) == nil && model.eventToJoin()?.title == "Standup")
        // Between two meetings: the next one.
        set(model, to: now + 20 * 60)
        // Not the conference.
        #expect(model.eventToJoin()?.title == "Review")
        // With the countdown switched off, it's the same meeting.
        settings[CalendarSettings.islandEnabled] = false
        // Not the conference.
        #expect(model.eventToJoin()?.title == "Review")
        // Only the conference is left: like an all-day event, it's joined from the list.
        #expect(await self.model([conference(link: true)]).eventToJoin() == nil)
    }

    /// Without a link on the island's event, the shortcut takes the next meeting that has one.
    @Test func joinSkipsEventsWithoutALink() async {
        // The dentist counts down, a call runs.
        let model = await model([event("Call", -10, 50, link: true), event("Dentist", 5, 35)])
        // The island shows the dentist.
        #expect(shown(model) == "Dentist")
        // The call can be joined.
        #expect(model.eventToJoin()?.title == "Call")
    }

    /// The menu bar's title and the open shortcut leave out the long event; lists keep it.
    @Test func menuBarShowsTheMeeting() async {
        // The conference began first.
        let model = await model([conference(), event("Workshop", -60, 120), event("Standup", 15, 45)])
        // What the menu bar says.
        func title() -> String {
            // For the first of the next events, as in the menu bar.
            MenuBarCalendar.title(for: model.nextEvents().first, now: model.now(), calendar: calendar)
        }
        // The workshop runs.
        #expect(title().hasPrefix("Workshop"))
        // The standup's countdown has started.
        set(model, to: now + 6 * 60)
        // It goes first.
        #expect(title().hasPrefix("Standup"))
        // Dismissing it on the island doesn't change the menu bar.
        model.dismiss(event("Standup", 15, 45))
        // Still there.
        #expect(title().hasPrefix("Standup"))
        // Lists and cards show everything, by start.
        #expect(model.upNext(limit: 8).map(\.title) == ["Conference", "Workshop", "Standup"])
        // So does the agenda.
        #expect(model.agenda(days: 1).first?.timed.map(\.title) == ["Conference", "Workshop", "Standup"])
        // Only the conference: the menu bar has nothing to say.
        set(model, to: now + 180 * 60)
        // Its icon stays.
        #expect(title().isEmpty)
    }

    /// Before it starts, a long event is the next one like any other.
    @Test func aLongEventAheadIsNext() async {
        // A trip in the afternoon, and dinner after that.
        let model = await model([event("Trip", 300, 5_000), event("Dinner", 500, 560)])
        // The trip.
        #expect(model.nextEvents().map(\.title) == ["Trip", "Dinner"])
        // Once it runs, dinner.
        set(model, to: now + 300 * 60)
        // Only dinner.
        #expect(model.nextEvents().map(\.title) == ["Dinner"])
    }

    // MARK: The running feature

    /// The feature shows the meeting and not the long event, and after a restart it doesn't bring back what was
    /// dismissed.
    @Test func theFeatureRemembersAcrossARestart() async throws {
        // Fresh services, with settings that both runs share.
        let harness = FeatureHarness("calendar")
        // The feature sets its timer by the real clock, so this is the only test with it.
        let start = Date()
        // Made-up events around it: a conference for days, a workshop, and a call in five minutes.
        let events = [
            event("Conference", from: start - 2 * 86_400, to: start + 86_400),
            event("Workshop", from: start - 3_600, to: start + 3_600),
            event("Call", from: start + 300, to: start + 1_800),
        ]
        // One run of the app.
        func run() async throws -> CalendarFeature {
            // Nothing of the owner's is read.
            let model = CalendarModel(
                store: FakeCalendarStore(events: events),
                remote: RemoteCalendars(http: FixtureFetcher { _ in nil }, secrets: MemorySecretStore()),
                settings: harness.settings)
            // The feature around it.
            let feature = CalendarFeature(context: harness.context, model: model)
            // It reads the events in the background.
            try await feature.start()
            // Ready.
            return feature
        }
        // The first run.
        let first = try await run()
        // The call counts down.
        #expect(await harness.eventually { first.postedEvent?.title == "Call" })
        // It's dismissed.
        first.dismiss(events[2])
        // The workshop takes its place at once.
        #expect(first.postedEvent?.title == "Workshop")
        // The user quits the app.
        await first.stop()
        // And opens it again.
        let second = try await run()
        // The workshop is back, and neither the call nor the conference.
        #expect(await harness.eventually { second.postedEvent != nil } && second.postedEvent?.title == "Workshop")
        // Dismissed as well: the island is empty.
        second.dismiss(events[1])
        // Nothing.
        #expect(second.postedEvent == nil && harness.activities.activities.isEmpty)
        // Clean up.
        await second.stop()
    }
}
