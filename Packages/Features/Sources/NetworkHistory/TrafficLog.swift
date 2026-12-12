// Foundation provides calendars and dates.
import Foundation
// SystemBridge provides the interface counters.
import SystemBridge

/// Bytes in both directions.
struct TrafficTotals: Codable, Equatable, Sendable {
    /// Received.
    var received: UInt64 = 0
    /// Sent.
    var sent: UInt64 = 0

    /// Both directions together.
    var all: UInt64 {
        // Added up.
        received + sent
    }

    /// Adds two amounts.
    /// - Parameters:
    ///   - lhs: One.
    ///   - rhs: The other.
    static func + (lhs: TrafficTotals, rhs: TrafficTotals) -> TrafficTotals {
        // Each direction.
        TrafficTotals(received: lhs.received + rhs.received, sent: lhs.sent + rhs.sent)
    }
}

/// One day's traffic, by kind of connection.
struct TrafficDay: Codable, Equatable, Sendable {
    /// Over Wi-Fi.
    var wifi = TrafficTotals()
    /// Over a cable.
    var ethernet = TrafficTotals()

    /// Both together.
    var all: TrafficTotals {
        // Added up.
        wifi + ethernet
    }

    /// Adds two days.
    /// - Parameters:
    ///   - lhs: One.
    ///   - rhs: The other.
    static func + (lhs: TrafficDay, rhs: TrafficDay) -> TrafficDay {
        // Each kind.
        TrafficDay(wifi: lhs.wifi + rhs.wifi, ethernet: lhs.ethernet + rhs.ethernet)
    }
}

/// How much went over the network, day by day, for a year.
struct TrafficLog: Codable, Equatable, Sendable {
    /// How many days are kept.
    static let keptDays = 366

    /// Each day's traffic, keyed by its date as "2026-03-09".
    private(set) var days: [String: TrafficDay] = [:]

    /// A day's key: year, month and day, so keys sort by time.
    /// - Parameters:
    ///   - date: A moment in the day.
    ///   - calendar: The user's calendar.
    static func key(_ date: Date, calendar: Calendar) -> String {
        // The parts; years, months and days of the user's own time zone.
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        // Always as wide, so text order is time order.
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Adds what went through since the last count, and forgets days over a year old.
    /// - Parameters:
    ///   - counters: The counters now.
    ///   - earlier: The counters at the last count.
    ///   - date: Now.
    ///   - calendar: The user's calendar.
    /// - Returns: Whether anything was added.
    mutating func add(
        _ counters: [InterfaceCounters], since earlier: [InterfaceCounters], on date: Date, calendar: Calendar
    ) -> Bool {
        // The earlier counters by interface.
        let before = Dictionary(earlier.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        // What's new.
        var new = TrafficDay()
        // Each interface that was there before.
        for interface in counters {
            // One that came back counts from zero again; then everything so far is new.
            guard let old = before[interface.name] else { continue }
            // Received since.
            let received = interface.received >= old.received ? interface.received - old.received : interface.received
            // Sent since.
            let sent = interface.sent >= old.sent ? interface.sent - old.sent : interface.sent
            // Both.
            let totals = TrafficTotals(received: received, sent: sent)
            // By kind.
            switch interface.kind {
            // Wi-Fi.
            case .wifi: new.wifi = new.wifi + totals
            // A cable.
            case .ethernet: new.ethernet = new.ethernet + totals
            }
        }
        // Nothing went through.
        guard new.all.all > 0 else { return false }
        // Today.
        let key = Self.key(date, calendar: calendar)
        // Added.
        days[key] = (days[key] ?? TrafficDay()) + new
        // The oldest day kept.
        if let oldest = calendar.date(byAdding: .day, value: -Self.keptDays, to: date) {
            // Its key.
            let limit = Self.key(oldest, calendar: calendar)
            // Anything before it goes.
            days = days.filter { $0.key >= limit }
        }
        // Something was.
        return true
    }

    /// The traffic of one day, month or year.
    /// - Parameters:
    ///   - span: `.day`, `.month` or `.year`.
    ///   - date: A moment in it.
    ///   - calendar: The user's calendar.
    func total(of span: Calendar.Component, containing date: Date, calendar: Calendar) -> TrafficDay {
        // How much of the key must match: the year, the month or all of it.
        let length = span == .year ? 4 : span == .month ? 7 : 10
        // The beginning they share.
        let beginning = Self.key(date, calendar: calendar).prefix(length)
        // Added up.
        return days.filter { $0.key.hasPrefix(beginning) }.values.reduce(TrafficDay(), +)
    }

    /// The last days, oldest first, with empty ones for days without traffic.
    /// - Parameters:
    ///   - count: How many.
    ///   - date: Today.
    ///   - calendar: The user's calendar.
    func recent(_ count: Int, until date: Date, calendar: Calendar) -> [(date: Date, traffic: TrafficDay)] {
        // From the first day to today.
        (0..<count).reversed().compactMap { back in
            // That day.
            calendar.date(byAdding: .day, value: -back, to: date).map { day in
                // What went through.
                (day, days[Self.key(day, calendar: calendar)] ?? TrafficDay())
            }
        }
    }
}
