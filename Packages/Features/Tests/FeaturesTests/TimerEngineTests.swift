// Foundation provides Date, Calendar and ProcessInfo.
import Foundation
// NotchKit provides the deadline alarm.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Timers

/// Tests for the drift-free countdown, stopwatch and Pomodoro values (TIME-01, TIME-02, TIME-03).
@Suite("Timer engine")
struct TimerEngineTests {
    /// An arbitrary origin on the continuous clock; tests move forward from it.
    let origin = ContinuousClock.now

    /// The instant some seconds after the origin.
    /// - Parameter seconds: Seconds after the origin.
    func at(_ seconds: Double) -> ContinuousClock.Instant {
        // Offset from the origin.
        origin + .milliseconds(Int64((seconds * 1000).rounded()))
    }

    /// A one-hour countdown read by an uneven, late, jittery ticker ends exactly at its deadline:
    /// ticks never add up, so there's no drift at all.
    @Test func countdownDoesNotDriftWithLateTicks() {
        // An hour long.
        var countdown = Countdown(length: .seconds(3600))
        // Started at the origin.
        countdown.start(at: at(0))
        // A deterministic jitter: ticks land 0 to 400 ms late, a second or so apart.
        var generator = SplitMix(seed: 7)
        // The ticker's clock.
        var tick = 0.0
        // Tick through the hour.
        while tick < 3599 {
            // The next tick, late by a random amount.
            tick += 1 + Double(generator.next() % 400) / 1000
            // What a view would show then is exactly deadline minus now.
            let expected = max(0, 3600 - tick)
            // Compare with what the countdown says, to the millisecond.
            #expect(abs(countdown.remaining(at: at(tick)).timeInterval - expected) < 0.001)
        }
        // Not finished a millisecond early.
        let early = countdown.finishIfDue(at: at(3599.999))
        // Nothing yet.
        #expect(!early)
        // Finished at the deadline.
        let due = countdown.finishIfDue(at: at(3600.25))
        // Now it is.
        #expect(due)
        // It records the deadline as the end, not the moment it was noticed.
        #expect(countdown.phase == .finished(at: at(3600)))
    }

    /// Pausing and resuming many times loses no time.
    @Test func countdownPausesWithoutLosingTime() {
        // Ten minutes.
        var countdown = Countdown(length: .seconds(600))
        // Start at zero.
        countdown.start(at: at(0))
        // Pause at 100 s.
        countdown.pause(at: at(100))
        // Frozen while paused.
        #expect(countdown.remaining(at: at(5000)) == .seconds(500))
        // Resume much later.
        countdown.resume(at: at(1000))
        // 500 s left from the resume.
        #expect(countdown.remaining(at: at(1200)) == .seconds(300))
        // The deadline is resume plus what was left.
        #expect(countdown.deadline == at(1500))
    }

    /// "+1 min" works while running, paused and after the alarm (snooze).
    @Test func countdownAddsTime() {
        // One minute.
        var countdown = Countdown(length: .seconds(60))
        // Running.
        countdown.start(at: at(0))
        // Plus a minute while running.
        countdown.add(.seconds(60), at: at(30))
        // Deadline moved by a minute.
        #expect(countdown.deadline == at(120))
        // Let it finish.
        countdown.finishIfDue(at: at(121))
        // Snooze adds a minute from now.
        countdown.add(.seconds(60), at: at(130))
        // Running again until 190 s.
        #expect(countdown.deadline == at(190))
        // Resetting goes back to the set length.
        countdown.reset()
        // The full original length.
        #expect(countdown.remaining(at: at(500)) == .seconds(60))
    }

    /// A zero-length countdown doesn't start.
    @Test func zeroCountdownStaysIdle() {
        // Zero length.
        var countdown = Countdown(length: .zero)
        // Try to start it.
        countdown.start(at: at(0))
        // Still idle.
        #expect(countdown.phase == .idle)
    }

    /// A repeating timer stops repeating once the user has been away for a round or 5 minutes.
    @Test func repeatStopsWhenAway() {
        // A 2-minute timer and someone active a moment ago: repeat.
        #expect(TimerRepeatRule.shouldRepeat(length: .seconds(120), idleSeconds: 10))
        // Away for the whole 2-minute round: stop.
        #expect(!TimerRepeatRule.shouldRepeat(length: .seconds(120), idleSeconds: 121))
        // A 30-minute timer stops after 5 minutes away, not 30.
        #expect(!TimerRepeatRule.shouldRepeat(length: .seconds(1800), idleSeconds: 301))
        // But 4 minutes away still repeats.
        #expect(TimerRepeatRule.shouldRepeat(length: .seconds(1800), idleSeconds: 240))
    }

