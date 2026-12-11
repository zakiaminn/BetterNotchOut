// Foundation provides Date and Calendar.
import Foundation
// NotchKit provides settings, permissions, secrets and HTTP errors.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// What the list is showing.
enum RemindersPhase: Equatable, Sendable {
    /// Nothing loaded yet.
    case idle
    /// Loading for the first time.
    case loading
    /// Apple Reminders is picked but access isn't allowed.
    case needsAccess
    /// Todoist is picked but no token is saved.
    case needsToken
    /// Loading failed; the message says why.
    case failed(String)
    /// The tasks are shown.
    case ready
}

/// The tasks the Reminders tab and card show, from Apple Reminders or Todoist (CAL-07).
///
/// It loads only while one of its views is on screen and reloads when EventKit reports a change,
/// never on a timer.
@MainActor
@Observable
final class RemindersModel {
    /// What the list is showing.
    private(set) var phase: RemindersPhase = .idle
    /// Due and overdue tasks, soonest first.
    private(set) var tasks: [TaskRow] = []
    /// The lists or projects new tasks can go to.
    private(set) var destinations: [TaskDestination] = []
    /// A problem with the last add or complete, shown under the field until the next action.
    private(set) var notice: String?
    /// Whether an add is being sent.
    private(set) var isAdding = false
    /// Whether the "Allow access" button has asked macOS since the feature started.
    private(set) var hasAskedForAccess = false
    /// The quick-add field's text.
    var draft = "" {
        // Re-read the date as the user types, for the preview.
        didSet { preview = parser.parse(draft) }
    }
    /// The title and date read from `draft`, or nil when it's blank.
    private(set) var preview: QuickAddDraft?

    /// Typed preferences.
    @ObservationIgnored private let settings: SettingsStore
    /// Permission states and requests.
    @ObservationIgnored private let permissions: PermissionsCenter
    /// The reminders database.
    @ObservationIgnored private let store: any ReminderStoring
    /// Todoist's API.
    @ObservationIgnored private let client: TodoistClient
    /// Where the Todoist token is kept.
    @ObservationIgnored private let secrets: any SecretStoring
    /// Reads dates out of the quick-add text.
    @ObservationIgnored private let parser: QuickAddParser
    /// The calendar that decides where a day starts.
    @ObservationIgnored let calendar: Calendar
    /// The current moment; tests pass a fixed one.
    @ObservationIgnored let now: @Sendable () -> Date
    /// Starts work from a button or notification; the feature routes it through its ledger.
    @ObservationIgnored var run: @MainActor (@escaping @MainActor () async -> Void) -> Void = { operation in
        // Without a feature (previews), a plain task.
        Task { await operation() }
    }
    /// How many of the model's views are on screen.
    @ObservationIgnored private(set) var visibleViews = 0
    /// Whether something changed while no view was on screen.
    @ObservationIgnored private var isStale = true
    /// When the tasks were last loaded.
    @ObservationIgnored private var lastLoaded: Date?
    /// How long a load counts as fresh when a view appears again, in seconds.
    static let freshFor: TimeInterval = 60

    /// Creates the model; nothing loads until a view appears.
    /// - Parameters:
    ///   - settings: Typed preferences.
    ///   - permissions: Permission states and requests.
    ///   - store: The reminders database.
    ///   - client: Todoist's API.
    ///   - secrets: Where the Todoist token is kept.
    ///   - calendar: The calendar that decides where a day starts.
    ///   - now: The current moment.
    init(
        settings: SettingsStore, permissions: PermissionsCenter, store: any ReminderStoring, client: TodoistClient,
        secrets: any SecretStoring, calendar: Calendar = .current, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        // Keep the store.
        self.settings = settings
        // Keep the permissions.
        self.permissions = permissions
        // Keep the database.
        self.store = store
        // Keep the API client.
        self.client = client
        // Keep the secrets.
        self.secrets = secrets
        // Keep the calendar.
        self.calendar = calendar
        // Keep the clock.
        self.now = now
        // A parser in the same calendar.
        parser = QuickAddParser(calendar: calendar)
    }

    /// Where tasks come from.
    var source: TaskSourceKind {
        // Read live.
        settings[RemindersSettings.source]
    }

    /// The ID of the list or project new tasks go to; empty means the default.
    var destinationID: String {
        // The setting for the current source.
        switch source {
        // A Reminders list.
        case .appleReminders: settings[RemindersSettings.reminderList]
        // A Todoist project.
        case .todoist: settings[RemindersSettings.todoistProject]
        }
    }

