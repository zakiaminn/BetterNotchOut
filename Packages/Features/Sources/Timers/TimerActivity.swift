// NotchKit provides LiveActivity and its priorities.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the wings and the hover view.
import SwiftUI

/// Which timer the closed island shows.
enum ShownTimer: Equatable, Sendable {
    /// The countdown (running, paused or ringing).
    case countdown
    /// The Pomodoro cycle.
    case pomodoro
    /// The stopwatch.
    case stopwatch
}

/// What the island's timer activity needs from the timers.
extension TimersModel {
    /// The timer the island shows, most urgent first: the countdown, then Pomodoro, then the stopwatch.
    var shownTimer: ShownTimer? {
        // A countdown that runs, waits or rings.
        if countdown.isActive { return .countdown }
        // A Pomodoro cycle, or a phase waiting to start.
        if pomodoro.isActive || pomodoroAwaitingStart { return .pomodoro }
        // A stopwatch that runs or holds a time.
        if stopwatch.isActive { return .stopwatch }
        // Nothing.
        return nil
    }

    /// The countdown behind the shown timer, if it counts down.
    var shownCountdown: Countdown? {
        // One each.
        switch shownTimer {
        case .countdown:
            // The timer.
            return countdown
        case .pomodoro:
            // The phase.
            return pomodoro.countdown
        case .stopwatch, nil:
            // Counts up, or nothing.
            return nil
        }
    }

    /// Whether the shown timer is ringing or has under a minute left (it then outranks music).
    /// - Parameter now: The current instant.
    func isEnding(at now: ContinuousClock.Instant) -> Bool {
        // A ringing countdown or a Pomodoro phase waiting for the user.
        if (shownTimer == .countdown && countdown.isFinished) || (shownTimer == .pomodoro && pomodoroAwaitingStart) {
            // Ringing.
            return true
        }
        // A running countdown in its last minute.
        guard let shown = shownCountdown, shown.isRunning else { return false }
        // Under a minute.
        return shown.remaining(at: now) <= TimerActivity.endingWindow
    }

    /// When the shown countdown enters its last minute, if that's still ahead.
    /// - Parameter now: The current instant.
    func endingStarts(after now: ContinuousClock.Instant) -> ContinuousClock.Instant? {
        // Only a running countdown.
        guard let deadline = shownCountdown?.deadline else { return nil }
        // A minute before the end.
        let start = deadline - TimerActivity.endingWindow
        // Only if it's still ahead.
        return start > now ? start : nil
    }
}

/// The timer's live activity in the closed island (TIME-01…03).
@MainActor
enum TimerActivity {
    /// The activity's ID.
    static let id = "timer.activity"
    /// Under this much time left, the timer outranks music.
    static let endingWindow: Duration = .seconds(60)
    /// Above music while running, below calls and meetings.
    static let runningPriority = ActivityPriority(rawValue: 350)
    /// The hover view's size.
    static let expandedSize = CGSize(width: 300, height: 62)

    /// Builds the activity for the shown timer.
    /// - Parameters:
    ///   - model: The timers.
    ///   - shown: Which one to show.
    ///   - ending: Whether it's ringing or in its last minute.
    ///   - tabID: The tab a click opens.
    static func make(model: TimersModel, shown: ShownTimer, ending: Bool, tabID: String) -> LiveActivity {
        // The activity.
        LiveActivity(
            id: id, priority: ending ? .timerEnding : runningPriority, tabID: tabID, wingWidth: 64,
            expandedSize: expandedSize,
            leading: { TimerWingIcon(model: model, shown: shown) },
            trailing: { TimerWingTime(model: model, shown: shown) },
            minimal: { TimerWingIcon(model: model, shown: shown) },
            expanded: { AnyView(TimerHoverControls(model: model, shown: shown)) }, showsWhenLocked: true)
    }

    /// The symbol for the shown timer.
    /// - Parameters:
    ///   - model: The timers.
    ///   - shown: Which one.
    static func symbol(model: TimersModel, shown: ShownTimer) -> String {
        // One each.
        switch shown {
        case .countdown:
            // A bell while ringing, a timer otherwise.
            return model.countdown.isFinished ? "bell.fill" : "timer"
        case .pomodoro:
            // A leaf while focusing, a cup on a break.
            return model.pomodoro.phase == .focus ? "leaf.fill" : "cup.and.saucer.fill"
        case .stopwatch:
            // A stopwatch.
            return "stopwatch"
        }
    }
}