    /// The stopwatch banks time across pauses and splits laps.
    @Test func stopwatchBanksAndLaps() {
        // A fresh stopwatch.
        var stopwatch = Stopwatch()
        // Start.
        stopwatch.start(at: at(0))
        // Lap at 10 s.
        stopwatch.lap(at: at(10))
        // Pause at 25 s.
        stopwatch.pause(at: at(25))
        // Frozen.
        #expect(stopwatch.elapsed(at: at(100)) == .seconds(25))
        // Resume at 100 s.
        stopwatch.start(at: at(100))
        // Lap at 105 s: total 30 s.
        stopwatch.lap(at: at(105))
        // Totals of 10 and 30 seconds.
        #expect(stopwatch.laps == [.seconds(10), .seconds(30)])
        // Splits newest first: 20 then 10.
        #expect(stopwatch.lapSplits == [.seconds(20), .seconds(10)])
        // Reset clears it.
        stopwatch.reset()
        // Nothing left.
        #expect(!stopwatch.isActive)
    }

    /// Focus, short break, focus… and a long break every fourth session; breaks start by
    /// themselves at the old deadline, focus waits for the user.
    @Test func pomodoroCycles() {
        // Default plan: 25/5/15, long break after 4, breaks auto-start, focus doesn't.
        var pomodoro = Pomodoro()
        // The phases seen.
        var phases: [PomodoroPhase] = []
        // The clock.
        var now = 0.0
        // Run eight transitions.
        for _ in 0..<8 {
            // Start the phase (a no-op when it already auto-started).
            pomodoro.start(at: at(now))
            // Its deadline.
            guard let deadline = pomodoro.countdown.deadline else {
                // Should never happen.
                Issue.record("no deadline")
                // Nothing more to check.
                return
            }
            // Notice the end 300 ms late.
            now = (deadline - origin).timeInterval + 0.3
            // End the phase.
            let transition = pomodoro.completeIfDue(at: at(now))
            // Record the next phase.
            phases.append(transition?.next ?? .focus)
            // A break chained to the deadline: no drift from the late notice.
            if transition?.next.isBreak == true {
                // Starts exactly at the old deadline.
                #expect(pomodoro.countdown.deadline == deadline + pomodoro.plan.length(of: pomodoro.phase))
            } else {
                // Focus waits for the user.
                #expect(!pomodoro.isRunning)
            }
        }
        // Short, focus, short, focus, short, focus, long, focus.
        #expect(
            phases == [.shortBreak, .focus, .shortBreak, .focus, .shortBreak, .focus, .longBreak, .focus])
    }

    /// A phase noticed long after its end (the Mac slept) starts the next one when noticed.
    @Test func pomodoroDoesNotChainAfterSleep() {
        // Default plan.
        var pomodoro = Pomodoro()
        // Start focus.
        pomodoro.start(at: at(0))
        // Noticed an hour after the 25-minute deadline.
        _ = pomodoro.completeIfDue(at: at(1500 + 3600))
        // The break runs from when it was noticed.
        #expect(pomodoro.countdown.deadline == at(1500 + 3600 + 300))
    }

    /// Skipping moves on without counting focus time, and the long break still comes fourth.
    @Test func pomodoroSkips() {
        // Default plan.
        var pomodoro = Pomodoro()
        // Skip focus.
        pomodoro.skip()
        // Now a short break, idle.
        #expect(pomodoro.phase == .shortBreak && !pomodoro.isRunning)
        // Skip through to the fourth focus session.
        for _ in 0..<6 { pomodoro.skip() }
        // The fourth focus skipped leads to the long break.
        #expect(pomodoro.phase == .longBreak)
        // Skipping the long break starts a new cycle.
        pomodoro.skip()
        // Back to focus with nothing counted.
        #expect(pomodoro.phase == .focus && pomodoro.completedInCycle == 0)
    }

    /// Changing the plan resizes an idle phase but not a running one.
    @Test func pomodoroPlanChanges() {
        // Default plan.
        var pomodoro = Pomodoro()
        // Fifty-minute focus.
        pomodoro.plan.focus = .minutes(50)
        // The idle focus phase follows.
        #expect(pomodoro.countdown.remaining(at: at(0)) == .minutes(50))
        // Start it.
        pomodoro.start(at: at(0))
        // Change again while running.
        pomodoro.plan.focus = .minutes(10)
        // The running phase keeps its deadline.
        #expect(pomodoro.countdown.deadline == at(3000))
    }

    /// Stats count days, all-time totals and the streak, and survive a round trip.
    @Test func pomodoroStats() throws {
        // A fixed calendar so day boundaries don't depend on the test machine.
        var calendar = Calendar(identifier: .gregorian)
        // UTC.
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        // Noon on 10 December 2026, UTC.
        let today = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12)))
        // Each of the three days before today and today.
        var stats = PomodoroStats()
        // Sessions three, two and one day ago.
        for daysAgo in 1...3 {
            // That day at noon.
            let day = try #require(calendar.date(byAdding: .day, value: -daysAgo, to: today))
            // One 25-minute session.
            stats.record(minutes: 25, on: day, calendar: calendar)
        }
        // No session yet today: the streak still counts the last three days.
        #expect(stats.streak(asOf: today, calendar: calendar) == 3)
        // Two sessions today.
        stats.record(minutes: 25, on: today, calendar: calendar)
        // Another.
        stats.record(minutes: 50, on: today, calendar: calendar)
        // Today's totals.
        #expect(stats.day(today, calendar: calendar) == PomodoroStats.Day(sessions: 2, minutes: 75))
        // Four days in a row.
        #expect(stats.streak(asOf: today, calendar: calendar) == 4)
        // All time.
        #expect(stats.totalSessions == 5 && stats.totalMinutes == 150)
        // Round trip through the stored strings.
        #expect(PomodoroStats(encoded: stats.encoded) == stats)
        // Two days later with nothing in between: the streak is broken.
        let later = try #require(calendar.date(byAdding: .day, value: 2, to: today))
        // Zero.
        #expect(stats.streak(asOf: later, calendar: calendar) == 0)
    }

    /// The alarm wakes at its deadline on the real clock, never early.
    @MainActor
    @Test func alarmFiresOnTime() async {
        // An alarm.
        let alarm = DeadlineAlarm()
        // 300 ms from now.
        let deadline = ContinuousClock.now + .milliseconds(300)
        // A plain sleep until then, waiting for the same main actor.
        let plain = Task { @MainActor in
            // Until the deadline.
            try? await Task.sleep(until: deadline, clock: .continuous)
            // How late that was.
            return ContinuousClock.now - deadline
        }
        // Wait for it.
        let lateness = await withCheckedContinuation { continuation in
            // Arm it.
            alarm.arm(at: deadline) {
                // How late it fired.
                continuation.resume(returning: ContinuousClock.now - deadline)
            }
        }
        // How long the main actor kept anyone waiting: hundreds of tests share it.
        let queue = await plain.value
        // Never early, and late only by scheduling; the 100 ms-per-hour drift goal is checked by the
        // long run below, where lateness can't add up.
        #expect(
            lateness >= .zero && lateness < queue + .milliseconds(500), "late by \(lateness), a plain sleep by \(queue)"
        )
    }

    /// A long real-time run: a timer of `BNO_DRIFT_SECONDS` seconds (for example 3600) ends within
    /// 100 ms of its deadline. Off unless the variable is set, since it takes that long.
    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["BNO_DRIFT_SECONDS"] != nil))
    func longRunDrift() async throws {
        // The run length.
        let seconds = try #require(Int(ProcessInfo.processInfo.environment["BNO_DRIFT_SECONDS"] ?? ""))
        // A countdown of that length.
        var countdown = Countdown(length: .seconds(seconds))
        // The wall clock at the start, as an outside reference.
        let wallStart = Date()
        // Start now.
        countdown.start(at: .now)
        // The deadline.
        let deadline = try #require(countdown.deadline)
        // The alarm the feature uses.
        let alarm = DeadlineAlarm()
        // Wait for it.
        let firedAt: ContinuousClock.Instant = await withCheckedContinuation { continuation in
            // Arm it at the countdown's deadline.
            alarm.arm(at: deadline) {
                // Note when it fired.
                continuation.resume(returning: ContinuousClock.now)
            }
        }
        // Mark it finished.
        countdown.finishIfDue(at: firedAt)
        // Lateness on the monotonic clock.
        let lateness = firedAt - deadline
        // And measured against the wall clock.
        let wallError = Date().timeIntervalSince(wallStart) - Double(seconds)
        // Print both for the QA report.
        print("drift run \(seconds) s: late by \(lateness) (wall clock \(wallError) s)")
        // Within budget.
        #expect(countdown.isFinished && lateness < .milliseconds(100) && abs(wallError) < 0.1)
    }
}

/// A tiny seeded random generator, so jitter is the same on every run.
struct SplitMix: RandomNumberGenerator {
    /// The state.
    var state: UInt64

    /// Creates a generator.
    /// - Parameter seed: The seed.
    init(seed: UInt64) {
        // Start from the seed.
        state = seed
    }

    /// The next number (SplitMix64).
    mutating func next() -> UInt64 {
        // Advance by the golden-ratio increment.
        state &+= 0x9E37_79B9_7F4A_7C15
        // Mix.
        var z = state
        // First mix step.
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        // Second mix step.
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        // Final mix.
        return z ^ (z >> 31)
    }
}
