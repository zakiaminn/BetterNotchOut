// Foundation provides calendars and dates.
import Foundation
// NotchKit provides feature names.
import NotchKit

/// A feature whose history the review reads. The name is the feature's ID.
enum YearSource: String, CaseIterable, Codable, Sendable {
    /// Keys, clicks, pointer travel and focus time.
    case activity
    /// Time per app.
    case screenTime
    /// Bytes over Wi-Fi and Ethernet.
    case networkHistory
    /// Songs that were identified.
    case songID
}

/// Everything that's counted, for a day, a month or a year.
struct YearTotals: Codable, Equatable, Sendable {
    /// Keys pressed.
    var keystrokes = 0
    /// Clicks.
    var clicks = 0
    /// How far the pointer went.
    var meters = 0.0
    /// Minutes in a focus session.
    var focusMinutes = 0.0
    /// Bytes received and sent.
    var bytes: UInt64 = 0
    /// Seconds per app, by bundle ID.
    var apps: [String: Double] = [:]
    /// Songs identified.
    var songs = 0
    /// How often each artist came up.
    var artists: [String: Int] = [:]

    /// Seconds in all apps.
    var appSeconds: Double {
        // All of them.
        apps.values.reduce(0, +)
    }

    /// Whether nothing was counted.
    var isEmpty: Bool {
        // As it began.
        self == YearTotals()
    }

    /// Adds other totals to these.
    /// - Parameter other: What to add.
    mutating func add(_ other: YearTotals) {
        // Keys.
        keystrokes += other.keystrokes
        // Clicks.
        clicks += other.clicks
        // The pointer.
        meters += other.meters
        // Focus.
        focusMinutes += other.focusMinutes
        // Data.
        bytes += other.bytes
        // App by app.
        apps.merge(other.apps, uniquingKeysWith: +)
        // Songs.
        songs += other.songs
        // Artist by artist.
        artists.merge(other.artists, uniquingKeysWith: +)
    }
}

/// What the other features remember right now: totals per source and day ("2026-12-23").
struct YearHistory: Equatable, Sendable {
    /// The days of each source.
    var days: [YearSource: [String: YearTotals]] = [:]
}

/// A month or a year, named like the beginning of its days: "2026-12" or "2026".
struct YearPeriod: Hashable, Sendable {
    /// The beginning its days have in common.
    let key: String

    /// Whether it's a whole year.
    var isYear: Bool {
        // Without a month.
        key.count == 4
    }

    /// The month of a date.
    /// - Parameters:
    ///   - date: Any time in it.
    ///   - calendar: The user's.
    static func month(of date: Date, calendar: Calendar) -> YearPeriod {
        // Without the day.
        YearPeriod(key: String(YearBook.dayKey(for: date, calendar: calendar).prefix(7)))
    }

    /// The year of a date.
    /// - Parameters:
    ///   - date: Any time in it.
    ///   - calendar: The user's.
    static func year(of date: Date, calendar: Calendar) -> YearPeriod {
        // Without the month and the day.
        YearPeriod(key: String(YearBook.dayKey(for: date, calendar: calendar).prefix(4)))
    }

    /// The year before this one, or before this month's year.
    var previousYear: YearPeriod {
        // One less.
        YearPeriod(key: String(format: "%04d", (Int(key.prefix(4)) ?? 1) - 1))
    }

    /// How people write it: "2026" or "December 2026".
    /// - Parameter calendar: The calendar its numbers are from.
    func title(calendar: Calendar) -> String {
        // Its numbers.
        let parts = key.split(separator: "-").compactMap { Int($0) }
        // Its first day.
        var first = DateComponents(year: parts.first, month: parts.count > 1 ? parts[1] : 1, day: 1)
        // In the calendar the numbers are from.
        first.calendar = calendar
        // Always a real date, but the compiler can't know.
        guard let date = first.date else { return key }
        // In the user's language.
        return isYear ? date.formatted(.dateTime.year()) : date.formatted(.dateTime.month(.wide).year())
    }
}

/// A period's numbers, ready to show.
struct YearSummary: Equatable, Sendable {
    /// Which one.
    let period: YearPeriod
    /// The sums.
    var totals = YearTotals()
    /// How many days have anything.
    var activeDays = 0
    /// The totals of each month, by its number; only for a year.
    var months: [Int: YearTotals] = [:]
}

/// Monthly totals that outlast the histories they're made from (APP-08).
///
/// Screen Time keeps five weeks and the others about a year, so each day is added to its month once it's over.
/// A month remembers which days it has from which source, so no day counts twice, however often it's looked at.
struct YearBook: Codable, Equatable, Sendable {
    /// A month's totals and where they're from.
    struct Month: Codable, Equatable, Sendable {
        /// The sums.
        var totals = YearTotals()
        /// The days that are in them, by source.
        var counted: [String: [Int]] = [:]
    }

    /// Whose file it is.
    static let feature: FeatureID = "yearInReview"

    /// The months, like "2026-12".
    private(set) var months: [String: Month] = [:]
    /// The first day that counts, when the user started over; nil for all there is.
    private(set) var since: String?

    /// Creates an empty book.
    /// - Parameter since: The first day that counts.
    init(since: String? = nil) {
        // Kept.
        self.since = since
    }

    /// A day's name, the same way the histories write it.
    /// - Parameters:
    ///   - date: Any time on it.
    ///   - calendar: The user's.
    static func dayKey(for date: Date, calendar: Calendar) -> String {
        // Its numbers.
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        // In an order that sorts.
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Adds every day that's over and isn't in yet.
    /// - Parameters:
    ///   - history: What the features remember.
    ///   - limit: The first day that isn't over for sure.
    /// - Returns: Whether anything was added.
    @discardableResult
    mutating func add(_ history: YearHistory, before limit: String) -> Bool {
        // Nothing yet.
        var isChanged = false
        // Source by source.
        for (source, days) in history.days {
            // Day by day.
            for (key, totals) in days where key < limit && counts(key, from: source) {
                // Its month.
                var month = months[String(key.prefix(7))] ?? Month()
                // The sums.
                month.totals.add(totals)
                // Not again.
                month.counted[source.rawValue, default: []].append(Int(key.suffix(2)) ?? 0)
                // Kept.
                months[String(key.prefix(7))] = month
                // Worth saving.
                isChanged = true
            }
        }
        // Said.
        return isChanged
    }

    /// Whether a day has yet to be added.
    /// - Parameters:
    ///   - key: The day.
    ///   - source: Whose.
    private func counts(_ key: String, from source: YearSource) -> Bool {
        // Not from before the user started over.
        guard key.count == 10, key >= since ?? "" else { return false }
        // Not in its month yet.
        return !(months[String(key.prefix(7))]?.counted[source.rawValue]?.contains(Int(key.suffix(2)) ?? 0) ?? false)
    }

    /// A period's numbers, today included.
    /// - Parameters:
    ///   - period: The month or the year.
    ///   - history: What the features remember, for the days that aren't in the book yet.
    func summary(of period: YearPeriod, with history: YearHistory) -> YearSummary {
        // A copy that has today as well; only the saved one has to wait.
        var book = self
        // Everything.
        book.add(history, before: "~")
        // The answer.
        var summary = YearSummary(period: period)
        // Its months.
        for (key, month) in book.months where key.hasPrefix(period.key) {
            // The sums.
            summary.totals.add(month.totals)
            // Each day once, whoever counted it.
            summary.activeDays += Set(month.counted.values.joined()).count
            // For the chart.
            if period.isYear, let number = Int(key.suffix(2)) { summary.months[number] = month.totals }
        }
        // Ready.
        return summary
    }
}
