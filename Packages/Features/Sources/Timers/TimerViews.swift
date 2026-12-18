// NotchKit provides Duration.timeInterval.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// Formats durations for the timer views.
enum TimeText {
    /// "m:ss" or "h:mm:ss", rounding up so a countdown shows 0:00 only at its end.
    /// - Parameters:
    ///   - duration: The time to show.
    ///   - roundUp: Round partial seconds up (countdowns) instead of down (stopwatches).
    static func clock(_ duration: Duration, roundUp: Bool = true) -> String {
        // Whole seconds, rounded the requested way.
        let total = max(0, Int(roundUp ? duration.timeInterval.rounded(.up) : duration.timeInterval.rounded(.down)))
        // Hours, minutes and seconds.
        let (hours, minutes, seconds) = (total / 3600, total / 60 % 60, total % 60)
        // Hours only when needed.
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds) : String(format: "%d:%02d", minutes, seconds)
    }

    /// A stopwatch reading with tenths: "m:ss.t" or "h:mm:ss.t".
    /// - Parameter duration: The elapsed time.
    static func tenths(_ duration: Duration) -> String {
        // Tenths of a second, rounded down.
        let tenths = max(0, Int((duration.timeInterval * 10).rounded(.down)))
        // The whole seconds part.
        let whole = clock(.seconds(tenths / 10), roundUp: false)
        // Append the tenth.
        return "\(whole).\(tenths % 10)"
    }

    /// The wall-clock date when a countdown's shown second next changes, for timeline schedules:
    /// the moments `deadline - n` seconds, aligned to the deadline.
    /// - Parameters:
    ///   - deadline: The countdown's deadline.
    ///   - now: The continuous clock's now.
    static func alignedStart(deadline: ContinuousClock.Instant, now: ContinuousClock.Instant) -> Date {
        // Whole seconds left, plus one so the start is safely in the past.
        let back = (deadline - now).timeInterval.rounded(.up) + 1
        // That far before the deadline, as a date.
        return ClockBridge.date(of: deadline, now: now).addingTimeInterval(-back)
    }
}

/// A countdown's remaining time that redraws once a second, only while on screen, exactly when
/// the shown second changes. Paused and idle countdowns don't redraw at all.
struct CountdownText: View {
    /// The countdown.
    let countdown: Countdown
    /// The clock to read.
    let clock: any TimeSource

    /// The time, live while running.
    var body: some View {
        // Only a running countdown changes by itself.
        if let deadline = countdown.deadline {
            // The clock's now, read once to align the schedule.
            let now = clock.now
            // Ticks at each change of the shown second.
            TimelineView(.periodic(from: TimeText.alignedStart(deadline: deadline, now: now), by: 1)) { _ in
                // Read the clock afresh at each tick.
                Text(TimeText.clock(countdown.remaining(at: clock.now)))
            }
        } else {
            // A fixed reading.
            Text(TimeText.clock(countdown.remaining(at: clock.now)))
        }
    }
}

/// A stopwatch reading that redraws only while running and on screen.
struct StopwatchText: View {
    /// The stopwatch.
    let stopwatch: Stopwatch
    /// The clock to read.
    let clock: any TimeSource
    /// Show tenths (the open tab) or whole seconds (the closed island).
    let showsTenths: Bool

    /// The time, live while running.
    var body: some View {
        // Only a running stopwatch changes by itself.
        if stopwatch.isRunning {
            // Ten times a second with tenths, once a second without.
            TimelineView(.periodic(from: .now, by: showsTenths ? 0.1 : 1)) { _ in
                // Read the clock afresh at each tick.
                Text(text)
            }
        } else {
            // A fixed reading.
            Text(text)
        }
    }

    /// The formatted elapsed time.
    private var text: String {
        // The elapsed time now.
        let elapsed = stopwatch.elapsed(at: clock.now)
        // With or without tenths.
        return showsTenths ? TimeText.tenths(elapsed) : TimeText.clock(elapsed, roundUp: false)
    }
}

