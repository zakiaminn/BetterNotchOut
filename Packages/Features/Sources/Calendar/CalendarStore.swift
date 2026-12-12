// AppKit provides NSColor, for calendar colors.
import AppKit
// EventKit provides the user's calendars and reminders.
import EventKit
// Foundation provides dates.
import Foundation
// NotchKit provides the calendars and reminders access check.
import NotchKit

/// The user's macOS calendars and reminders (accounts from System Settings → Internet Accounts:
/// iCloud, Google, Outlook/Exchange, and local calendars).
///
/// A protocol so tests use a fake and never read or change the owner's real calendars.
protocol CalendarStoring: Sendable {
    /// Whether events may be read.
    func eventAccess() async -> CalendarAccess
    /// Whether reminders may be read.
    func reminderAccess() async -> CalendarAccess
    /// Every event calendar.
    func calendars() async -> [CalendarInfo]
    /// The calendar new events go to unless the user picks another.
    func defaultCalendarID() async -> String?
    /// Event occurrences overlapping an interval, from every calendar.
    /// - Parameter interval: The window.
    func events(in interval: DateInterval) async -> [CalendarEvent]
    /// Incomplete reminders due by a moment (overdue ones included).
    /// - Parameter date: The latest due date.
    func dueReminders(through date: Date) async -> [DueReminder]
    /// Adds or changes a one-off event and returns its identifier (CAL-02).
    /// - Parameter draft: The event.
    func save(_ draft: EventDraft) async throws -> String
    /// Deletes a one-off event (CAL-02).
    /// - Parameter systemIdentifier: Its EventKit identifier.
    func deleteEvent(systemIdentifier: String) async throws
    /// Marks a reminder done.
    /// - Parameter id: Its EventKit identifier.
    func completeReminder(id: String) async throws
}

/// Why a change to the user's calendars failed.
enum CalendarStoreError: Error, LocalizedError {
    /// The event or reminder no longer exists.
    case notFound
    /// The event repeats, so it can't be changed from the notch (only one-off events can).
    case repeating
    /// The calendar doesn't accept changes.
    case readOnly

    /// A short, user-facing description.
    var errorDescription: String? {
        // One line per case.
        switch self {
        // Gone.
        case .notFound: String(localized: "That event no longer exists.", bundle: .module)
        // Repeating.
        case .repeating: String(localized: "Repeating events can only be changed in Calendar.", bundle: .module)
        // Read-only.
        case .readOnly: String(localized: "That calendar can't be changed.", bundle: .module)
        }
    }
}

