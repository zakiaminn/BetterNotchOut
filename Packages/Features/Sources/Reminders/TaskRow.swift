// Foundation provides Date and Calendar.
import Foundation

/// One task in the list, from either source.
struct TaskRow: Equatable, Identifiable, Sendable {
    /// The source's own ID for it.
    let id: String
    /// What to do.
    let title: String
    /// When it's due, or nil.
    let due: Date?
    /// Whether the due date has a time of day.
    let hasTime: Bool
    /// The list or project it's in.
    let detail: String

    /// Whether it's past due: a timed task after its time, a day-only task after its day.
    /// - Parameters:
    ///   - now: The current moment.
    ///   - calendar: The calendar that decides where a day starts.
    func isOverdue(now: Date, calendar: Calendar) -> Bool {
        // Undated tasks are never late.
        guard let due else { return false }
        // Timed: late once the time passes; day-only: late from the next day on.
        return hasTime ? due < now : due < calendar.startOfDay(for: now)
    }

    /// A short due label: "17:00" for later today, "Today", "Yesterday", "Tomorrow" or a date.
    /// - Parameters:
    ///   - now: The current moment.
    ///   - calendar: The calendar that decides where a day starts.
    func dueLabel(now: Date, calendar: Calendar) -> String? {
        // Undated tasks have no label.
        guard let due else { return nil }
        // Ask the shared formatter.
        return DueLabel.text(for: due, hasTime: hasTime, now: now, calendar: calendar)
    }
}

/// One place new tasks can go: a Reminders list or a Todoist project.
struct TaskDestination: Equatable, Identifiable, Sendable {
    /// The source's own ID for it.
    let id: String
    /// Its name.
    let name: String
    /// Whether new tasks go there when nothing is chosen.
    let isDefault: Bool
}

/// Words for a due date, shared by the list and the quick-add preview.
enum DueLabel {
    /// "17:00" for a time today, "Today", "Yesterday", "Tomorrow", or the date, with a time when
    /// there is one.
    /// - Parameters:
    ///   - due: The due moment.
    ///   - hasTime: Whether it has a time of day.
    ///   - now: The current moment.
    ///   - calendar: The calendar that decides where a day starts.
    static func text(for due: Date, hasTime: Bool, now: Date, calendar: Calendar) -> String {
        // The time on its own, in the user's style.
        let time = due.formatted(
            Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
        // Whole days from today to the due day: 0 today, -1 yesterday, 1 tomorrow.
        let offset = calendar.dateComponents(
            [.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: due)
        ).day
        // A time today needs no day word.
        if offset == 0 && hasTime { return time }
        // The day's name relative to today, or nil when it's further away.
        let day: String? =
            switch offset {
            // "Today".
            case 0: String(localized: "Today", bundle: .module)
            // "Yesterday".
            case -1: String(localized: "Yesterday", bundle: .module)
            // "Tomorrow".
            case 1: String(localized: "Tomorrow", bundle: .module)
            // Further away: spelled out below.
            default: nil
            }
        // Dates in the calendar's own zone.
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
        // The day's name, or a short date like "Fri 18 Dec".
        let dayText = day ?? due.formatted(style.weekday(.abbreviated).day().month(.abbreviated))
        // Add the time when there is one.
        return hasTime ? String(localized: "\(dayText), \(time)", bundle: .module) : dayText
    }
}