/// The Timer tab: a countdown, a stopwatch and Pomodoro (TIME-01…03).
struct TimerTabView: View {
    /// The shared state.
    let model: TimersModel
    /// Whether only Pomodoro shows.
    let pomodoroOnly: Bool
    /// Whether the mascot shows.
    let showsMascot: Bool
    /// Saves the tool the user picked.
    let onModeChange: @MainActor (TimerMode) -> Void
    /// Saves a new countdown length.
    let onLengthChange: @MainActor (Duration) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Picker and the chosen tool.
    var body: some View {
        // A column filling the tab.
        VStack(spacing: 8) {
            // The picker, unless only Pomodoro shows.
            if !pomodoroOnly {
                // Three segments.
                Picker(selection: Binding(get: { model.mode }, set: { onModeChange($0) })) {
                    // Timer.
                    Text("Timer", bundle: .module).tag(TimerMode.timer)
                    // Stopwatch.
                    Text("Stopwatch", bundle: .module).tag(TimerMode.stopwatch)
                    // Pomodoro.
                    Text("Pomodoro", bundle: .module).tag(TimerMode.pomodoro)
                } label: {
                    // Hidden label for VoiceOver.
                    Text("Tool", bundle: .module)
                }
                // Segmented.
                .pickerStyle(.segmented)
                // No visible label.
                .labelsHidden()
                // Not too wide.
                .frame(maxWidth: 300)
            }
            // The chosen tool.
            Group {
                // One pane per tool.
                switch pomodoroOnly ? .pomodoro : model.mode {
                case .timer:
                    // The countdown.
                    CountdownPane(model: model, onLengthChange: onLengthChange)
                case .stopwatch:
                    // The stopwatch.
                    StopwatchPane(model: model)
                case .pomodoro:
                    // Pomodoro.
                    PomodoroPane(model: model, showsMascot: showsMascot)
                }
            }
            // Fill the rest.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Small padding; the panel already keeps space below.
        .padding(.horizontal, 12)
    }
}

/// A round icon button used by the timer panes.
struct TimerButton: View {
    /// SF Symbol.
    let systemImage: String
    /// VoiceOver and hover label.
    let label: String
    /// Emphasized (the main action).
    var prominent = false
    /// What it does.
    let action: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The button.
    var body: some View {
        // A plain button.
        Button(action: action) {
            // The icon in a circle.
            Image(systemName: systemImage)
                // Medium weight.
                .font(.system(size: prominent ? 15 : 13, weight: .semibold))
                // A fixed square.
                .frame(width: prominent ? 36 : 30, height: prominent ? 36 : 30)
                // A filled circle behind it.
                .background(Circle().fill(prominent ? theme.accent.opacity(0.9) : theme.primary.opacity(0.14)))
                // White on the accent.
                .foregroundStyle(prominent ? Color.white : theme.primary)
                // The whole circle is clickable.
                .contentShape(Circle())
        }
        // No default chrome.
        .buttonStyle(.plain)
        // Hover label.
        .help(label)
        // VoiceOver label.
        .accessibilityLabel(label)
    }
}

/// The countdown pane: the time, presets and controls (TIME-01).
struct CountdownPane: View {
    /// The shared state.
    let model: TimersModel
    /// Saves a new length.
    let onLengthChange: @MainActor (Duration) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Preset lengths in minutes.
    static let presets = [1, 3, 5, 10, 15, 25, 45, 60]

