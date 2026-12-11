// Foundation provides Date.
import Foundation
// NotchKit provides the deadline alarm.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Something the feature reacts to: sounds, popups, stats.
enum TimerEvent: Equatable, Sendable {
    /// The countdown reached zero and rings.
    case timerEnded
    /// The countdown ended and started over by itself.
    case timerRepeated
    /// A Pomodoro phase ended.
    case pomodoroPhaseEnded(PomodoroTransition)
}

/// The live state of the timer, stopwatch and Pomodoro, shared by the tab and the island.
///
/// It holds plain values that only change on user actions and at deadlines, so views redraw only
/// then; the seconds shown come from each view's own `TimelineView`, which pauses whenever the
/// view isn't on screen. One `DeadlineAlarm` per running countdown is the only wake-up.
@MainActor
@Observable
final class TimersModel {
    /// The monotonic clock.
    @ObservationIgnored let clock: any TimeSource
    /// How long the user has been away, for repeating timers.
    @ObservationIgnored let idle: any IdleSource
    /// Receives events (alarm, repeat, Pomodoro transitions); set by the feature.
    @ObservationIgnored var onEvent: (@MainActor (TimerEvent) -> Void)?
    /// Runs after any state change, so the feature can update the island; set by the feature.
    @ObservationIgnored var onChange: (@MainActor () -> Void)?

    /// The tool the tab shows.
    var mode: TimerMode = .timer
    /// The countdown (TIME-01).
    private(set) var countdown: Countdown
    /// Whether the countdown starts over when it ends.
    var repeats = false
    /// The stopwatch (TIME-02).
    private(set) var stopwatch = Stopwatch()
    /// The Pomodoro cycle (TIME-03).
    private(set) var pomodoro: Pomodoro
    /// Pomodoro totals.
    private(set) var stats: PomodoroStats
    /// A Pomodoro phase that ended and is waiting for the user (focus doesn't auto-start), shown
    /// as a ringing state until started or dismissed.
    private(set) var pomodoroAwaitingStart = false

    /// Wakes when the countdown ends.
    @ObservationIgnored private let countdownAlarm = DeadlineAlarm()
    /// Wakes when the Pomodoro phase ends.
    @ObservationIgnored private let pomodoroAlarm = DeadlineAlarm()

    /// Creates the model.
    /// - Parameters:
    ///   - clock: The monotonic clock.
    ///   - idle: The idle source.
    ///   - length: The countdown's length.
    ///   - plan: The Pomodoro plan.
    ///   - stats: Stored Pomodoro totals.
    init(
        clock: any TimeSource = SystemTimeSource(), idle: any IdleSource = SystemIdleSource(),
        length: Duration = .minutes(5), plan: PomodoroPlan = PomodoroPlan(), stats: PomodoroStats = PomodoroStats()
    ) {
        // Keep the clock.
        self.clock = clock
        // Keep the idle source.
        self.idle = idle
        // An idle countdown of the given length.
        self.countdown = Countdown(length: length)
        // An idle Pomodoro cycle.
        self.pomodoro = Pomodoro(plan: plan)
        // Stored totals.
        self.stats = stats
    }

    /// Now on the monotonic clock.
    var now: ContinuousClock.Instant {
        // Ask the clock.
        clock.now
    }

    /// Whether any of the three is running, paused or ringing.
    var isAnythingActive: Bool {
        // Any of them active.
        countdown.isActive || stopwatch.isActive || pomodoro.isActive
    }

    // MARK: Timer

    /// Sets the countdown's length while it's idle.
    /// - Parameter length: The new length.
    func setLength(_ length: Duration) {
        // Only an idle countdown takes a new length.
        countdown.setLength(length)
        // Tell the island.
        changed()
    }

    /// Starts the countdown, optionally with a new length.
    /// - Parameter length: A length to set first, or nil to keep the current one.
    func startTimer(length: Duration? = nil) {
        // A new length resets the countdown first.
        if let length {
            // Back to idle.
            countdown.reset()
            // Take the length.
            countdown.setLength(length)
        }
        // Start, or resume when paused.
        if countdown.isPaused {
            // Continue.
            countdown.resume(at: now)
        } else if !countdown.isRunning {
            // From idle or after ringing: start over.
            countdown.reset()
            // Begin.
            countdown.start(at: now)
        }
        // Wake at the new deadline.
        armCountdown()
        // Tell the island.
        changed()
    }

    /// Pauses or resumes the countdown, or starts it when idle.
    func toggleTimer() {
        // Running pauses; anything else starts or resumes.
        if countdown.isRunning {
            // Pause.
            pauseTimer()
        } else {
            // Start or resume.
            startTimer()
        }
    }

    /// Pauses the countdown.
    func pauseTimer() {
        // Freeze it.
        countdown.pause(at: now)
        // No wake-up while paused.
        countdownAlarm.cancel()
        // Tell the island.
        changed()
    }

    /// Adds a minute (also snoozes a ringing timer).
    func addMinute() {
        // One more minute.
        countdown.add(.minutes(1), at: now)
        // The deadline moved.
        armCountdown()
        // Tell the island.
        changed()
    }

    /// Stops the countdown and silences it.
    func stopTimer() {
        // Back to idle.
        countdown.reset()
        // No wake-up.
        countdownAlarm.cancel()
        // Tell the island.
        changed()
    }

