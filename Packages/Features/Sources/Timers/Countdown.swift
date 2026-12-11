// Foundation provides basic types.
import Foundation
// NotchKit provides Duration.timeInterval.
import NotchKit

/// A countdown timer as a plain value (TIME-01).
///
/// It never counts ticks: a running countdown stores its deadline on the continuous clock and
/// every question ("how long is left?") is answered from that deadline and the time asked. The
/// feature schedules one wake-up at the deadline; nothing runs in between.
struct Countdown: Equatable, Sendable {
    /// Where the countdown is.
    enum Phase: Equatable, Sendable {
        /// Set but not started; shows its full length.
        case idle
        /// Counting down to a deadline.
        case running(deadline: ContinuousClock.Instant)
        /// Stopped part-way with this much left.
        case paused(remaining: Duration)
        /// Reached zero (the alarm rings until it's dismissed).
        case finished(at: ContinuousClock.Instant)
    }

    /// The length it was set to; a restart or repeat starts from this.
    private(set) var length: Duration
    /// Where it is now.
    private(set) var phase: Phase = .idle

    /// Creates an idle countdown.
    /// - Parameter length: How long it runs; negative lengths count as zero.
    init(length: Duration) {
        // Never negative.
        self.length = max(.zero, length)
    }

    /// Whether it's counting down.
    var isRunning: Bool {
        // Only the running phase counts.
        if case .running = phase { return true }
        // Anything else isn't.
        return false
    }

    /// Whether it's paused part-way.
    var isPaused: Bool {
        // Only the paused phase counts.
        if case .paused = phase { return true }
        // Anything else isn't.
        return false
    }

    /// Whether it reached zero and hasn't been reset.
    var isFinished: Bool {
        // Only the finished phase counts.
        if case .finished = phase { return true }
        // Anything else isn't.
        return false
    }

    /// Whether it was started and not reset (running, paused or ringing).
    var isActive: Bool {
        // Idle is the only inactive phase.
        phase != .idle
    }

    /// The deadline while running, else nil.
    var deadline: ContinuousClock.Instant? {
        // Only a running countdown has one.
        if case .running(let deadline) = phase { return deadline }
        // Paused, idle and finished countdowns don't.
        return nil
    }

    /// How long is left at a moment, never negative.
    /// - Parameter now: The moment, on the continuous clock.
    func remaining(at now: ContinuousClock.Instant) -> Duration {
        // Each phase answers differently.
        switch phase {
        case .idle:
            // The full length.
            return length
        case .running(let deadline):
            // From the deadline, so late ticks never add up.
            return max(.zero, deadline - now)
        case .paused(let remaining):
            // Frozen while paused.
            return remaining
        case .finished:
            // Nothing left.
            return .zero
        }
    }

    /// The fraction already elapsed, 0 to 1, for progress rings.
    /// - Parameter now: The moment.
    func progress(at now: ContinuousClock.Instant) -> Double {
        // A zero-length countdown is complete.
        guard length > .zero else { return 1 }
        // One minus the share left, clamped.
        return min(1, max(0, 1 - remaining(at: now).timeInterval / length.timeInterval))
    }

    /// Changes the length while idle (the running length changes with `add`).
    /// - Parameter newLength: The new length; negative counts as zero.
    mutating func setLength(_ newLength: Duration) {
        // Only an idle countdown takes a new length directly.
        guard phase == .idle else { return }
        // Never negative.
        length = max(.zero, newLength)
    }

    /// Starts from the full length.
    /// - Parameter now: The moment it starts.
    mutating func start(at now: ContinuousClock.Instant) {
        // Nothing to count down from zero.
        guard length > .zero else { return }
        // The deadline is one length away.
        phase = .running(deadline: now + length)
    }

    /// Freezes what's left.
    /// - Parameter now: The moment it pauses.
    mutating func pause(at now: ContinuousClock.Instant) {
        // Only a running countdown can pause.
        guard case .running(let deadline) = phase else { return }
        // Keep the time left, measured now.
        phase = .paused(remaining: max(.zero, deadline - now))
    }

    /// Continues from where it paused.
    /// - Parameter now: The moment it resumes.
    mutating func resume(at now: ContinuousClock.Instant) {
        // Only a paused countdown can resume.
        guard case .paused(let remaining) = phase else { return }
        // A new deadline that far from now.
        phase = .running(deadline: now + remaining)
    }

    /// Adds time ("+1 min"); a finished countdown starts running again with the extra time.
    /// - Parameters:
    ///   - extra: How much to add.
    ///   - now: The moment it's added.
    mutating func add(_ extra: Duration, at now: ContinuousClock.Instant) {
        // Each phase grows differently.
        switch phase {
        case .idle:
            // A longer countdown.
            length += extra
        case .running(let deadline):
            // A later deadline.
            phase = .running(deadline: deadline + extra)
        case .paused(let remaining):
            // More time waiting.
            phase = .paused(remaining: remaining + extra)
        case .finished:
            // Snooze: run again for the extra time.
            phase = .running(deadline: now + extra)
        }
    }

    /// How late an end may be noticed and the next round still start exactly at the old
    /// deadline. Beyond this (the Mac was asleep) the next round starts when it's noticed.
    static let chainingWindow: Duration = .seconds(5)

    /// Starts a finished countdown over, from the moment it was due when that was recent, so
    /// back-to-back rounds add no drift.
    /// - Parameter now: The moment the end is handled.
    mutating func restartFromEnd(at now: ContinuousClock.Instant) {
        // Only a finished countdown restarts this way.
        guard case .finished(let due) = phase else { return }
        // Chain to the old deadline when it was noticed promptly, else start now.
        let start = now - due <= Self.chainingWindow ? due : now
        // Back to idle.
        phase = .idle
        // Run again for the full length.
        self.start(at: start)
    }

    /// Back to idle at the full length.
    mutating func reset() {
        // Forget the deadline.
        phase = .idle
    }

    /// Marks the countdown finished if its deadline has passed.
    /// - Parameter now: The moment to check.
    /// - Returns: True when it just finished.
    @discardableResult
    mutating func finishIfDue(at now: ContinuousClock.Instant) -> Bool {
        // Only a running countdown can finish, and only once its deadline passed.
        guard case .running(let deadline) = phase, now >= deadline else { return false }
        // Record when it was due, not when we noticed.
        phase = .finished(at: deadline)
        // It just finished.
        return true
    }
}

/// When a repeating timer should start over by itself, and when it should stop (TIME-01).
enum TimerRepeatRule {
    /// The longest the user may be away before a repeating timer stops repeating.
    static let longestAway: TimeInterval = 5 * 60

    /// Whether a repeating timer starts over now, or stops because nobody's there.
    ///
    /// The timer stops repeating when the user hasn't touched the Mac for the whole last round,
    /// or for five minutes, whichever is shorter: a reminder nobody sees shouldn't keep ringing.
    /// - Parameters:
    ///   - length: The timer's length.
    ///   - idleSeconds: Seconds since the user's last input.
    static func shouldRepeat(length: Duration, idleSeconds: TimeInterval) -> Bool {
        // Away for a whole round, or for five minutes, means away.
        let awayAfter = min(length.timeInterval, longestAway)
        // Repeat only when someone was there more recently than that.
        return idleSeconds < awayAfter
    }
}
