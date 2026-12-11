// Foundation provides Calendar and Date.
import Foundation
// NotchKit provides SettingValue.
import NotchKit

/// One stretch of a Pomodoro cycle (TIME-03).
enum PomodoroPhase: String, Sendable, CaseIterable {
    /// Working.
    case focus
    /// A short rest between focus sessions.
    case shortBreak
    /// A longer rest after several focus sessions.
    case longBreak

    /// Whether it's one of the breaks.
    var isBreak: Bool {
        // Everything but focus.
        self != .focus
    }
}

/// The lengths and rules of a Pomodoro cycle, from Settings.
struct PomodoroPlan: Equatable, Sendable {
    /// Length of a focus session.
    var focus: Duration = .minutes(25)
    /// Length of a short break.
    var shortBreak: Duration = .minutes(5)
    /// Length of a long break.
    var longBreak: Duration = .minutes(15)
    /// Focus sessions before a long break.
    var sessionsBeforeLongBreak = 4
    /// Start each break as soon as focus ends.
    var autoStartBreaks = true
    /// Start the next focus session as soon as a break ends.
    var autoStartFocus = false

    /// The length of a phase.
    /// - Parameter phase: The phase.
    func length(of phase: PomodoroPhase) -> Duration {
        // One length per phase.
        switch phase {
        case .focus:
            // Work.
            return focus
        case .shortBreak:
            // Short rest.
            return shortBreak
        case .longBreak:
            // Long rest.
            return longBreak
        }
    }
}

/// What happened when a Pomodoro phase ran out.
struct PomodoroTransition: Equatable, Sendable {
    /// The phase that just ended.
    let ended: PomodoroPhase
    /// The phase now set up.
    let next: PomodoroPhase
    /// Whether the next phase started by itself (auto-continue).
    let autoStarted: Bool
    /// The focused time to add to the stats (zero for breaks).
    let focusedTime: Duration
}

/// A Pomodoro cycle as a plain value (TIME-03): focus, short break, focus, … long break.
///
/// The current phase is a `Countdown`, so it shares its drift-free deadline.
struct Pomodoro: Equatable, Sendable {
    /// Lengths and auto-continue rules.
    var plan: PomodoroPlan {
        // Keep an idle phase's length in step with the plan.
        didSet { countdown.setLength(plan.length(of: phase)) }
    }
    /// The phase set up now.
    private(set) var phase: PomodoroPhase = .focus
    /// The phase's countdown.
    private(set) var countdown: Countdown
    /// Focus sessions finished since the last long break.
    private(set) var completedInCycle = 0

    /// How late a phase's end may be noticed and the next phase still start exactly at the old
    /// deadline. Beyond this (the Mac was asleep) the next phase starts when it's noticed.
    static let chainingWindow: Duration = .seconds(5)

    /// Creates an idle cycle at the start of a focus session.
    /// - Parameter plan: Lengths and rules.
    init(plan: PomodoroPlan = PomodoroPlan()) {
        // Keep the plan.
        self.plan = plan
        // A focus-length countdown.
        self.countdown = Countdown(length: plan.focus)
    }

    /// Whether the current phase is counting down.
    var isRunning: Bool {
        // Ask the countdown.
        countdown.isRunning
    }

    /// Whether the cycle was started and not reset.
    var isActive: Bool {
        // Started this phase, or finished at least one focus session this cycle.
        countdown.isActive || completedInCycle > 0 || phase != .focus
    }

    /// Whether the user is in a running focus session (for distraction blocking and sounds).
    var isFocusing: Bool {
        // Focus phase, counting.
        phase == .focus && countdown.isRunning
    }

    /// Starts or resumes the current phase.
    /// - Parameter now: The moment.
    mutating func start(at now: ContinuousClock.Instant) {
        // Paused phases resume; idle ones start from the full length.
        if countdown.isPaused {
            // Continue.
            countdown.resume(at: now)
        } else if !countdown.isRunning {
            // Begin.
            countdown.start(at: now)
        }
    }

    /// Pauses the current phase.
    /// - Parameter now: The moment.
    mutating func pause(at now: ContinuousClock.Instant) {
        // Freeze the countdown.
        countdown.pause(at: now)
    }

    /// The phase that follows one, given how many focus sessions are done.
    /// - Parameters:
    ///   - phase: The phase that ends.
    ///   - completed: Focus sessions done in this cycle, counting the one that just ended.
    func phase(after phase: PomodoroPhase, completed: Int) -> PomodoroPhase {
        // Breaks lead back to focus.
        guard phase == .focus else { return .focus }
        // Every Nth focus session earns the long break.
        let every = max(1, plan.sessionsBeforeLongBreak)
        // Long or short.
        return completed % every == 0 ? .longBreak : .shortBreak
    }

    /// Ends the current phase if its deadline passed and sets up the next.
    ///
    /// When auto-continue applies, the next phase starts at the old deadline (not when this is
    /// noticed) so chained phases add no drift, unless the end is noticed much later.
    /// - Parameter now: The moment to check.
    /// - Returns: What changed, or nil when the phase isn't due.
    mutating func completeIfDue(at now: ContinuousClock.Instant) -> PomodoroTransition? {
        // The deadline, while running.
        guard let deadline = countdown.deadline, now >= deadline else { return nil }
        // The phase that ends.
        let ended = phase
        // Count a finished focus session.
        if ended == .focus { completedInCycle += 1 }
        // The next phase.
        let next = phase(after: ended, completed: completedInCycle)
        // A long break closes the cycle.
        if ended == .longBreak { completedInCycle = 0 }
        // Whether the next one starts by itself.
        let autoStart = next.isBreak ? plan.autoStartBreaks : plan.autoStartFocus
        // Set up the next phase.
        phase = next
        // A fresh countdown of its length.
        countdown = Countdown(length: plan.length(of: next))
        // Start it at the old deadline when noticed promptly, else now.
        if autoStart { countdown.start(at: now - deadline <= Self.chainingWindow ? deadline : now) }
        // Report the change.
        return PomodoroTransition(
            ended: ended, next: next, autoStarted: autoStart,
            focusedTime: ended == .focus ? plan.focus : .zero)
    }

