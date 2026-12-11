// EventKit provides the reminders database.
import EventKit
// Foundation provides Date and Calendar.
import Foundation

/// One incomplete reminder, copied out of EventKit so it can cross actors.
struct ReminderItem: Equatable, Identifiable, Sendable {
    /// EventKit's calendar-item identifier.
    let id: String
    /// What to do.
    let title: String
    /// When it's due, or nil when it has no date.
    let due: Date?
    /// Whether the due date includes a time of day.
    let hasTime: Bool
    /// The identifier of the list it's in.
    let listID: String
    /// The name of the list it's in.
    let listTitle: String
}

/// One Reminders list new reminders can go to.
struct ReminderList: Equatable, Identifiable, Sendable {
    /// EventKit's calendar identifier.
    let id: String
    /// The list's name.
    let title: String
    /// Whether it's the list macOS puts new reminders in.
    let isDefault: Bool
}

/// Why a reminder couldn't be changed.
enum ReminderStoreError: Error, Equatable, LocalizedError {
    /// The reminder is gone (completed or deleted elsewhere).
    case notFound
    /// There's no list to add a reminder to.
    case noList

    /// A short, user-facing description.
    var errorDescription: String? {
        // One line per case.
        switch self {
        // Gone.
        case .notFound: String(localized: "That reminder is no longer there.", bundle: .module)
        // No list.
        case .noList: String(localized: "There's no Reminders list to add to.", bundle: .module)
        }
    }
}

/// The reminders database, behind a protocol so tests use a fake and never touch the user's real
/// reminders.
protocol ReminderStoring: Sendable {
    /// The lists new reminders can go to.
    func lists() async throws -> [ReminderList]
    /// Incomplete reminders due before a moment (so: overdue and due today), soonest first.
    /// - Parameter end: The end of the window, usually the start of tomorrow.
    func dueReminders(before end: Date) async throws -> [ReminderItem]
    /// Adds a reminder.
    /// - Parameters:
    ///   - draft: The title and optional due date.
    ///   - listID: The list, or nil for the default list.
    func add(_ draft: QuickAddDraft, toList listID: String?) async throws
    /// Marks a reminder complete.
    /// - Parameter id: The reminder's identifier.
    func complete(id: String) async throws
    /// Forgets the database connection, so the next call opens a fresh one (after access changes).
    func reset() async
}

/// The real reminders database: one `EKEventStore`, owned by an actor so it's never used from two
/// threads at once and never from the main thread.
///
/// The store is opened on first use, which only happens once the user allowed Reminders access
/// and the list is on screen.
actor EventKitReminderStore: ReminderStoring {
    /// The open database, or nil until first use.
    private var store: EKEventStore?
    /// The calendar used to turn due-date components into dates.
    private let calendar: Calendar

    /// Creates the store; nothing is opened yet.
    /// - Parameter calendar: The calendar for due dates.
    init(calendar: Calendar = .current) {
        // Keep the calendar.
        self.calendar = calendar
    }

    /// The open database, opening it the first time.
    private func eventStore() -> EKEventStore {
        // Already open.
        if let store { return store }
        // Open it.
        let opened = EKEventStore()
        // Keep it.
        store = opened
        // Hand it back.
        return opened
    }

    /// Every list the user can add reminders to.
    func lists() -> [ReminderList] {
        // The database.
        let store = eventStore()
        // The list macOS picks for new reminders.
        let defaultID = store.defaultCalendarForNewReminders()?.calendarIdentifier
        // Writable reminder lists, as plain values.
        return store.calendars(for: .reminder).filter(\.allowsContentModifications).map { list in
            // Copy what the menu shows.
            ReminderList(
                id: list.calendarIdentifier, title: list.title, isDefault: list.calendarIdentifier == defaultID)
        }
    }

    /// Incomplete reminders due before `end`, soonest first.
    /// - Parameter end: The end of the window.
    func dueReminders(before end: Date) async -> [ReminderItem] {
        // The database.
        let store = eventStore()
        // No start date: everything overdue counts too.
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: end, calendars: nil)
        // The calendar, captured for the callback.
        let calendar = calendar
        // EventKit answers on its own queue.
        let items = await withCheckedContinuation { (continuation: CheckedContinuation<[ReminderItem], Never>) in
            // Fetch.
            store.fetchReminders(matching: predicate) { reminders in
                // Copy each reminder into a value before leaving EventKit's queue.
                let items = (reminders ?? []).map { Self.item(from: $0, calendar: calendar) }
                // Hand them over.
                continuation.resume(returning: items)
            }
        }
        // Soonest first, then by title.
        return items.sorted { ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title) }
    }

    /// Adds a reminder to a list.
    /// - Parameters:
    ///   - draft: The title and optional due date.
    ///   - listID: The list, or nil for the default list.
    func add(_ draft: QuickAddDraft, toList listID: String?) throws {
        // The database.
        let store = eventStore()
        // The chosen list if it still exists, otherwise the default one.
        let list = listID.flatMap { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewReminders()
        // Nowhere to add it.
        guard let list else { throw ReminderStoreError.noList }
        // A new reminder in that database.
        let reminder = EKReminder(eventStore: store)
        // Its title.
        reminder.title = draft.title
        // Its list.
        reminder.calendar = list
        // A due date, if one was typed.
        if let due = draft.due {
            // Day only, or day and time.
            let units: Set<Calendar.Component> =
                draft.hasTime ? [.year, .month, .day, .hour, .minute] : [.year, .month, .day]
            // Reminders stores due dates as components.
            reminder.dueDateComponents = calendar.dateComponents(units, from: due)
            // A time means "remind me then", as the Reminders app does.
            if draft.hasTime {
                // An alert at the due time.
                reminder.addAlarm(EKAlarm(absoluteDate: due))
            }
        }
        // Save and commit at once.
        try store.save(reminder, commit: true)
    }

    /// Marks a reminder complete.
    /// - Parameter id: The reminder's identifier.
    func complete(id: String) throws {
        // The database.
        let store = eventStore()
        // Find it.
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            // Completed or deleted elsewhere.
            throw ReminderStoreError.notFound
        }
        // Tick it.
        reminder.isCompleted = true
        // Save and commit at once.
        try store.save(reminder, commit: true)
    }

    /// Closes the database; the next call opens a fresh one that sees new access rights.
    func reset() {
        // Forget it.
        store = nil
    }

    /// Copies a reminder into a value.
    /// - Parameters:
    ///   - reminder: The EventKit reminder.
    ///   - calendar: The calendar for its due date.
    private static func item(from reminder: EKReminder, calendar: Calendar) -> ReminderItem {
        // Its due-date components, if any.
        let components = reminder.dueDateComponents
        // A component set with an hour has a time of day.
        let hasTime = components?.hour != nil
        // The due moment (the components' own time zone wins when they carry one).
        let due = components.flatMap { calendar.date(from: $0) }
        // Copy the fields.
        return ReminderItem(
            id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: due, hasTime: hasTime,
            listID: reminder.calendar?.calendarIdentifier ?? "", listTitle: reminder.calendar?.title ?? "")
    }
}
