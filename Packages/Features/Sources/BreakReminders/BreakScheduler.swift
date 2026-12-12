// Foundation provides TimeInterval.
import Foundation
// NotchKit provides DeadlineAlarm and SettingValue.
import NotchKit

/// The kinds of break reminder (TIME-06).
enum BreakKind: String, CaseIterable, Sendable {
    /// 20-20-20: every 20 minutes, look at something 20 feet away for 20 seconds.
    case eyes
    /// Stand up and move.
    case stand
    /// Drink some water.
    case water
    /// The user's own reminder text.
    case custom

    /// Minutes between reminders by default.
    var defaultMinutes: Int {
        // One each.
        switch self {
        case .eyes:
            // The 20 of 20-20-20.
            return 20
        case .stand:
            // About once an hour.
            return 50
        case .water:
            // Every hour.
            return 60
        case .custom:
            // Every half hour.
            return 30
        }
    }

    /// Whether it's on by default (when the feature is on).
    var isOnByDefault: Bool {
        // Only the eye break.
        self == .eyes
    }

    /// The SF Symbol shown with it.
    var systemImage: String {
        // One each.
        switch self {
        case .eyes:
            // An eye.
            return "eye"
        case .stand:
            // A standing figure.
            return "figure.stand"
        case .water:
            // A drop.
            return "drop.fill"
        case .custom:
            // A bell.
            return "bell"
        }
    }
}

/// What to do when a reminder comes due.
enum BreakDecision: Equatable, Sendable {
    /// Show it.
    case remind
    /// The user is away, which is a break already: start the interval over without a reminder.
    case away
    /// It's a bad moment (a call, full screen, a presentation): try again shortly.
    case quiet

    /// Decides from how long the user has been idle and whether it's a quiet moment.
    /// - Parameters:
    ///   - idleSeconds: Seconds since the last keyboard or mouse input.
    ///   - awaySeconds: Idle this long counts as being away.
    ///   - isQuietTime: Whether a call, full-screen app or presentation is on.
    static func decide(idleSeconds: TimeInterval, awaySeconds: TimeInterval, isQuietTime: Bool) -> BreakDecision {
        // Away: they're already on a break.
        if idleSeconds >= awaySeconds { return .away }
        // A bad moment: wait.
        if isQuietTime { return .quiet }
        // Remind.
        return .remind
    }
}

/// Says how long the user has been idle and whether now is a quiet moment.
@MainActor
protocol BreakConditions {
    /// Seconds since the last keyboard or mouse input.
    var idleSeconds: TimeInterval { get }
    /// Whether a call, a full-screen app or a presentation is on (may ask the window server, so async).
    func isQuietTime() async -> Bool
}

/// One alarm per reminder kind; each fires after its interval, asks the conditions and either
/// reminds, starts over (away) or snoozes (quiet).
@MainActor
final class BreakScheduler {
    /// How long a quiet moment postpones a reminder.
    let snooze: Duration
    /// Idle this long counts as being away.
    var awaySeconds: TimeInterval = 300
    /// The interval of each enabled kind.
    private(set) var intervals: [BreakKind: Duration] = [:]
    /// One alarm per enabled kind.
    private var alarms: [BreakKind: DeadlineAlarm] = [:]
    /// The idle and quiet checks.
    private let conditions: any BreakConditions
    /// Shows a reminder.
    var onRemind: (@MainActor (BreakKind) -> Void)?

    /// Creates a scheduler with nothing armed.
    /// - Parameters:
    ///   - conditions: The idle and quiet checks.
    ///   - snooze: How long a quiet moment postpones a reminder.
    init(conditions: any BreakConditions, snooze: Duration = .seconds(120)) {
        // The checks.
        self.conditions = conditions
        // The snooze.
        self.snooze = snooze
    }

    /// Whether a kind's alarm is armed (tests).
    /// - Parameter kind: The kind.
    func isArmed(_ kind: BreakKind) -> Bool {
        // Armed when its alarm is.
        alarms[kind]?.isArmed ?? false
    }

    /// Sets which kinds run and how often; kinds whose interval didn't change keep their deadline.
    /// - Parameter intervals: The interval per enabled kind.
    func configure(_ intervals: [BreakKind: Duration]) {
        // Kinds turned off.
        for kind in self.intervals.keys where intervals[kind] == nil {
            // Stop its alarm.
            alarms[kind]?.cancel()
            // Forget it.
            alarms[kind] = nil
        }
        // Kinds that are new or changed.
        for (kind, interval) in intervals where self.intervals[kind] != interval {
            // Arm from now.
            arm(kind, after: interval)
        }
        // Remember the set.
        self.intervals = intervals
    }

    /// Starts every interval over from now (after the user was away).
    func restartAll() {
        // Each enabled kind.
        for (kind, interval) in intervals {
            // Arm from now.
            arm(kind, after: interval)
        }
    }

    /// Stops everything.
    func cancelAll() {
        // Each alarm.
        for alarm in alarms.values { alarm.cancel() }
        // Forget them.
        alarms = [:]
        // And the intervals.
        intervals = [:]
    }

    /// Arms a kind's alarm.
    /// - Parameters:
    ///   - kind: The kind.
    ///   - delay: How long from now.
    private func arm(_ kind: BreakKind, after delay: Duration) {
        // Its alarm, made once.
        let alarm = alarms[kind] ?? DeadlineAlarm()
        // Keep it.
        alarms[kind] = alarm
        // Fire after the delay.
        alarm.arm(at: .now + delay) { [weak self] in
            // Decide what to do.
            self?.due(kind)
        }
    }

    /// A kind came due: ask the conditions, then remind, start over or snooze.
    /// - Parameter kind: The kind.
    private func due(_ kind: BreakKind) {
        // Still enabled.
        guard let interval = intervals[kind] else { return }
        // Idle time now, before any await.
        let idle = conditions.idleSeconds
        // Away: start over without asking anything else.
        if BreakDecision.decide(idleSeconds: idle, awaySeconds: awaySeconds, isQuietTime: false) == .away {
            // A fresh interval.
            arm(kind, after: interval)
            // Done.
            return
        }
        // The quiet check may ask the window server, off the main thread.
        Task { @MainActor [weak self] in
            // The scheduler may be gone or the kind turned off meanwhile.
            guard let self, let interval = self.intervals[kind] else { return }
            // Is it a bad moment?
            let quiet = await self.conditions.isQuietTime()
            // Decide.
            switch BreakDecision.decide(idleSeconds: idle, awaySeconds: self.awaySeconds, isQuietTime: quiet) {
            case .remind:
                // Show it.
                self.onRemind?(kind)
                // The next one after a full interval.
                self.arm(kind, after: interval)
            case .away:
                // Start over.
                self.arm(kind, after: interval)
            case .quiet:
                // Try again shortly.
                self.arm(kind, after: self.snooze)
            }
        }
    }
}