    /// The name of the list or project new tasks go to.
    var destinationName: String {
        // The chosen one, then the default one, then the source's own word for it.
        destinations.first { $0.id == destinationID }?.name ?? destinations.first(where: \.isDefault)?.name
            ?? (source == .todoist
                ? String(localized: "Inbox", bundle: .module) : String(localized: "Default list", bundle: .module))
    }

    /// Picks where new tasks go.
    /// - Parameter id: A list or project ID; empty for the default.
    func setDestination(_ id: String) {
        // Save it for the current source.
        switch source {
        // A Reminders list.
        case .appleReminders: settings[RemindersSettings.reminderList] = id
        // A Todoist project.
        case .todoist: settings[RemindersSettings.todoistProject] = id
        }
    }

    // MARK: Visibility

    /// A view showing the tasks appeared: load if needed.
    func viewAppeared() {
        // One more on screen.
        visibleViews += 1
        // The first view loads.
        guard visibleViews == 1 else { return }
        // Loaded a moment ago and nothing changed since: keep it (switching tabs costs nothing).
        if !isStale, let lastLoaded, now().timeIntervalSince(lastLoaded) < Self.freshFor { return }
        // Load now.
        run { [weak self] in
            // Fresh tasks.
            await self?.refresh()
        }
    }

    /// A view showing the tasks went away.
    func viewDisappeared() {
        // One fewer on screen, never below zero.
        visibleViews = max(0, visibleViews - 1)
    }

    /// The reminders database changed (EventKit's notification).
    func storeChanged() {
        // Todoist doesn't care about EventKit.
        guard source == .appleReminders else { return }
        // Reload now, or on the next appearance.
        reloadWhenVisible()
    }

    /// A permission changed: reopen the database so new access applies, and reload.
    func permissionsChanged() {
        // Only Apple Reminders depends on permissions.
        guard source == .appleReminders else { return }
        // Reopen the database, then reload if visible.
        run { [weak self, store] in
            // A fresh connection sees the new access.
            await store.reset()
            // Reload if anyone's looking.
            if let self, self.visibleViews > 0 { await self.refresh() } else { self?.isStale = true }
        }
    }

    /// The source changed in Settings: forget the old tasks and load the new ones.
    func sourceChanged() {
        // The old source's tasks.
        tasks = []
        // And its lists.
        destinations = []
        // And any old message.
        notice = nil
        // Back to the start.
        phase = .idle
        // Reload now, or on the next appearance.
        reloadWhenVisible()
    }

    /// Reloads now when a view is on screen, or marks the list stale for the next appearance.
    private func reloadWhenVisible() {
        // Nobody's looking: reload on the next appearance.
        guard visibleViews > 0 else {
            // Remember to reload.
            isStale = true
            // Done.
            return
        }
        // Reload now.
        run { [weak self] in
            // Fresh tasks.
            await self?.refresh()
        }
    }

    // MARK: Loading

    /// Loads the tasks and destinations from the current source.
    func refresh() async {
        // Fresh as of now.
        isStale = false
        // Remember when.
        lastLoaded = now()
        // A spinner only on the first load, so reloads don't flicker.
        if tasks.isEmpty && phase != .needsAccess && phase != .needsToken { phase = .loading }
        // Load from the chosen source.
        do {
            // One loader per source.
            switch source {
            // EventKit.
            case .appleReminders: try await loadReminders()
            // Todoist's API.
            case .todoist: try await loadTodoist()
            }
        } catch {
            // Say why.
            phase = .failed(error.localizedDescription)
        }
    }