/// The real store: EventKit, on its own actor so fetches never block the main thread.
actor SystemCalendarStore: CalendarStoring {
    /// EventKit's database; replaced after access is first granted so it sees the calendars.
    private var store = EKEventStore()
    /// What was already granted when the current store was made.
    private var storeAccess: Set<EKEntityType> = []

    /// Creates the store; nothing is read and nothing is asked until a method runs.
    init() {}

    /// Maps EventKit's authorization to ours.
    /// - Parameter status: EventKit's status.
    private static func access(_ status: EKAuthorizationStatus) -> CalendarAccess {
        // Only full access lets us read.
        switch status {
        // Granted.
        case .fullAccess: .granted
        // Never asked.
        case .notDetermined: .notDetermined
        // Denied, restricted, write-only, or the deprecated "authorized" (which macOS 14 no longer reports).
        default: .denied
        }
    }

    /// Reads the current access, and remakes the store when something was just granted.
    /// - Parameter entity: Events or reminders.
    private func access(to entity: EKEntityType) async -> CalendarAccess {
        // The shared check knows about answers given while the app runs.
        let access = Self.access(await EventKitAccess.shared.status(for: entity))
        // Not allowed.
        guard access == .granted else {
            // A later grant needs a new store again.
            storeAccess.remove(entity)
            // Done.
            return access
        }
        // A store made before the grant doesn't see what it covers.
        if storeAccess.insert(entity).inserted { store = EKEventStore() }
        // Allowed.
        return access
    }

    /// Whether events may be read.
    func eventAccess() async -> CalendarAccess {
        // Calendars.
        await access(to: .event)
    }

    /// Whether reminders may be read.
    func reminderAccess() async -> CalendarAccess {
        // Reminders.
        await access(to: .reminder)
    }

    /// "#RRGGBB" for a calendar's color.
    /// - Parameter color: The calendar's color.
    private static func hex(_ color: CGColor?) -> String? {
        // Convert to sRGB first.
        guard let color, let rgb = NSColor(cgColor: color)?.usingColorSpace(.sRGB) else { return nil }
        // Two hex digits per channel.
        return String(
            format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()),
            Int((rgb.blueComponent * 255).rounded()))
    }

    /// Every event calendar.
    func calendars() async -> [CalendarInfo] {
        // Nothing without access.
        guard await eventAccess() == .granted else { return [] }
        // The store.
        let store = self.store
        // Each calendar.
        return store.calendars(for: .event).map { calendar in
            // Ours.
            CalendarInfo(
                id: calendar.calendarIdentifier, title: calendar.title, accountTitle: calendar.source?.title ?? "",
                colorHex: Self.hex(calendar.cgColor), source: .system,
                allowsNewEvents: calendar.allowsContentModifications)
        }
    }

    /// The calendar new events go to.
    func defaultCalendarID() async -> String? {
        // Nothing without access.
        guard await eventAccess() == .granted else { return nil }
        // EventKit's default.
        return store.defaultCalendarForNewEvents?.calendarIdentifier
    }

    /// Event occurrences overlapping an interval.
    /// - Parameter interval: The window.
    func events(in interval: DateInterval) async -> [CalendarEvent] {
        // Nothing without access.
        guard await eventAccess() == .granted else { return [] }
        // The store.
        let store = self.store
        // All calendars over the window.
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        // Finds Join links.
        let detector = MeetingLinkDetector()
        // Convert each occurrence.
        return store.events(matching: predicate).compactMap { event in
            // Events without an identifier can't be tracked.
            guard let identifier = event.eventIdentifier, let start = event.startDate, let end = event.endDate else {
                // Skip it.
                return nil
            }
            // The current user's answer, if they're invited.
            let status = event.attendees?.first(where: \.isCurrentUser)?.participantStatus
            // One-off events in writable calendars can be edited from the notch.
            let editable = !event.hasRecurrenceRules && event.calendar.allowsContentModifications
            // Ours.
            return CalendarEvent(
                id: "system:\(identifier):\(start.timeIntervalSince1970)", title: event.title ?? "", start: start,
                end: end, isAllDay: event.isAllDay, location: event.location, notes: event.notes, url: event.url,
                calendarID: event.calendar.calendarIdentifier, calendarTitle: event.calendar.title,
                colorHex: Self.hex(event.calendar.cgColor), source: .system, systemIdentifier: identifier,
                isEditable: editable, isDeclined: status == .declined,
                meetingLink: detector.link(url: event.url, location: event.location, notes: event.notes))
        }
    }

    /// Incomplete reminders due by a moment.
    /// - Parameter date: The latest due date.
    func dueReminders(through date: Date) async -> [DueReminder] {
        // Nothing without access.
        guard await reminderAccess() == .granted else { return [] }
        // The store.
        let store = self.store
        // Incomplete reminders due by then, from every list.
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: date, calendars: nil)
        // EventKit answers through a callback.
        return await withCheckedContinuation { continuation in
            // Fetch.
            store.fetchReminders(matching: predicate) { reminders in
                // Convert on EventKit's queue, keeping only Sendable values.
                let due = (reminders ?? []).map { reminder in
                    // Its due date parts.
                    let parts = reminder.dueDateComponents
                    // Ours.
                    return DueReminder(
                        id: reminder.calendarItemIdentifier, title: reminder.title ?? "",
                        due: parts.flatMap { Calendar.current.date(from: $0) }, hasTime: parts?.hour != nil,
                        listTitle: reminder.calendar?.title ?? "", colorHex: Self.hex(reminder.calendar?.cgColor))
                }
                // Hand them back.
                continuation.resume(returning: due)
            }
        }
    }

    /// Adds or changes a one-off event.
    /// - Parameter draft: The event.
    func save(_ draft: EventDraft) async throws -> String {
        // The store.
        let store = self.store
        // The event to change, or a new one.
        let event: EKEvent
        // Editing an existing event.
        if let identifier = draft.systemIdentifier {
            // It must still exist.
            guard let existing = store.event(withIdentifier: identifier) else { throw CalendarStoreError.notFound }
            // Repeating events are edited in Calendar.
            guard !existing.hasRecurrenceRules else { throw CalendarStoreError.repeating }
            // Change it.
            event = existing
        } else {
            // A new event.
            event = EKEvent(eventStore: store)
        }
        // The calendar: the chosen one, else the default.
        guard let calendar = store.calendar(withIdentifier: draft.calendarID) ?? store.defaultCalendarForNewEvents,
            calendar.allowsContentModifications
        else { throw CalendarStoreError.readOnly }
        // Fill it in.
        event.calendar = calendar
        // Title.
        event.title = draft.title
        // Start.
        event.startDate = draft.start
        // End.
        event.endDate = draft.end
        // All day.
        event.isAllDay = draft.isAllDay
        // Location.
        event.location = draft.location
        // Notes.
        event.notes = draft.notes
        // Save just this event.
        try store.save(event, span: .thisEvent, commit: true)
        // Its identifier.
        return event.eventIdentifier ?? ""
    }

    /// Deletes a one-off event.
    /// - Parameter systemIdentifier: Its EventKit identifier.
    func deleteEvent(systemIdentifier: String) async throws {
        // The store.
        let store = self.store
        // It must exist.
        guard let event = store.event(withIdentifier: systemIdentifier) else { throw CalendarStoreError.notFound }
        // Repeating events are deleted in Calendar.
        guard !event.hasRecurrenceRules else { throw CalendarStoreError.repeating }
        // Remove it.
        try store.remove(event, span: .thisEvent, commit: true)
    }

    /// Marks a reminder done.
    /// - Parameter id: Its EventKit identifier.
    func completeReminder(id: String) async throws {
        // The store.
        let store = self.store
        // It must exist and be a reminder.
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            // Gone.
            throw CalendarStoreError.notFound
        }
        // Done.
        reminder.isCompleted = true
        // Save it.
        try store.save(reminder, commit: true)
    }
}