    /// Time, presets or progress, and controls.
    var body: some View {
        // The countdown.
        let countdown = model.countdown
        // Stacked.
        VStack(spacing: 8) {
            // The time between its steppers, so everything fits the default panel height.
            HStack(spacing: 20) {
                // Minutes, until it runs.
                if !countdown.isActive { minutesStepper(countdown) }
                // The time, large.
                CountdownText(countdown: countdown, clock: model.clock)
                    // Big rounded digits.
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    // Digits don't jiggle.
                    .monospacedDigit()
                    // Red while ringing.
                    .foregroundStyle(countdown.isFinished ? Color.red : theme.primary)
                // Seconds, until it runs.
                if !countdown.isActive { secondsStepper(countdown) }
            }
            // Presets while idle.
            if !countdown.isActive {
                // Preset chips.
                HStack(spacing: 4) {
                    // One per preset.
                    ForEach(Self.presets, id: \.self) { minutes in
                        // Starts the countdown at that length.
                        Button {
                            // Remember the length.
                            onLengthChange(.minutes(minutes))
                            // Start.
                            model.startTimer(length: .minutes(minutes))
                        } label: {
                            // "5m".
                            Text("\(minutes)m", bundle: .module)
                                // Caption size.
                                .font(theme.font(.caption).weight(.medium))
                                // Chip padding.
                                .padding(.horizontal, 6)
                                // Vertical padding.
                                .padding(.vertical, 3)
                                // A light capsule.
                                .background(Capsule().fill(theme.primary.opacity(0.12)))
                        }
                        // No default chrome.
                        .buttonStyle(.plain)
                    }
                }
            }
            // Controls.
            HStack(spacing: 10) {
                // Repeat on or off.
                TimerButton(
                    systemImage: model.repeats ? "repeat.circle.fill" : "repeat",
                    label: String(localized: "Repeat", bundle: .module)
                ) {
                    // Flip it.
                    model.repeats.toggle()
                }
                // Start, pause or resume.
                TimerButton(
                    systemImage: countdown.isRunning ? "pause.fill" : "play.fill",
                    label: countdown.isRunning
                        ? String(localized: "Pause", bundle: .module) : String(localized: "Start", bundle: .module),
                    prominent: true
                ) {
                    // Toggle.
                    model.toggleTimer()
                }
                // Plus one minute.
                TimerButton(systemImage: "goforward.plus", label: String(localized: "Add 1 Minute", bundle: .module)) {
                    // Add it.
                    model.addMinute()
                }
                // Stop.
                TimerButton(systemImage: "stop.fill", label: String(localized: "Stop", bundle: .module)) {
                    // Reset.
                    model.stopTimer()
                }
                // Disabled until started.
                .disabled(!countdown.isActive)
            }
        }
    }

    /// Sets the minutes of a custom length.
    /// - Parameter countdown: The countdown being set.
    private func minutesStepper(_ countdown: Countdown) -> some View {
        // One minute at a time; the seconds stay.
        Stepper(
            value: Binding(
                get: { Int(countdown.length.timeInterval) / 60 },
                set: { onLengthChange(.seconds($0 * 60 + Int(countdown.length.timeInterval) % 60)) }),
            in: 0...600
        ) {
            // The label.
            Text("Minutes", bundle: .module).font(theme.font(.caption))
        }
        // No wider than it needs.
        .fixedSize()
    }