    /// Loads from Apple Reminders, or asks for access.
    private func loadReminders() async throws {
        // The state may be stale or unchecked; checking only reads it, it never prompts.
        if permissions.state(of: .reminders) != .granted { await permissions.refresh() }
        // Without access, offer the button instead.
        guard permissions.state(of: .reminders) == .granted else {
            // No tasks.
            tasks = []
            // Ask.
            phase = .needsAccess
            // Done.
            return
        }
        // The end of today.
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now())) ?? now()
        // Due and overdue reminders.
        let reminders = try await store.dueReminders(before: end)
        // The lists.
        let lists = try await store.lists()
        // As rows.
        tasks = reminders.map { reminder in
            // Same fields, the list name as detail.
            TaskRow(
                id: reminder.id, title: reminder.title, due: reminder.due, hasTime: reminder.hasTime,
                detail: reminder.listTitle)
        }
        // As destinations.
        destinations = lists.map { TaskDestination(id: $0.id, name: $0.title, isDefault: $0.isDefault) }
        // Shown.
        phase = .ready
    }

    /// Loads from Todoist, or asks for a token.
    private func loadTodoist() async throws {
        // The token, read off the main thread.
        guard let token = await readToken() else {
            // No tasks.
            tasks = []
            // Ask for a token.
            phase = .needsToken
            // Done.
            return
        }
        // Today's and overdue tasks.
        let todoistTasks = try await client.dueTasks(token: token)
        // The projects.
        let projects = try await client.projects(token: token)
        // Project names by ID.
        let names = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        // As rows, soonest first.
        tasks = todoistTasks.map { task in
            // The due date, read in the user's calendar.
            let due = task.due?.resolved(in: calendar)
            // Same fields, the project name as detail.
            return TaskRow(
                id: task.id, title: task.content, due: due?.date, hasTime: due?.hasTime ?? false,
                detail: names[task.projectId] ?? "")
        }.sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) }
        // As destinations.
        destinations = projects.map { project in
            // The Inbox is the default.
            TaskDestination(id: project.id, name: project.name, isDefault: project.inboxProject == true)
        }
        // Shown.
        phase = .ready
    }

    /// The saved Todoist token, read on a background thread (Keychain calls can block).
    private func readToken() async -> String? {
        // The store, captured for the background task.
        let secrets = secrets
        // Read it away from the main thread.
        let token = await Task.detached {
            // The Keychain lookup.
            secrets.secret(for: RemindersSettings.todoistTokenAccount)
        }.value
        // Blank counts as none.
        guard let token, !token.isEmpty else { return nil }
        // Hand it back.
        return token
    }

    // MARK: Actions

    /// Asks macOS for Reminders access, then reloads.
    func requestAccess() async {
        // From now on a refusal sends the user to System Settings instead.
        hasAskedForAccess = true
        // macOS's own prompt (only shown if the user hasn't answered before).
        await permissions.request(.reminders)
        // A fresh connection sees the new access.
        await store.reset()
        // Reload.
        await refresh()
    }

    /// Whether macOS still says no after asking, so the button should open System Settings (macOS
    /// shows its prompt only once; the permission check can't tell "never asked" from "refused").
    var accessWasDenied: Bool {
        // Asked here, and still not allowed.
        hasAskedForAccess && permissions.state(of: .reminders) != .granted
    }

    /// Opens Privacy & Security → Reminders.
    func openPrivacySettings() {
        // Deep link.
        permissions.openSystemSettings(for: .reminders)
    }

    /// Adds the previewed task to the chosen list or project, then reloads.
    func add() async {
        // Nothing typed, or already sending.
        guard let draft = preview, !isAdding else { return }
        // Sending.
        isAdding = true
        // Done sending, however it ends.
        defer { isAdding = false }
        // No old message.
        notice = nil
        // The chosen destination; empty means the default.
        let destination = destinationID.isEmpty ? nil : destinationID
        // Send it.
        do {
            // One way per source.
            switch source {
            // EventKit.
            case .appleReminders:
                // Add to the list.
                try await store.add(draft, toList: destination)
            // Todoist.
            case .todoist:
                // The token, or a message.
                guard let token = await readToken() else {
                    // Ask for one.
                    phase = .needsToken
                    // Done.
                    return
                }
                // Add to the project.
                try await client.addTask(draft, projectID: destination, token: token, calendar: calendar)
            }
            // Ready for the next one.
            self.draft = ""
            // Show it if it's due today or earlier.
            await refresh()
        } catch {
            // Say why, and keep the text.
            notice = error.localizedDescription
        }
    }

    /// Completes a task: it leaves the list at once, and comes back if completing fails.
    /// - Parameter task: The task.
    func complete(_ task: TaskRow) async {
        // No old message.
        notice = nil
        // Take it off the list straight away.
        tasks.removeAll { $0.id == task.id }
        // Send it.
        do {
            // One way per source.
            switch source {
            // EventKit.
            case .appleReminders:
                // Tick it.
                try await store.complete(id: task.id)
            // Todoist.
            case .todoist:
                // The token, or a message.
                guard let token = await readToken() else {
                    // Ask for one.
                    phase = .needsToken
                    // Done.
                    return
                }
                // Close it.
                try await client.closeTask(id: task.id, token: token)
            }
        } catch {
            // Say why.
            notice = error.localizedDescription
            // Put the list back as it really is.
            await refresh()
        }
    }
}
