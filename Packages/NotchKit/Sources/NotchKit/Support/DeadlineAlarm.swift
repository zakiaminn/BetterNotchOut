// Foundation provides basic types.
import Foundation

/// Wakes once at a deadline on the continuous clock, and never in between.
///
/// A running timer needs exactly one wake-up: when it ends. Features hold one per deadline and
/// cancel it when they stop. This sleeps until that instant with a
/// small tolerance (so macOS can coalesce it with other wake-ups) and then calls back. Changing the
/// deadline (pause, +1 min) cancels the sleep and starts a new one.
@MainActor
public final class DeadlineAlarm {
    /// How late macOS may deliver the wake-up so it can batch it with others; well under the
    /// 100 ms-per-hour drift budget.
    public static let tolerance: Duration = .milliseconds(20)

    /// The sleep in flight, if any.
    private var task: Task<Void, Never>?
    /// The deadline being waited for.
    public private(set) var deadline: ContinuousClock.Instant?

    /// Creates an idle alarm.
    public init() {}

    /// Whether a wake-up is scheduled.
    public var isArmed: Bool {
        // A sleep in flight means armed.
        task != nil
    }

    /// Schedules the wake-up, replacing any earlier one.
    /// - Parameters:
    ///   - deadline: When to wake, on the continuous clock.
    ///   - tolerance: How late it may be. Give more where nobody notices, so the Mac wakes up less often.
    ///   - fire: Runs on the main actor at the deadline; not called if cancelled first.
    public func arm(
        at deadline: ContinuousClock.Instant, tolerance: Duration = DeadlineAlarm.tolerance,
        fire: @escaping @MainActor () -> Void
    ) {
        // An unchanged deadline keeps the sleep already in flight.
        guard deadline != self.deadline || task == nil else { return }
        // Drop the earlier sleep.
        task?.cancel()
        // Remember the new deadline.
        self.deadline = deadline
        // Sleep until it in a task on the main actor.
        task = Task { @MainActor [weak self] in
            // Sleep on the continuous clock, so time asleep counts toward the deadline.
            do {
                // Wait for the deadline, allowing some coalescing.
                try await Task.sleep(until: deadline, tolerance: tolerance, clock: .continuous)
            } catch {
                // Cancelled: the deadline moved or the timer stopped.
                return
            }
            // Forget the finished sleep before calling back, so the callback can re-arm.
            self?.task = nil
            // Forget the deadline too.
            self?.deadline = nil
            // Wake the owner.
            fire()
        }
    }

    /// Cancels the wake-up, if any.
    public func cancel() {
        // Stop the sleep.
        task?.cancel()
        // Nothing in flight.
        task = nil
        // No deadline.
        deadline = nil
    }
}

/// Conversion for APIs that take seconds.
extension Duration {
    /// The duration in seconds, as a `TimeInterval`.
    public var timeInterval: TimeInterval {
        // Whole seconds plus the attosecond fraction.
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
