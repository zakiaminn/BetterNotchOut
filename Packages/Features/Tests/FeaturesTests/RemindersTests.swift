// Foundation provides dates, URLs and JSON.
import Foundation
// NotchKit provides settings, permissions, secrets and the fixture fetcher.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides OSAllocatedUnfairLock for the thread-safe recorders.
import os

// The feature under test.
@testable import Reminders

/// A reminders database in memory, recording what the model asks of it. Tests never touch the
/// user's real reminders.
actor FakeReminderStore: ReminderStoring {
    /// The reminders it answers with.
    var items: [ReminderItem]
    /// The lists it answers with.
    var listsToReturn: [ReminderList]
    /// Every reminder added, with its list.
    private(set) var added: [(draft: QuickAddDraft, listID: String?)] = []
    /// Every reminder completed.
    private(set) var completed: [String] = []
    /// How many times anything was asked, so tests can check nothing was loaded.
    private(set) var calls = 0
    /// How many times it was reset.
    private(set) var resets = 0
    /// An error to throw from `complete`, if any.
    var completeError: ReminderStoreError?

    /// Creates a store.
    /// - Parameters:
    ///   - items: The reminders.
    ///   - lists: The lists.
    init(items: [ReminderItem] = [], lists: [ReminderList] = []) {
        // Keep the reminders.
        self.items = items
        // Keep the lists.
        listsToReturn = lists
    }

    /// The lists.
    func lists() -> [ReminderList] {
        // Count it.
        calls += 1
        // Answer.
        return listsToReturn
    }

    /// The reminders due before `end`.
    /// - Parameter end: The end of the window.
    func dueReminders(before end: Date) -> [ReminderItem] {
        // Count it.
        calls += 1
        // Dated reminders before the end.
        return items.filter { ($0.due ?? .distantFuture) < end }
    }

    /// Records an add.
    /// - Parameters:
    ///   - draft: The task.
    ///   - listID: The list.
    func add(_ draft: QuickAddDraft, toList listID: String?) {
        // Count it.
        calls += 1
        // Record it.
        added.append((draft, listID))
    }

    /// Records a completion, or throws the planned error.
    /// - Parameter id: The reminder.
    func complete(id: String) throws {
        // Count it.
        calls += 1
        // Fail when asked to.
        if let completeError { throw completeError }
        // Record it.
        completed.append(id)
        // It's no longer due.
        items.removeAll { $0.id == id }
    }

    /// Counts resets.
    func reset() {
        // Count it.
        resets += 1
    }

    /// Makes `complete` throw.
    /// - Parameter error: The error, or nil to succeed again.
    func failCompletes(with error: ReminderStoreError?) {
        // Store it.
        completeError = error
    }
}

/// Requests the fixture fetcher received, safe to read from any thread.
final class RequestLog: Sendable {
    /// The requests so far.
    private let requests = OSAllocatedUnfairLock<[URLRequest]>(initialState: [])

    /// Records one.
    /// - Parameter request: The request.
    func append(_ request: URLRequest) {
        // Under the lock.
        requests.withLock { $0.append(request) }
    }

    /// Every request so far.
    var all: [URLRequest] {
        // Under the lock.
        requests.withLock { $0 }
    }
}

/// A permission state the tests can flip, read by a fake descriptor.
final class AccessSwitch: Sendable {
    /// The state.
    private let state: OSAllocatedUnfairLock<PermissionState>
    /// Whether the prompt was requested.
    private let requested = OSAllocatedUnfairLock(initialState: false)

    /// Creates a switch.
    /// - Parameter state: The starting state.
    init(_ state: PermissionState) {
        // Store it.
        self.state = OSAllocatedUnfairLock(initialState: state)
    }

    /// The current state.
    var current: PermissionState {
        // Under the lock.
        state.withLock { $0 }
    }

    /// Whether the prompt was requested.
    var wasRequested: Bool {
        // Under the lock.
        requested.withLock { $0 }
    }

