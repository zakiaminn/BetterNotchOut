// Foundation provides basic types.
import Foundation
// NotchKit provides SettingKey and SettingValue.
import NotchKit

/// The Timer tab's three tools.
enum TimerMode: String, SettingValue, CaseIterable, Sendable {
    /// A countdown (TIME-01).
    case timer
    /// A stopwatch (TIME-02).
    case stopwatch
    /// A Pomodoro cycle (TIME-03).
    case pomodoro
}

/// The synthesized sounds an alarm can make (all original, made at run time; nothing shipped).
enum AlarmSound: String, SettingValue, CaseIterable, Sendable {
    /// Two falling bell-like notes.
    case chime
    /// One long, rich bell stroke.
    case bell
    /// Four short electronic beeps.
    case digital
    /// A rising three-note wooden arpeggio.
    case marimba
    /// A quiet, slow tone.
    case soft
    /// No sound; the island still shows the alarm.
    case silent
}

/// How many times the alarm sound plays (TIME-01, "repeat policy").
enum AlarmRepeat: String, SettingValue, CaseIterable, Sendable {
    /// Plays once.
    case once
    /// Plays three times.
    case threeTimes
    /// Keeps playing until dismissed, for at most a minute.
    case untilDismissed

    /// How many rounds to play; nil for "until dismissed".
    var rounds: Int? {
        // One count per policy.
        switch self {
        case .once:
            // A single round.
            return 1
        case .threeTimes:
            // Three rounds.
            return 3
        case .untilDismissed:
            // Loops until stopped.
            return nil
        }
    }
}

/// The Timer feature's settings (TIME-01…04). Keys start with `timer.`.
enum TimerSettings {
    /// The tool the tab shows.
    static let mode = SettingKey<TimerMode>("timer.mode", default: .timer)
    /// The countdown's length in seconds (the last one set).
    static let length = SettingKey<Double>("timer.length", default: 300)
    /// Whether the countdown starts over when it ends (until the user is away).
    static let repeats = SettingKey<Bool>("timer.repeats", default: false)
    /// The alarm's sound.
    static let alarmSound = SettingKey<AlarmSound>("timer.alarmSound", default: .chime)
    /// How often the alarm sound plays.
    static let alarmRepeat = SettingKey<AlarmRepeat>("timer.alarmRepeat", default: .threeTimes)
    /// The alarm's volume, 0 to 1.
    static let alarmVolume = SettingKey<Double>("timer.alarmVolume", default: 0.7)

    /// Minutes of focus per Pomodoro.
    static let focusMinutes = SettingKey<Int>("timer.pomodoro.focusMinutes", default: 25)
    /// Minutes of a short break.
    static let shortBreakMinutes = SettingKey<Int>("timer.pomodoro.shortBreakMinutes", default: 5)
    /// Minutes of a long break.
    static let longBreakMinutes = SettingKey<Int>("timer.pomodoro.longBreakMinutes", default: 15)
    /// Focus sessions before a long break.
    static let sessionsBeforeLongBreak = SettingKey<Int>("timer.pomodoro.sessionsBeforeLongBreak", default: 4)
    /// Start breaks by themselves.
    static let autoStartBreaks = SettingKey<Bool>("timer.pomodoro.autoStartBreaks", default: true)
    /// Start focus sessions by themselves after a break.
    static let autoStartFocus = SettingKey<Bool>("timer.pomodoro.autoStartFocus", default: false)
    /// Show only Pomodoro in the Timer tab.
    static let pomodoroOnly = SettingKey<Bool>("timer.pomodoro.only", default: false)
    /// Show the mascot in the Pomodoro view.
    static let showMascot = SettingKey<Bool>("timer.pomodoro.mascot", default: true)
    /// Stored Pomodoro statistics (see `PomodoroStats.encoded`).
    static let stats = SettingKey<[String]>("timer.pomodoro.stats", default: [])

    /// Hide chosen apps when they come forward during a Pomodoro focus session (TIME-04).
    static let blockingEnabled = SettingKey<Bool>("timer.blocking.enabled", default: false)
    /// Bundle IDs of the apps to hide during focus.
    static let blockedApps = SettingKey<[String]>("timer.blocking.apps", default: [])

    /// The Pomodoro plan the settings describe.
    /// - Parameter settings: The settings store.
    @MainActor
    static func plan(from settings: SettingsStore) -> PomodoroPlan {
        // Each length clamped to a sensible range.
        PomodoroPlan(
            focus: .minutes(min(240, max(1, settings[focusMinutes]))),
            shortBreak: .minutes(min(120, max(1, settings[shortBreakMinutes]))),
            longBreak: .minutes(min(240, max(1, settings[longBreakMinutes]))),
            sessionsBeforeLongBreak: min(12, max(1, settings[sessionsBeforeLongBreak])),
            autoStartBreaks: settings[autoStartBreaks],
            autoStartFocus: settings[autoStartFocus])
    }
}