    /// Ends the current phase early and sets up the next one without starting it or counting
    /// the skipped session.
    mutating func skip() {
        // The phase being skipped.
        let ended = phase
        // A skipped focus session still moves the cycle on, so the long break comes on time.
        if ended == .focus { completedInCycle += 1 }
        // The next phase, as if the skipped one had ended.
        let next = phase(after: ended, completed: completedInCycle)
        // A skipped long break still closes the cycle.
        if ended == .longBreak { completedInCycle = 0 }
        // Set up the next phase.
        phase = next
        // Idle, full length.
        countdown = Countdown(length: plan.length(of: next))
    }

    /// Back to an idle first focus session.
    mutating func reset() {
        // A fresh cycle with the same plan.
        self = Pomodoro(plan: plan)
    }
}

/// Pomodoro totals: per day, the streak and all time (TIME-03). Stored locally only.
struct PomodoroStats: Equatable, Sendable {
    /// One day's totals.
    struct Day: Equatable, Sendable {
        /// Focus sessions finished.
        var sessions = 0
        /// Minutes focused.
        var minutes = 0
    }

    /// Totals per day, keyed "yyyy-MM-dd" in the user's time zone.
    private(set) var days: [String: Day] = [:]
    /// Focus sessions finished, all time.
    private(set) var totalSessions = 0
    /// Minutes focused, all time.
    private(set) var totalMinutes = 0

    /// Days kept in the per-day list; older days only count toward the totals.
    static let keptDays = 400

    /// Creates empty stats.
    init() {}

    /// The key for a date's day.
    /// - Parameters:
    ///   - date: Any moment in the day.
    ///   - calendar: The calendar to use (the user's, by default).
    static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        // The date's year, month and day.
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        // Zero-padded, so keys sort as dates.
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// Records one finished focus session.
    /// - Parameters:
    ///   - minutes: Its length in minutes.
    ///   - date: When it finished.
    ///   - calendar: The calendar for the day boundary.
    mutating func record(minutes: Int, on date: Date, calendar: Calendar = .current) {
        // The day it belongs to.
        let key = Self.dayKey(for: date, calendar: calendar)
        // One more session that day.
        days[key, default: Day()].sessions += 1
        // And its minutes.
        days[key, default: Day()].minutes += minutes
        // All-time totals.
        totalSessions += 1
        // All-time minutes.
        totalMinutes += minutes
        // Forget the oldest days beyond the limit.
        prune()
    }

    /// A day's totals.
    /// - Parameters:
    ///   - date: Any moment in the day.
    ///   - calendar: The calendar for the day boundary.
    func day(_ date: Date, calendar: Calendar = .current) -> Day {
        // Missing days are empty.
        days[Self.dayKey(for: date, calendar: calendar)] ?? Day()
    }

    /// Consecutive days with at least one session, ending today, or yesterday if today has none
    /// yet (a streak isn't broken until the day is over).
    /// - Parameters:
    ///   - today: Now.
    ///   - calendar: The calendar for day boundaries.
    func streak(asOf today: Date, calendar: Calendar = .current) -> Int {
        // Start today, or yesterday when today is still empty.
        var cursor =
            day(today, calendar: calendar).sessions > 0
            ? today : (calendar.date(byAdding: .day, value: -1, to: today) ?? today)
        // Days counted so far.
        var count = 0
        // Walk back while each day has a session.
        while day(cursor, calendar: calendar).sessions > 0 {
            // One more day.
            count += 1
            // The day before.
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            // Move back.
            cursor = previous
        }
        // The run of days.
        return count
    }

    /// Clears everything.
    mutating func reset() {
        // Empty stats.
        self = PomodoroStats()
    }

    /// Drops the oldest days beyond `keptDays`.
    private mutating func prune() {
        // Nothing to do under the limit.
        guard days.count > Self.keptDays else { return }
        // Keys sort as dates; keep the newest.
        let kept = Set(days.keys.sorted().suffix(Self.keptDays))
        // Remove the rest.
        days = days.filter { kept.contains($0.key) }
    }

    /// The stats as strings for the settings store: totals first, then one entry per day.
    var encoded: [String] {
        // "total <sessions> <minutes>", then "yyyy-MM-dd <sessions> <minutes>" sorted by day.
        ["total \(totalSessions) \(totalMinutes)"]
            + days.keys.sorted().compactMap { key in
                // The day's totals.
                days[key].map { "\(key) \($0.sessions) \($0.minutes)" }
            }
    }

    /// Reads stats written by `encoded`, skipping malformed entries.
    /// - Parameter entries: The stored strings.
    init(encoded entries: [String]) {
        // Read each entry.
        for entry in entries {
            // Three space-separated fields.
            let fields = entry.split(separator: " ")
            // Skip anything else.
            guard fields.count == 3, let sessions = Int(fields[1]), let minutes = Int(fields[2]) else { continue }
            // The first field says what it is.
            if fields[0] == "total" {
                // All-time totals.
                totalSessions = sessions
                // All-time minutes.
                totalMinutes = minutes
            } else {
                // One day.
                days[String(fields[0])] = Day(sessions: sessions, minutes: minutes)
            }
        }
    }
}
