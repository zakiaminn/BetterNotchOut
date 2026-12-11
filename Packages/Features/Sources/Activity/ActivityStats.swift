// Foundation provides Date, Calendar and sqrt.
import Foundation
// NotchKit provides TapEvent.
import NotchKit
// os provides OSAllocatedUnfairLock.
import os

/// Input counted since the last drain. Counts only, never what was typed or clicked.
struct ActivityCounts: Equatable, Sendable {
    /// Keys pressed (auto-repeats not counted).
    var keystrokes = 0
    /// Mouse buttons pressed.
    var clicks = 0
    /// How far the pointer moved, in points.
    var pointerPoints = 0.0

    /// Whether nothing was counted.
    var isEmpty: Bool {
        // All zero.
        keystrokes == 0 && clicks == 0 && pointerPoints == 0
    }

    /// What one event adds.
    /// - Parameter event: An event from the tap.
    static func of(_ event: TapEvent) -> ActivityCounts {
        // One kind each.
        switch event.type {
        case .keyDown:
            // A key, unless it's an auto-repeat.
            return ActivityCounts(keystrokes: event.isRepeat ? 0 : 1)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            // A click.
            return ActivityCounts(clicks: 1)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            // The distance moved.
            return ActivityCounts(
                pointerPoints: (event.deltaX * event.deltaX + event.deltaY * event.deltaY).squareRoot())
        default:
            // Nothing else counts.
            return ActivityCounts()
        }
    }

    /// Adds another count.
    /// - Parameter other: The count to add.
    mutating func add(_ other: ActivityCounts) {
        // Keys.
        keystrokes += other.keystrokes
        // Clicks.
        clicks += other.clicks
        // Distance.
        pointerPoints += other.pointerPoints
    }
}

/// Counts events on the tap's thread; the main actor drains it now and then (TIME-10).
final class ActivityCounter: Sendable {
    /// What's been counted since the last drain.
    private let pending = OSAllocatedUnfairLock(initialState: ActivityCounts())

    /// Creates an empty counter.
    init() {}

    /// Counts one event (tap thread; cheap: a lock and a few adds).
    /// - Parameter event: The event.
    func count(_ event: TapEvent) {
        // What it adds.
        let delta = ActivityCounts.of(event)
        // Nothing: don't even take the lock.
        guard !delta.isEmpty else { return }
        // Add under the lock.
        pending.withLock { $0.add(delta) }
    }

    /// Takes everything counted so far, leaving the counter empty.
    func drain() -> ActivityCounts {
        // Swap under the lock.
        pending.withLock { counts in
            // What was counted.
            let drained = counts
            // Start over.
            counts = ActivityCounts()
            // Hand it out.
            return drained
        }
    }
}

/// One day of activity.
struct ActivityDay: Codable, Equatable, Sendable {
    /// Keys pressed.
    var keystrokes = 0
    /// Clicks.
    var clicks = 0
    /// Pointer distance, in meters on the screen.
    var meters = 0.0
    /// Minutes spent in Pomodoro focus.
    var focusMinutes = 0.0

    /// A rough estimate of the energy typing, clicking and mousing took, in kilocalories.
    /// Shown as an estimate: about 1.5 cal per key, 1 cal per click and 30 cal per meter of
    /// pointer travel.
    var calories: Double {
        // Keys, clicks and hand travel.
        Double(keystrokes) * 0.0015 + Double(clicks) * 0.001 + meters * 0.03
    }

    /// Experience points earned: a tenth per key, a fifth per click, one per meter and two per
    /// focus minute.
    var experience: Double {
        // Sum of the parts.
        Double(keystrokes) * 0.1 + Double(clicks) * 0.2 + meters + focusMinutes * 2
    }

    /// Adds another day's activity.
    /// - Parameter other: The activity to add.
    mutating func add(_ other: ActivityDay) {
        // Keys.
        keystrokes += other.keystrokes
        // Clicks.
        clicks += other.clicks
        // Distance.
        meters += other.meters
        // Focus.
        focusMinutes += other.focusMinutes
    }
}

/// The daily goals that fill the three rings.
struct ActivityGoals: Equatable, Sendable {
    /// Move: meters of pointer travel.
    var meters = 100.0
    /// Type: keys pressed.
    var keystrokes = 5_000
    /// Focus: minutes in Pomodoro focus.
    var focusMinutes = 120

    /// How full each ring is (0 to past 1) for a day.
    /// - Parameter day: The day's activity.
    func rings(for day: ActivityDay) -> (move: Double, type: Double, focus: Double) {
        // Each against its goal (a zero goal counts as met).
        (
            meters > 0 ? day.meters / meters : 1,
            keystrokes > 0 ? Double(day.keystrokes) / Double(keystrokes) : 1,
            focusMinutes > 0 ? day.focusMinutes / Double(focusMinutes) : 1
        )
    }
}

/// Activity per day plus all-time totals, stored locally (TIME-10).
struct ActivityHistory: Codable, Equatable, Sendable {
    /// Activity per day, keyed "yyyy-MM-dd" in the user's time zone.
    private(set) var days: [String: ActivityDay] = [:]
    /// All-time totals (they keep counting after old days are dropped).
    private(set) var total = ActivityDay()

    /// Days kept in the per-day list.
    static let keptDays = 400

    /// Creates an empty history.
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

    /// Adds activity to a day and to the totals.
    /// - Parameters:
    ///   - activity: What happened.
    ///   - date: When.
    ///   - calendar: The calendar for the day boundary.
    mutating func record(_ activity: ActivityDay, on date: Date, calendar: Calendar = .current) {
        // Into the day.
        days[Self.dayKey(for: date, calendar: calendar), default: ActivityDay()].add(activity)
        // Into the totals.
        total.add(activity)
        // Forget the oldest days beyond the limit.
        if days.count > Self.keptDays {
            // Keys sort as dates; keep the newest.
            let kept = Set(days.keys.sorted().suffix(Self.keptDays))
            // Drop the rest.
            days = days.filter { kept.contains($0.key) }
        }
    }

    /// A day's activity.
    /// - Parameters:
    ///   - date: Any moment in the day.
    ///   - calendar: The calendar for the day boundary.
    func day(_ date: Date, calendar: Calendar = .current) -> ActivityDay {
        // Missing days are empty.
        days[Self.dayKey(for: date, calendar: calendar)] ?? ActivityDay()
    }
}

/// Levels from experience: level n needs 50·n·(n−1) points (0, 100, 300, 600, 1000…).
enum ActivityLevel {
    /// The points needed to reach a level.
    /// - Parameter level: The level (1 or more).
    static func threshold(_ level: Int) -> Double {
        // 50·n·(n−1).
        50 * Double(level) * Double(level - 1)
    }

    /// The level for some experience.
    /// - Parameter experience: Points earned.
    static func level(for experience: Double) -> Int {
        // Solve 50·n·(n−1) ≤ xp for the largest n.
        var level = max(1, Int(((1 + (1 + 8 * max(0, experience) / 100).squareRoot()) / 2).rounded(.down)))
        // Guard against rounding just past a boundary.
        while threshold(level + 1) <= experience { level += 1 }
        // And just before one.
        while level > 1 && threshold(level) > experience { level -= 1 }
        // The level.
        return level
    }

    /// How far through the current level some experience is, 0 to 1.
    /// - Parameter experience: Points earned.
    static func progress(for experience: Double) -> Double {
        // The current level.
        let level = level(for: experience)
        // Its start.
        let start = threshold(level)
        // The next level's start.
        let end = threshold(level + 1)
        // The fraction between them.
        return (experience - start) / (end - start)
    }
}