    /// Sets the seconds of a custom length.
    /// - Parameter countdown: The countdown being set.
    private func secondsStepper(_ countdown: Countdown) -> some View {
        // Five seconds at a time; the minutes stay.
        Stepper(
            value: Binding(
                get: { Int(countdown.length.timeInterval) % 60 },
                set: {
                    onLengthChange(
                        .seconds(Int(countdown.length.timeInterval) / 60 * 60 + max(0, min(59, $0))))
                }),
            in: 0...55, step: 5
        ) {
            // The label.
            Text("Seconds", bundle: .module).font(theme.font(.caption))
        }
        // No wider than it needs.
        .fixedSize()
    }
}

/// The stopwatch pane: the time with tenths, laps and controls (TIME-02).
struct StopwatchPane: View {
    /// The shared state.
    let model: TimersModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Time, controls and laps.
    var body: some View {
        // The stopwatch.
        let stopwatch = model.stopwatch
        // Stacked.
        VStack(spacing: 8) {
            // The time, large, with tenths.
            StopwatchText(stopwatch: stopwatch, clock: model.clock, showsTenths: true)
                // Big rounded digits.
                .font(.system(size: 34, weight: .semibold, design: .rounded))
                // Digits don't jiggle.
                .monospacedDigit()
            // Controls.
            HStack(spacing: 10) {
                // Reset.
                TimerButton(systemImage: "arrow.counterclockwise", label: String(localized: "Reset", bundle: .module)) {
                    // Back to zero.
                    model.resetStopwatch()
                }
                // Only when there's something to reset.
                .disabled(!stopwatch.isActive)
                // Start or pause.
                TimerButton(
                    systemImage: stopwatch.isRunning ? "pause.fill" : "play.fill",
                    label: stopwatch.isRunning
                        ? String(localized: "Pause", bundle: .module) : String(localized: "Start", bundle: .module),
                    prominent: true
                ) {
                    // Toggle.
                    model.toggleStopwatch()
                }
                // Lap.
                TimerButton(systemImage: "flag", label: String(localized: "Lap", bundle: .module)) {
                    // Record it.
                    model.lap()
                }
                // Only while running.
                .disabled(!stopwatch.isRunning)
            }
            // Laps, newest first.
            if !stopwatch.laps.isEmpty {
                // Scrolls when long.
                ScrollView {
                    // One row per lap.
                    VStack(spacing: 2) {
                        // Number each lap from the oldest.
                        ForEach(Array(stopwatch.lapSplits.enumerated()), id: \.offset) { index, split in
                            // Lap number and its length.
                            HStack {
                                // "Lap 3".
                                Text("Lap \(stopwatch.laps.count - index)", bundle: .module)
                                // Push apart.
                                Spacer()
                                // Its length.
                                Text(TimeText.tenths(split)).monospacedDigit()
                            }
                            // Caption size.
                            .font(theme.font(.caption))
                            // Dimmed.
                            .foregroundStyle(theme.secondary)
                        }
                    }
                }
                // Keep it short.
                .frame(maxWidth: 240, maxHeight: 60)
            }
        }
    }
}

/// The Pomodoro pane: mascot, phase, time, progress through the cycle, controls and stats (TIME-03).
struct PomodoroPane: View {
    /// The shared state.
    let model: TimersModel
    /// Whether the mascot shows.
    let showsMascot: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Everything stacked.
    var body: some View {
        // The cycle.
        let pomodoro = model.pomodoro
        // Side by side: mascot and the rest.
        HStack(spacing: 14) {
            // The mascot, growing through the session.
            if showsMascot {
                // Redraws only while focusing and on screen.
                PomodoroMascotView(model: model)
            }
            // Phase, time and controls.
            VStack(spacing: 6) {
                // The phase's name.
                Text(PomodoroText.phaseName(pomodoro.phase))
                    // Caption, uppercase-ish weight.
                    .font(theme.font(.caption).weight(.semibold))
                    // The phase's color.
                    .foregroundStyle(PomodoroText.color(pomodoro.phase))
                // The time.
                CountdownText(countdown: pomodoro.countdown, clock: model.clock)
                    // Big rounded digits.
                    .font(.system(size: 30, weight: .semibold, design: .rounded))
                    // Digits don't jiggle.
                    .monospacedDigit()
                // One dot per focus session in the cycle; filled when done.
                HStack(spacing: 4) {
                    // One dot each.
                    ForEach(0..<max(1, pomodoro.plan.sessionsBeforeLongBreak), id: \.self) { index in
                        // Filled when that session is done.
                        Circle()
                            // Done or not.
                            .fill(
                                index < pomodoro.completedInCycle
                                    ? PomodoroText.color(.focus) : theme.primary.opacity(0.2)
                            )
                            // Small.
                            .frame(width: 6, height: 6)
                    }
                }
                // Hidden from VoiceOver; the label below says it.
                .accessibilityHidden(true)
                // Controls.
                HStack(spacing: 10) {
                    // Reset the cycle.
                    TimerButton(
                        systemImage: "arrow.counterclockwise", label: String(localized: "Reset", bundle: .module)
                    ) {
                        // Back to the start.
                        model.resetPomodoro()
                    }
                    // Start or pause.
                    TimerButton(
                        systemImage: pomodoro.isRunning ? "pause.fill" : "play.fill",
                        label: pomodoro.isRunning
                            ? String(localized: "Pause", bundle: .module) : String(localized: "Start", bundle: .module),
                        prominent: true
                    ) {
                        // Toggle.
                        model.togglePomodoro()
                    }
                    // Skip to the next phase.
                    TimerButton(systemImage: "forward.end.fill", label: String(localized: "Skip", bundle: .module)) {
                        // Move on.
                        model.skipPomodoro()
                    }
                }
                // Today's count, the streak and the total.
                PomodoroStatsLine(stats: model.stats)
            }
        }
    }
}

/// The mascot fed by the Pomodoro's progress; redraws once a second only while focusing.
struct PomodoroMascotView: View {
    /// The shared state.
    let model: TimersModel

