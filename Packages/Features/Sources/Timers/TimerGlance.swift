// NotchKit provides what widgets can show.
import NotchKit

extension TimersModel {
    /// The timers that run or wait, for the lock screen and the desktop widgets: the countdown first,
    /// then the Pomodoro, then the stopwatch. Nil when there are none.
    func glances() -> [TimerGlance]? {
        // The ones there are.
        var timers: [TimerGlance] = []
        // The countdown.
        if countdown.isActive {
            // Added.
            timers.append(
                glance(
                    countdown, id: "countdown", title: String(localized: "Timer", bundle: .module), shown: .countdown))
        }
        // The Pomodoro.
        if pomodoro.isActive || pomodoroAwaitingStart {
            // Named after its phase.
            timers.append(
                glance(
                    pomodoro.countdown, id: "pomodoro", title: PomodoroText.phaseName(pomodoro.phase),
                    shown: .pomodoro))
        }
        // The stopwatch.
        if stopwatch.isActive {
            // As it is now.
            let stopwatch = stopwatch
            // It counts up.
            timers.append(
                TimerGlance(
                    id: "stopwatch", title: String(localized: "Stopwatch", bundle: .module),
                    systemImage: TimerActivity.symbol(model: self, shown: .stopwatch),
                    isPaused: !stopwatch.isRunning, countsUp: true,
                    seconds: { [clock] _ in stopwatch.elapsed(at: clock.now).timeInterval }))
        }
        // None at all.
        return timers.isEmpty ? nil : timers
    }

    /// One countdown.
    /// - Parameters:
    ///   - countdown: The countdown.
    ///   - id: Which one.
    ///   - title: What it's called.
    ///   - shown: Which symbol it has.
    private func glance(_ countdown: Countdown, id: String, title: String, shown: ShownTimer) -> TimerGlance {
        // The time left comes from the clock that also ends it.
        TimerGlance(
            id: id, title: title, systemImage: TimerActivity.symbol(model: self, shown: shown),
            isPaused: !countdown.isRunning,
            seconds: { [clock] _ in max(countdown.remaining(at: clock.now).timeInterval, 0) },
            progress: { [clock] _ in countdown.progress(at: clock.now) })
    }
}