/// The leading wing: the timer's symbol in its color.
struct TimerWingIcon: View {
    /// The timers.
    let model: TimersModel
    /// Which one.
    let shown: ShownTimer

    /// The symbol.
    var body: some View {
        // The symbol.
        Image(systemName: TimerActivity.symbol(model: model, shown: shown))
            // Small.
            .font(.system(size: 13, weight: .semibold))
            // Pomodoro phases have their colors; the rest use orange.
            .foregroundStyle(shown == .pomodoro ? PomodoroText.color(model.pomodoro.phase) : Color.orange)
    }
}

/// The trailing wing: time left (or elapsed), redrawn once a second only while shown.
struct TimerWingTime: View {
    /// The timers.
    let model: TimersModel
    /// Which one.
    let shown: ShownTimer

    /// The time.
    var body: some View {
        // Count up or down.
        Group {
            // The stopwatch counts up in whole seconds.
            if shown == .stopwatch {
                // Elapsed.
                StopwatchText(stopwatch: model.stopwatch, clock: model.clock, showsTenths: false)
            } else if let countdown = model.shownCountdown {
                // Remaining.
                CountdownText(countdown: countdown, clock: model.clock)
            }
        }
        // Even digits.
        .monospacedDigit()
        // Small and bold.
        .font(.system(size: 12, weight: .semibold, design: .rounded))
        // White on the island.
        .foregroundStyle(.white)
    }
}

/// The hover view: the time and the controls that fit the shown timer.
struct TimerHoverControls: View {
    /// The timers.
    let model: TimersModel
    /// Which one.
    let shown: ShownTimer

    /// Time on the left, buttons on the right.
    var body: some View {
        // In a row.
        HStack(spacing: 10) {
            // The symbol.
            TimerWingIcon(model: model, shown: shown)
            // The time, bigger.
            TimerWingTime(model: model, shown: shown).font(.system(size: 20, weight: .semibold, design: .rounded))
            // Push the buttons right.
            Spacer(minLength: 8)
            // The buttons.
            buttons
        }
        // Padding.
        .padding(.horizontal, 14)
    }

    /// The controls for the shown timer.
    @ViewBuilder private var buttons: some View {
        // One set each.
        switch shown {
        case .countdown:
            // Ringing: one button to stop it.
            if model.countdown.isFinished {
                // Stop.
                TimerButton(
                    systemImage: "stop.fill", label: String(localized: "Stop", bundle: .module), prominent: true
                ) {
                    // Silence and reset.
                    model.stopTimer()
                }
            } else {
                // Pause or resume.
                TimerButton(
                    systemImage: model.countdown.isRunning ? "pause.fill" : "play.fill",
                    label: model.countdown.isRunning
                        ? String(localized: "Pause", bundle: .module) : String(localized: "Resume", bundle: .module),
                    prominent: true
                ) { model.toggleTimer() }
                // One more minute.
                TimerButton(systemImage: "plus", label: String(localized: "Add a minute", bundle: .module)) {
                    // +1 min.
                    model.addMinute()
                }
                // Stop.
                TimerButton(systemImage: "xmark", label: String(localized: "Stop", bundle: .module)) {
                    // Reset.
                    model.stopTimer()
                }
            }
        case .pomodoro:
            // Start the next phase, or pause and resume.
            TimerButton(
                systemImage: model.pomodoro.isRunning ? "pause.fill" : "play.fill",
                label: model.pomodoro.isRunning
                    ? String(localized: "Pause", bundle: .module) : String(localized: "Start", bundle: .module),
                prominent: true
            ) { model.togglePomodoro() }
            // Skip to the next phase.
            TimerButton(systemImage: "forward.end.fill", label: String(localized: "Skip", bundle: .module)) {
                // Next phase.
                model.skipPomodoro()
            }
            // End the cycle.
            TimerButton(systemImage: "xmark", label: String(localized: "Stop", bundle: .module)) {
                // Reset.
                model.resetPomodoro()
            }
        case .stopwatch:
            // Pause or resume.
            TimerButton(
                systemImage: model.stopwatch.isRunning ? "pause.fill" : "play.fill",
                label: model.stopwatch.isRunning
                    ? String(localized: "Pause", bundle: .module) : String(localized: "Resume", bundle: .module),
                prominent: true
            ) { model.toggleStopwatch() }
            // Reset.
            TimerButton(systemImage: "xmark", label: String(localized: "Reset", bundle: .module)) {
                // Back to zero.
                model.resetStopwatch()
            }
        }
    }
}
