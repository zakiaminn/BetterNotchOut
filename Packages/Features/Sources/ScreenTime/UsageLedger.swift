// Foundation provides Date and Calendar.
import Foundation

/// Seconds of use per app per day, stored locally (TIME-11).
struct UsageLedger: Codable, Equatable, Sendable {
    /// Day key ("yyyy-MM-dd", the user's time zone) → bundle ID → seconds in front.
    private(set) var days: [String: [String: Double]] = [:]

    /// Days kept (five weeks covers "this week" with room to spare).
    static let keptDays = 35

    /// Creates an empty ledger.
    init() {}

    /// The key for a date's day.
    /// - Parameters:
    ///   - date: Any moment in the day.
    ///   - calendar: The calendar to use.
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        // The date's parts.
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        // Zero-padded, so keys sort as dates.
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Adds the time an app was in front, split at midnight so each day gets its share.
    /// - Parameters:
    ///   - app: The app's bundle ID.
    ///   - start: When it came to the front (or counting resumed).
    ///   - end: When it left (or counting paused).
    ///   - calendar: The calendar for day boundaries.
    mutating func add(_ app: String, from start: Date, to end: Date, calendar: Calendar = .current) {
        // Nothing for empty or backwards spans (a clock change).
        guard end > start else { return }
        // Walk the span one day at a time.
        var cursor = start
        // Until the end.
        while cursor < end {
            // The next midnight after the cursor.
            let midnight = calendar.nextDate(
                after: cursor, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime)
            // This piece ends at midnight or the end, whichever comes first.
            let pieceEnd = min(end, midnight ?? end)
            // Add the piece to its day.
            days[Self.dayKey(for: cursor, calendar: calendar), default: [:]][app, default: 0] +=
                pieceEnd.timeIntervalSince(cursor)
            // On to the next day.
            cursor = pieceEnd
        }
        // Forget the oldest days.
        prune()
    }

    /// Seconds per app on one day.
    /// - Parameters:
    ///   - date: Any moment in the day.
    ///   - calendar: The calendar for day boundaries.
    func usage(on date: Date, calendar: Calendar = .current) -> [String: Double] {
        // Missing days are empty.
        days[Self.dayKey(for: date, calendar: calendar)] ?? [:]
    }

    /// Seconds per app over the week containing a date (the user's first weekday).
    /// - Parameters:
    ///   - date: Any moment in the week.
    ///   - calendar: The calendar for week and day boundaries.
    func usage(weekOf date: Date, calendar: Calendar = .current) -> [String: Double] {
        // The week's start.
        guard let week = calendar.dateInterval(of: .weekOfYear, for: date) else { return usage(on: date) }
        // Sum of each day.
        var total: [String: Double] = [:]
        // Seven days.
        for offset in 0..<7 {
            // The day.
            guard let day = calendar.date(byAdding: .day, value: offset, to: week.start) else { continue }
            // Add its usage.
            total.merge(usage(on: day, calendar: calendar), uniquingKeysWith: +)
        }
        // The week.
        return total
    }

    /// Drops the oldest days beyond `keptDays`.
    private mutating func prune() {
        // Under the limit: nothing to do.
        guard days.count > Self.keptDays else { return }
        // Keys sort as dates; keep the newest.
        let kept = Set(days.keys.sorted().suffix(Self.keptDays))
        // Drop the rest.
        days = days.filter { kept.contains($0.key) }
    }
}