    /// The mascot.
    var body: some View {
        // The cycle.
        let pomodoro = model.pomodoro
        // Growing only matters while focusing.
        if pomodoro.isFocusing {
            // Ten-second steps are plenty for a sprout.
            TimelineView(.periodic(from: .now, by: 10)) { _ in
                // Focusing, grown by progress.
                PomodoroMascot(
                    mood: .focusing, progress: pomodoro.countdown.progress(at: model.clock.now),
                    color: PomodoroText.color(.focus), size: 54)
            }
        } else {
            // A still mascot for every other state.
            PomodoroMascot(
                mood: model.pomodoroAwaitingStart
                    ? .alert : (pomodoro.phase.isBreak && pomodoro.isRunning ? .resting : .ready),
                progress: 0, color: PomodoroText.color(pomodoro.phase), size: 54)
        }
    }
}

/// "Today 3 · Streak 5 days · Total 112".
struct PomodoroStatsLine: View {
    /// The totals.
    let stats: PomodoroStats
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One line of totals.
    var body: some View {
        // Read today once.
        let now = Date()
        // The line.
        Text(
            "Today \(stats.day(now).sessions) · Streak \(stats.streak(asOf: now)) · Total \(stats.totalSessions)",
            bundle: .module
        )
        // Caption size.
        .font(theme.font(.caption))
        // Dimmed.
        .foregroundStyle(theme.secondary)
        // Digits don't jiggle.
        .monospacedDigit()
    }
}

/// Names and colors for Pomodoro phases.
enum PomodoroText {
    /// The phase's name.
    /// - Parameter phase: The phase.
    static func phaseName(_ phase: PomodoroPhase) -> String {
        // One name each.
        switch phase {
        case .focus:
            // Working.
            return String(localized: "Focus", bundle: .module)
        case .shortBreak:
            // Short rest.
            return String(localized: "Short Break", bundle: .module)
        case .longBreak:
            // Long rest.
            return String(localized: "Long Break", bundle: .module)
        }
    }

    /// The phase's color: warm for focus, cool for breaks.
    /// - Parameter phase: The phase.
    static func color(_ phase: PomodoroPhase) -> Color {
        // One color each.
        switch phase {
        case .focus:
            // Warm coral.
            return Color(red: 0.98, green: 0.45, blue: 0.36)
        case .shortBreak:
            // Teal.
            return Color(red: 0.3, green: 0.78, blue: 0.74)
        case .longBreak:
            // Blue.
            return Color(red: 0.4, green: 0.6, blue: 0.98)
        }
    }
}