    /// Schedules the countdown's wake-up, or cancels it when it isn't running.
    private func armCountdown() {
        // Only a running countdown wakes.
        guard let deadline = countdown.deadline else {
            // Nothing to wait for.
            countdownAlarm.cancel()
            // Done.
            return
        }
        // Wake at the deadline and check.
        countdownAlarm.arm(at: deadline) { [weak self] in
            // Re-check every deadline.
            self?.checkDeadlines()
        }
    }

    // MARK: Stopwatch

    /// Starts or pauses the stopwatch.
    func toggleStopwatch() {
        // Pause when running, start otherwise.
        if stopwatch.isRunning {
            // Pause.
            stopwatch.pause(at: now)
        } else {
            // Start.
            stopwatch.start(at: now)
        }
        // Tell the island.
        changed()
    }

    /// Records a lap.
    func lap() {
        // At the current total.
        stopwatch.lap(at: now)
        // Tell the island.
        changed()
    }

    /// Resets the stopwatch to zero.
    func resetStopwatch() {
        // Back to zero.
        stopwatch.reset()
        // Tell the island.
        changed()
    }

    // MARK: Pomodoro

    /// Applies a new plan (lengths, auto-continue).
    /// - Parameter plan: The plan.
    func setPlan(_ plan: PomodoroPlan) {
        // Unchanged: nothing to do.
        guard plan != pomodoro.plan else { return }
        // Apply; an idle phase takes the new length, a running one keeps its deadline.
        pomodoro.plan = plan
        // Tell the island.
        changed()
    }

    /// Starts or pauses the Pomodoro phase.
    func togglePomodoro() {
        // Pause when running, start or resume otherwise.
        if pomodoro.isRunning {
            // Freeze.
            pomodoro.pause(at: now)
        } else {
            // Start or resume.
            pomodoro.start(at: now)
            // The user answered the waiting phase.
            pomodoroAwaitingStart = false
        }
        // Wake at the new deadline, or not at all.
        armPomodoro()
        // Tell the island.
        changed()
    }

    /// Skips to the next phase without counting the current one.
    func skipPomodoro() {
        // Move on.
        pomodoro.skip()
        // Nothing waits for the user now.
        pomodoroAwaitingStart = false
        // The new phase is idle.
        armPomodoro()
        // Tell the island.
        changed()
    }

    /// Resets the cycle to an idle first focus session.
    func resetPomodoro() {
        // Back to the start.
        pomodoro.reset()
        // Nothing waits.
        pomodoroAwaitingStart = false
        // No wake-up.
        pomodoroAlarm.cancel()
        // Tell the island.
        changed()
    }

    /// Dismisses a finished phase that waits for the user, leaving the next one idle.
    func dismissPomodoroAlarm() {
        // Nothing waits now.
        pomodoroAwaitingStart = false
        // Tell the island.
        changed()
    }

    /// Clears the Pomodoro stats.
    func resetStats() {
        // Empty totals.
        stats.reset()
        // Tell the island and the store.
        changed()
    }

    /// Schedules the Pomodoro's wake-up, or cancels it when nothing runs.
    private func armPomodoro() {
        // Only a running phase wakes.
        guard let deadline = pomodoro.countdown.deadline else {
            // Nothing to wait for.
            pomodoroAlarm.cancel()
            // Done.
            return
        }
        // Wake at the deadline and check.
        pomodoroAlarm.arm(at: deadline) { [weak self] in
            // Re-check every deadline.
            self?.checkDeadlines()
        }
    }

    // MARK: Deadlines

    /// Handles every deadline that has passed. Called by the alarms, and after the Mac wakes.
    func checkDeadlines() {
        // The moment to judge by.
        let now = self.now
        // The countdown.
        if countdown.finishIfDue(at: now) {
            // Repeat when asked and someone's there, else ring.
            if repeats
                && TimerRepeatRule.shouldRepeat(length: countdown.length, idleSeconds: idle.secondsSinceLastInput)
            {
                // Start over from the old deadline, so repeats don't drift either.
                countdown.restartFromEnd(at: now)
                // Report it.
                onEvent?(.timerRepeated)
            } else {
                // Report the alarm.
                onEvent?(.timerEnded)
            }
        }
        // The Pomodoro phase.
        if let transition = pomodoro.completeIfDue(at: now) {
            // Count finished focus sessions.
            if transition.focusedTime > .zero {
                // Record it on today's date.
                stats.record(minutes: Int(transition.focusedTime.timeInterval / 60), on: Date())
            }
            // A phase that didn't start by itself waits for the user.
            pomodoroAwaitingStart = !transition.autoStarted
            // Report it.
            onEvent?(.pomodoroPhaseEnded(transition))
        }
        // Re-arm whatever runs now.
        armCountdown()
        // And the Pomodoro.
        armPomodoro()
        // Tell the island.
        changed()
    }

    /// Cancels both wake-ups (when the feature stops).
    func cancelAlarms() {
        // The countdown's.
        countdownAlarm.cancel()
        // The Pomodoro's.
        pomodoroAlarm.cancel()
    }

    /// Whether either wake-up is scheduled (for tests).
    var hasArmedAlarms: Bool {
        // Either one.
        countdownAlarm.isArmed || pomodoroAlarm.isArmed
    }

    /// Tells the feature something changed.
    private func changed() {
        // Forward.
        onChange?()
    }
}