    /// A Reminders descriptor that reads this switch; asking grants it, like a user clicking OK.
    var descriptor: PermissionDescriptor {
        // Closures that read and flip this switch.
        PermissionDescriptor(
            permission: .reminders, title: "Reminders", reason: "Test",
            settingsURL: URL(fileURLWithPath: "/"), suggestsRestartAfterGrant: false,
            check: { [self] in
                // The switch's state.
                current
            },
            request: { [self] in
                // Remember the ask.
                requested.withLock { $0 = true }
                // The user said yes.
                state.withLock { $0 = .granted }
            })
    }
}

/// Reminders and Todoist (CAL-07): parsing, the Todoist client and the model, all with fakes.
@MainActor
@Suite("Reminders")
struct RemindersTests {
    /// A Gregorian calendar in a fixed zone.
    let calendar: Calendar = {
        // Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        // Paris.
        calendar.timeZone = TimeZone(identifier: "Europe/Paris") ?? .gmt
        // Hand it back.
        return calendar
    }()

    /// A moment in the test calendar.
    /// - Parameters:
    ///   - day: Day of December 2026.
    ///   - hour: Hour.
    ///   - minute: Minute.
    func date(day: Int, hour: Int = 0, minute: Int = 0) -> Date {
        // From components; the fallback never happens for valid ones.
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute)) ?? .distantPast
    }

    /// The fixed "now" of the model tests: 11 December 2026, 9:00 in Paris.
    var now: Date {
        // Morning of the 11th.
        date(day: 11, hour: 9)
    }

    /// A throwaway settings store.
    /// - Parameter name: A per-test suffix.
    func makeSettings(_ name: String) -> SettingsStore {
        // A unique suite name.
        let suiteName = "RemindersTests.\(name).\(UUID().uuidString)"
        // Fresh suites always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// A model over fakes.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - access: The Reminders permission switch.
    ///   - store: The fake database.
    ///   - fetcher: The fixture fetcher.
    ///   - secrets: The in-memory secrets.
    func makeModel(
        settings: SettingsStore, access: AccessSwitch, store: FakeReminderStore,
        fetcher: FixtureFetcher = FixtureFetcher { _ in nil }, secrets: InMemorySecretStore = InMemorySecretStore()
    ) -> RemindersModel {
        // A permissions center that only knows the fake descriptor.
        let permissions = PermissionsCenter()
        // Register it.
        permissions.register(access.descriptor)
        // The fixed clock, captured as a value.
        let fixedNow = now
        // The model, on the fixed clock.
        return RemindersModel(
            settings: settings, permissions: permissions, store: store, client: TodoistClient(fetcher: fetcher),
            secrets: secrets, calendar: calendar, now: { fixedNow })
    }

    // MARK: Quick-add parsing

    /// Plain text has no date; "tomorrow" gives a day-only date; a clock time gives a timed date;
    /// the date words and their joining word leave the title.
    @Test func parsesDatesOutOfText() throws {
        // A parser in the user's calendar, since the system detector reads relative to today.
        let parser = QuickAddParser(calendar: .current)
        // Blank text is nothing.
        #expect(parser.parse("   ") == nil)
        // No date.
        #expect(parser.parse("Pay rent") == QuickAddDraft(title: "Pay rent", due: nil, hasTime: false))
        // A day.
        let dayOnly = try #require(parser.parse("Buy milk tomorrow"))
        // The title loses the date.
        #expect(dayOnly.title == "Buy milk")
        // No time.
        #expect(dayOnly.hasTime == false)
        // Tomorrow at midnight.
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: Date()))
        // Same moment.
        #expect(dayOnly.due == tomorrow)
        // A day and a time.
        let timed = try #require(parser.parse("Call the bank tomorrow at 5pm"))
        // The joining "at" goes too.
        #expect(timed.title == "Call the bank")
        // It has a time.
        #expect(timed.hasTime)
        // At 17:00.
        #expect(timed.due.map { Calendar.current.component(.hour, from: $0) } == 17)
        // Only a date: kept as the title, no date.
        #expect(parser.parse("tomorrow") == QuickAddDraft(title: "tomorrow", due: nil, hasTime: false))
    }

    /// The helpers that tidy the title and spot times.
    @Test func tidiesTitlesAndSpotsTimes() {
        // A trailing "on" goes.
        #expect(QuickAddParser.droppingTrailingConnector("Dentist on") == "Dentist")
        // Other words stay.
        #expect(QuickAddParser.droppingTrailingConnector("Dentist visit") == "Dentist visit")
        // Spaces collapse and stray commas go.
        #expect(QuickAddParser.tidy("  Email   Sam , ") == "Email Sam")
        // Clock times count.
        #expect(QuickAddParser.mentionsTime("at 5pm"))
        // So do 24-hour times.
        #expect(QuickAddParser.mentionsTime("17:30"))
        // And named times of day.
        #expect(QuickAddParser.mentionsTime("tomorrow evening"))
        // Days alone don't.
        #expect(!QuickAddParser.mentionsTime("next friday"))
    }

    /// Due labels read relative to the given moment.
    @Test func labelsDueDates() {
        // A time later today: just the time.
        let todayLabel = DueLabel.text(for: date(day: 11, hour: 17), hasTime: true, now: now, calendar: calendar)
        // No day word.
        #expect(!todayLabel.contains("Today"))
        // A day-only date today.
        #expect(DueLabel.text(for: date(day: 11), hasTime: false, now: now, calendar: calendar) == "Today")
        // Yesterday.
        #expect(DueLabel.text(for: date(day: 10), hasTime: false, now: now, calendar: calendar) == "Yesterday")
        // Tomorrow.
        #expect(DueLabel.text(for: date(day: 12), hasTime: false, now: now, calendar: calendar) == "Tomorrow")
        // A timed task this morning is overdue; one this evening isn't.
        let early = TaskRow(id: "a", title: "a", due: date(day: 11, hour: 8), hasTime: true, detail: "")
        // Overdue.
        #expect(early.isOverdue(now: now, calendar: calendar))
        // A day-only task today isn't overdue until tomorrow.
        let today = TaskRow(id: "b", title: "b", due: date(day: 11), hasTime: false, detail: "")
        // Not overdue.
        #expect(!today.isOverdue(now: now, calendar: calendar))
    }

    // MARK: Todoist client

    /// Recorded answers from Todoist's API v1, trimmed to the fields that matter.
    enum Fixture {
        /// `GET /api/v1/tasks/filter?query=today | overdue`.
        static let tasks = """
            {"results": [
              {"id": "6X7rM8997g3RQmvh", "user_id": "1", "project_id": "6Jf8VQXxpwv56VQ7", "section_id": null,
               "parent_id": null, "content": "Renew passport", "description": "", "checked": false,
               "is_deleted": false, "priority": 4, "labels": [], "child_order": 1, "day_order": 1,
               "note_count": 0, "added_at": "2026-12-01T10:00:00Z",
               "due": {"date": "2026-12-10", "timezone": null, "string": "dec 10", "lang": "en",
                       "is_recurring": false}},
              {"id": "6X7rfFVPjhvv84XG", "user_id": "1", "project_id": "6Jf8VQXxpwv56VQ8", "section_id": null,
               "parent_id": null, "content": "Team call", "description": "", "checked": false,
               "is_deleted": false, "priority": 1, "labels": [], "child_order": 2, "day_order": 2,
               "note_count": 0, "added_at": "2026-12-02T10:00:00Z",
               "due": {"date": "2026-12-11T15:30:00Z", "timezone": "Europe/Paris", "string": "today 4:30pm",
                       "lang": "en", "is_recurring": true}}
            ], "next_cursor": null}
            """
        /// `GET /api/v1/projects`.
        static let projects = """
            {"results": [
              {"id": "6Jf8VQXxpwv56VQ7", "name": "Inbox", "color": "grey", "inbox_project": true,
               "is_archived": false, "is_deleted": false, "is_favorite": false, "child_order": 0,
               "view_style": "list", "parent_id": null},
              {"id": "6Jf8VQXxpwv56VQ8", "name": "Work", "color": "blue", "inbox_project": false,
               "is_archived": false, "is_deleted": false, "is_favorite": true, "child_order": 1,
               "view_style": "list", "parent_id": null},
              {"id": "6Jf8VQXxpwv56VQ9", "name": "Old", "color": "red", "inbox_project": false,
               "is_archived": true, "is_deleted": false, "is_favorite": false, "child_order": 2,
               "view_style": "list", "parent_id": null}
            ], "next_cursor": null}
            """
        /// `POST /api/v1/tasks`.
        static let created = """
            {"id": "6X7rnew000000001", "user_id": "1", "project_id": "6Jf8VQXxpwv56VQ8", "content": "Book flights",
             "description": "", "checked": false, "is_deleted": false, "priority": 1, "labels": [],
             "due": {"date": "2026-12-12", "timezone": null, "string": "2026-12-12", "lang": "en",
                     "is_recurring": false}}
            """
    }

    /// A fetcher that answers like Todoist and logs every request.
    /// - Parameters:
    ///   - log: Where requests are recorded.
    ///   - status: The status for every answer (401 to test a bad token).
    func todoistFetcher(log: RequestLog, status: Int = 200) -> FixtureFetcher {
        // Answer by method and path.
        FixtureFetcher { request in
            // Record it.
            log.append(request)
            // A refused token.
            guard status == 200 else { return .text("Unauthorized", status: status) }
            // The path asked for.
            let path = request.url?.path ?? ""
            // The method.
            let method = request.httpMethod ?? "GET"
            // Pick the answer.
            switch (method, path) {
            // The due filter.
            case ("GET", "/api/v1/tasks/filter"): return .text(Fixture.tasks)
            // The projects.
            case ("GET", "/api/v1/projects"): return .text(Fixture.projects)
            // A new task.
            case ("POST", "/api/v1/tasks"): return .text(Fixture.created)
            // Closing answers 204 with no body.
            case ("POST", let closePath) where closePath.hasSuffix("/close"): return .text("", status: 204)
            // Anything else is a 404.
            default: return nil
            }
        }
    }

    /// The client asks the v1 filter endpoint with the bearer token and reads the tasks.
    @Test func todoistListsDueTasks() async throws {
        // A log.
        let log = RequestLog()
        // The client.
        let client = TodoistClient(fetcher: todoistFetcher(log: log))
        // The tasks.
        let tasks = try await client.dueTasks(token: "test-token")
        // Both read.
        #expect(tasks.map(\.content) == ["Renew passport", "Team call"])
        // The request.
        let request = try #require(log.all.first)
        // The right host and path.
        #expect(request.url?.host == "api.todoist.com" && request.url?.path == "/api/v1/tasks/filter")
        // The query items.
        let items = URLComponents(url: try #require(request.url), resolvingAgainstBaseURL: false)?.queryItems ?? []
        // The filter.
        #expect(items.contains(URLQueryItem(name: "query", value: "today | overdue")))
        // The bearer token.
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-token")
    }

    /// Archived projects are left out; the Inbox is flagged.
    @Test func todoistListsProjects() async throws {
        // The client.
        let client = TodoistClient(fetcher: todoistFetcher(log: RequestLog()))
        // The projects.
        let projects = try await client.projects(token: "test-token")
        // Inbox and Work, not Old.
        #expect(projects.map(\.name) == ["Inbox", "Work"])
        // The Inbox is flagged.
        #expect(projects.first?.inboxProject == true)
    }

    /// Due dates in all three of Todoist's forms.
    @Test func todoistReadsDueDates() throws {
        // A whole day.
        let day = try #require(
            TodoistDue(date: "2026-12-10", string: nil, isRecurring: nil).resolved(in: calendar))
        // Midnight in Paris, no time.
        #expect(day.date == date(day: 10) && !day.hasTime)
        // A floating time.
        let floating = try #require(
            TodoistDue(date: "2026-12-11T17:00:00", string: nil, isRecurring: nil).resolved(in: calendar))
        // 17:00 in Paris.
        #expect(floating.date == date(day: 11, hour: 17) && floating.hasTime)
        // A fixed UTC time with fractional seconds.
        let fixed = try #require(
            TodoistDue(date: "2026-12-11T15:30:00.000000Z", string: nil, isRecurring: nil).resolved(in: calendar))
        // 15:30 UTC is 16:30 in Paris.
        #expect(fixed.date == date(day: 11, hour: 16, minute: 30) && fixed.hasTime)
        // Nonsense reads as nothing.
        #expect(TodoistDue(date: "soon", string: nil, isRecurring: nil).resolved(in: calendar) == nil)
    }

    /// New tasks send a day as `due_date` and a moment as `due_datetime` in UTC.
    @Test func todoistBuildsNewTaskBodies() {
        // Day only, into a project.
        let dayBody = TodoistClient.newTaskBody(
            QuickAddDraft(title: "Book flights", due: date(day: 12), hasTime: false), projectID: "P1",
            calendar: calendar)
        // The fields.
        #expect(dayBody == ["content": "Book flights", "project_id": "P1", "due_date": "2026-12-12"])
        // Timed, to the Inbox.
        let timedBody = TodoistClient.newTaskBody(
            QuickAddDraft(title: "Call", due: date(day: 12, hour: 10), hasTime: true), projectID: nil,
            calendar: calendar)
        // 10:00 in Paris is 09:00 UTC.
        #expect(timedBody == ["content": "Call", "due_datetime": "2026-12-12T09:00:00Z"])
    }

    /// Closing posts to the task's close path; odd IDs are refused before any request.
    @Test func todoistClosesTasks() async throws {
        // A log.
        let log = RequestLog()
        // The client.
        let client = TodoistClient(fetcher: todoistFetcher(log: log))
        // Close one.
        try await client.closeTask(id: "6X7rM8997g3RQmvh", token: "test-token")
        // The request.
        let request = try #require(log.all.last)
        // A POST to the close path.
        #expect(request.httpMethod == "POST" && request.url?.path == "/api/v1/tasks/6X7rM8997g3RQmvh/close")
        // A slash in an ID can't reach the network.
        await #expect(throws: TodoistError.badTaskID) {
            // Try it.
            try await client.closeTask(id: "../projects", token: "test-token")
        }
        // Still one request.
        #expect(log.all.count == 1)
    }

    /// A refused token reads as `unauthorized`.
    @Test func todoistRefusedToken() async {
        // The client, answering 401.
        let client = TodoistClient(fetcher: todoistFetcher(log: RequestLog(), status: 401))
        // The list fails with the right error.
        await #expect(throws: TodoistError.unauthorized) {
            // Try it.
            try await client.dueTasks(token: "wrong")
        }
    }

    // MARK: Model with Apple Reminders

    /// Without access the model asks for it; the button's request grants it and loads.
    @Test func asksForAccessThenLoads() async {
        // Denied for now.
        let access = AccessSwitch(.denied)
        // One overdue reminder.
        let store = FakeReminderStore(
            items: [
                ReminderItem(
                    id: "r1", title: "Pay invoice", due: date(day: 10), hasTime: false, listID: "L1",
                    listTitle: "Work")
            ],
            lists: [ReminderList(id: "L1", title: "Work", isDefault: true)])
        // The model.
        let model = makeModel(settings: makeSettings("access"), access: access, store: store)
        // Load.
        await model.refresh()
        // It needs access.
        #expect(model.phase == .needsAccess)
        // Not asked yet, so the button shows macOS's prompt rather than System Settings.
        #expect(!model.accessWasDenied)
        // The database wasn't touched.
        #expect(await store.calls == 0)
        // Press "Allow access".
        await model.requestAccess()
        // The prompt was asked for.
        #expect(access.wasRequested)
        // Loaded.
        #expect(model.phase == .ready)
        // The reminder shows with its list.
        #expect(
            model.tasks == [TaskRow(id: "r1", title: "Pay invoice", due: date(day: 10), hasTime: false, detail: "Work")]
        )
        // The list is a destination.
        #expect(model.destinations.map(\.name) == ["Work"])
    }

    /// Only reminders due before tomorrow show.
    @Test func showsDueAndOverdueOnly() async {
        // Three reminders: yesterday, today, next week.
        let store = FakeReminderStore(items: [
            ReminderItem(id: "a", title: "Late", due: date(day: 10), hasTime: false, listID: "L", listTitle: "L"),
            ReminderItem(
                id: "b", title: "Today", due: date(day: 11, hour: 18), hasTime: true, listID: "L", listTitle: "L"),
            ReminderItem(id: "c", title: "Later", due: date(day: 18), hasTime: false, listID: "L", listTitle: "L"),
        ])
        // The model, with access.
        let model = makeModel(settings: makeSettings("due"), access: AccessSwitch(.granted), store: store)
        // Load.
        await model.refresh()
        // The first two.
        #expect(model.tasks.map(\.id) == ["a", "b"])
    }

    /// Quick-add previews the date, sends the draft to the chosen list and empties the field.
    @Test func quickAddsToTheChosenList() async throws {
        // A store with two lists.
        let store = FakeReminderStore(lists: [
            ReminderList(id: "L1", title: "Home", isDefault: true),
            ReminderList(id: "L2", title: "Work", isDefault: false),
        ])
        // The settings.
        let settings = makeSettings("add")
        // The model, with access.
        let model = makeModel(settings: settings, access: AccessSwitch(.granted), store: store)
        // Load the lists.
        await model.refresh()
        // The default list's name shows.
        #expect(model.destinationName == "Home")
        // Pick Work.
        model.setDestination("L2")
        // Saved.
        #expect(settings[RemindersSettings.reminderList] == "L2")
        // Type a task with a date.
        model.draft = "Send the report tomorrow"
        // The preview has a date.
        let preview = try #require(model.preview)
        // Dated, title without the date.
        #expect(preview.title == "Send the report" && preview.due != nil)
        // Add it.
        await model.add()
        // It went to Work.
        let added = await store.added
        // Exactly one, with the preview's draft.
        #expect(added.count == 1 && added.first?.listID == "L2" && added.first?.draft == preview)
        // The field is empty again.
        #expect(model.draft.isEmpty && model.preview == nil)
    }

    /// Completing removes the row at once; a failure puts it back with a notice.
    @Test func completesReminders() async {
        // Two due reminders.
        let store = FakeReminderStore(items: [
            ReminderItem(id: "a", title: "One", due: date(day: 10), hasTime: false, listID: "L", listTitle: "L"),
            ReminderItem(id: "b", title: "Two", due: date(day: 10), hasTime: false, listID: "L", listTitle: "L"),
        ])
        // The model, with access.
        let model = makeModel(settings: makeSettings("complete"), access: AccessSwitch(.granted), store: store)
        // Load.
        await model.refresh()
        // Complete the first.
        await model.complete(model.tasks[0])
        // Recorded.
        #expect(await store.completed == ["a"])
        // Gone from the list.
        #expect(model.tasks.map(\.id) == ["b"])
        // Make the next one fail.
        await store.failCompletes(with: .notFound)
        // Try it.
        await model.complete(model.tasks[0])
        // A notice explains.
        #expect(model.notice != nil)
        // The reload put it back.
        #expect(model.tasks.map(\.id) == ["b"])
    }

    /// EventKit changes reload only while a view is on screen.
    @Test func reloadsOnStoreChangesOnlyWhenVisible() async {
        // An empty store.
        let store = FakeReminderStore()
        // The model, with access.
        let model = makeModel(settings: makeSettings("visible"), access: AccessSwitch(.granted), store: store)
        // Count the work started.
        var runs = 0
        // Record instead of running.
        model.run = { _ in runs += 1 }
        // A change with nothing on screen.
        model.storeChanged()
        // No load.
        #expect(runs == 0)
        // A view appears: one load.
        model.viewAppeared()
        // One.
        #expect(runs == 1)
        // A change while visible: another load.
        model.storeChanged()
        // Two.
        #expect(runs == 2)
        // The view goes away.
        model.viewDisappeared()
        // A change: no load.
        model.storeChanged()
        // Still two.
        #expect(runs == 2)
    }

    // MARK: Model with Todoist

    /// Todoist without a token asks for one and sends nothing.
    @Test func todoistNeedsAToken() async {
        // The settings, on Todoist.
        let settings = makeSettings("notoken")
        // Pick Todoist.
        settings[RemindersSettings.source] = .todoist
        // A log.
        let log = RequestLog()
        // The model, with no token.
        let model = makeModel(
            settings: settings, access: AccessSwitch(.denied), store: FakeReminderStore(),
            fetcher: todoistFetcher(log: log))
        // Load.
        await model.refresh()
        // A token is needed.
        #expect(model.phase == .needsToken)
        // Nothing was sent.
        #expect(log.all.isEmpty)
    }

    /// Todoist with a token: tasks with project names, soonest first; add and complete.
    @Test func todoistLoadsAddsAndCompletes() async throws {
        // The settings, on Todoist.
        let settings = makeSettings("todoist")
        // Pick Todoist.
        settings[RemindersSettings.source] = .todoist
        // A log.
        let log = RequestLog()
        // The model, with a token in memory.
        let model = makeModel(
            settings: settings, access: AccessSwitch(.denied), store: FakeReminderStore(),
            fetcher: todoistFetcher(log: log),
            secrets: InMemorySecretStore([RemindersSettings.todoistTokenAccount: "test-token"]))
        // Load.
        await model.refresh()
        // Shown.
        #expect(model.phase == .ready)
        // Overdue first, with project names.
        #expect(model.tasks.map(\.title) == ["Renew passport", "Team call"])
        // Project names as details.
        #expect(model.tasks.map(\.detail) == ["Inbox", "Work"])
        // The default destination is the Inbox.
        #expect(model.destinationName == "Inbox")
        // Pick Work.
        model.setDestination("6Jf8VQXxpwv56VQ8")
        // Type a task.
        model.draft = "Book flights"
        // Add it.
        await model.add()
        // The POST.
        let post = try #require(log.all.first { $0.httpMethod == "POST" })
        // Its body.
        let body = try JSONDecoder().decode([String: String].self, from: try #require(post.httpBody))
        // Title and project, no date.
        #expect(body == ["content": "Book flights", "project_id": "6Jf8VQXxpwv56VQ8"])
        // Complete the first task.
        await model.complete(model.tasks[0])
        // The close request.
        #expect(log.all.last?.url?.path == "/api/v1/tasks/6X7rM8997g3RQmvh/close")
        // No notice.
        #expect(model.notice == nil)
    }

    /// A refused token shows Todoist's message in the tab.
    @Test func todoistRefusedTokenFailsVisibly() async {
        // The settings, on Todoist.
        let settings = makeSettings("refused")
        // Pick Todoist.
        settings[RemindersSettings.source] = .todoist
        // The model, answering 401.
        let model = makeModel(
            settings: settings, access: AccessSwitch(.denied), store: FakeReminderStore(),
            fetcher: todoistFetcher(log: RequestLog(), status: 401),
            secrets: InMemorySecretStore([RemindersSettings.todoistTokenAccount: "wrong"]))
        // Load.
        await model.refresh()
        // Failed with the token message.
        #expect(model.phase == .failed(TodoistError.unauthorized.localizedDescription))
    }

    // MARK: Feature

    /// Starting needs no permission, registers the Reminders descriptor, adds the tab and card and
    /// touches nothing; stopping removes everything.
    @Test func startsWithoutAccessAndCleansUp() async throws {
        // Needs nothing to start.
        #expect(RemindersFeature.requiredPermissions.isEmpty)
        // Fresh services.
        let permissions = PermissionsCenter()
        // An empty tab bar.
        let tabs = TabRegistry()
        // An empty card registry.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: RemindersFeature.id, settings: makeSettings("feature"), permissions: permissions, tabs: tabs,
            homeCards: cards)
        // A log that must stay empty.
        let log = RequestLog()
        // The fake database.
        let store = FakeReminderStore()
        // The feature over fakes.
        let feature = RemindersFeature(
            context: context, store: store,
            fetcher: FixtureFetcher { request in
                // Record any request.
                log.append(request)
                // None expected.
                return nil
            }, secrets: InMemorySecretStore())
        // Start.
        try await feature.start()
        // The descriptor is listed.
        #expect(permissions.descriptor(for: .reminders) != nil)
        // The tab and the card.
        #expect(tabs.tabs.map(\.id) == [RemindersFeature.tabID])
        // On Home by default.
        #expect(cards.card(id: RemindersFeature.cardID)?.showsByDefault == true)
        // Nothing loaded, nothing sent.
        #expect(await store.calls == 0 && log.all.isEmpty)
        // Stop.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty && tabs.tabs.isEmpty && cards.cards.isEmpty)
    }
}
