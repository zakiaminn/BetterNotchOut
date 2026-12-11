// Foundation provides Calendar and TimeZone.
import Foundation

/// Whether the market is open, for the notch ticker (CAL-12): the provider's own session when it
/// reports one, else US hours, 9:30 to 16:00 in New York on weekdays. Holidays are known only
/// through the provider. Pure, so every rule is tested.
enum MarketHours {
    /// New York, where US exchanges keep their hours.
    static let newYork = TimeZone(identifier: "America/New_York") ?? .gmt
    /// The open, in minutes after midnight in New York.
    static let openMinute = 9 * 60 + 30
    /// The close, in minutes after midnight in New York.
    static let closeMinute = 16 * 60

    /// A Gregorian calendar in New York.
    static var calendar: Calendar {
        // Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        // In New York's zone, with its daylight saving.
        calendar.timeZone = newYork
        // Hand it back.
        return calendar
    }

    /// Whether a day is a weekday in New York.
    /// - Parameter date: Any moment in the day.
    static func isWeekday(_ date: Date) -> Bool {
        // Sunday is 1, Saturday 7.
        (2...6).contains(calendar.component(.weekday, from: date))
    }

    /// Whether US markets keep regular hours at a moment.
    /// - Parameter date: The moment.
    static func isUSMarketOpen(at date: Date) -> Bool {
        // Weekends are closed.
        guard isWeekday(date) else { return false }
        // The time in New York.
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        // As minutes after midnight.
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        // Between the open and the close.
        return minute >= openMinute && minute < closeMinute
    }

    /// The next US open after a moment.
    /// - Parameter date: The moment.
    static func nextUSOpen(after date: Date) -> Date {
        // The calendar.
        let calendar = calendar
        // Start with today in New York.
        var day = calendar.startOfDay(for: date)
        // A week is always enough to reach a weekday.
        for _ in 0..<8 {
            // A weekday whose 9:30 is still ahead.
            if isWeekday(day),
                let open = calendar.date(
                    bySettingHour: openMinute / 60, minute: openMinute % 60, second: 0, of: day),
                open > date
            {
                // The first one still ahead.
                return open
            }
            // The next day.
            day = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
        }
        // Unreachable; a day later keeps the caller going.
        return date.addingTimeInterval(86_400)
    }

    /// Whether the market is open, from the provider's sessions when they say, else US hours.
    ///
    /// A session that holds the moment means open. A session that hasn't started yet (Yahoo
    /// reports the next one before the open, also across weekends and holidays) means closed. A
    /// session that ended earlier the same New York day means closed (early closes). Otherwise the
    /// provider's data is from an earlier day, so US hours decide.
    /// - Parameters:
    ///   - sessions: The sessions the watchlist's quotes reported.
    ///   - date: The moment.
    static func isOpen(sessions: [TradingPeriod], at date: Date) -> Bool {
        // Any session open now.
        if sessions.contains(where: { $0.contains(date) }) { return true }
        // A session still to come.
        if sessions.contains(where: { date < $0.start }) { return false }
        // The calendar.
        let calendar = calendar
        // A session that ended today.
        if sessions.contains(where: { calendar.isDate($0.end, inSameDayAs: date) }) { return false }
        // Nothing current from the provider.
        return isUSMarketOpen(at: date)
    }

    /// When the market opens next: the earliest session the provider announced, else the next
    /// US open.
    /// - Parameters:
    ///   - sessions: The sessions the watchlist's quotes reported.
    ///   - date: The moment.
    static func nextOpen(sessions: [TradingPeriod], after date: Date) -> Date {
        // Announced sessions still ahead.
        let upcoming = sessions.map(\.start).filter { $0 > date }
        // The earliest, else US hours.
        return upcoming.min() ?? nextUSOpen(after: date)
    }
}
