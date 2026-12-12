// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Timers page in Settings.
extension TimerFeature {
    /// The page: the alarm, the Pomodoro plan and shortcut, and distraction blocking.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let alarm = String(localized: "Alarm", bundle: .module)
        // Pomodoro.
        let pomodoro = String(localized: "Pomodoro", bundle: .module)
        // Blocking.
        let blocking = String(localized: "Distraction blocking", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "timer",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The sound.
                SettingsRow(
                    id: "alarmSound", title: String(localized: "Sound", bundle: .module), section: alarm,
                    keywords: ["alarm", "sound", "chime", "bell"]
                ) {
                    // A menu of sounds.
                    ChoicePickerRow(
                        settings: settings, key: TimerSettings.alarmSound,
                        title: String(localized: "Sound", bundle: .module),
                        choices: AlarmSound.allCases.map { SettingChoice($0, TimerSettingsNames.sound($0)) })
                },
                // How often it rings.
                SettingsRow(
                    id: "alarmRepeat", title: String(localized: "Ring", bundle: .module), section: alarm,
                    keywords: ["alarm", "repeat", "ring"]
                ) {
                    // Once, three times or until stopped.
                    ChoicePickerRow(
                        settings: settings, key: TimerSettings.alarmRepeat,
                        title: String(localized: "Ring", bundle: .module),
                        choices: [
                            // Once.
                            SettingChoice(.once, String(localized: "Once", bundle: .module)),
                            // Three times.
                            SettingChoice(.threeTimes, String(localized: "Three times", bundle: .module)),
                            // Until stopped (at most a minute).
                            SettingChoice(.untilDismissed, String(localized: "Until stopped", bundle: .module)),
                        ])
                },
                // The volume.
                SettingsRow(
                    id: "alarmVolume", title: String(localized: "Volume", bundle: .module), section: alarm,
                    keywords: ["alarm", "volume", "loud"]
                ) {
                    // A slider in percent.
                    NumberSliderRow(
                        settings: settings, key: TimerSettings.alarmVolume,
                        title: String(localized: "Volume", bundle: .module),
                        range: 0...1, step: 0.05, format: { "\(Int(($0 * 100).rounded())) %" })
                },
                // Focus length.
                minutesRow(
                    settings, TimerSettings.focusMinutes, "focusMinutes", String(localized: "Focus", bundle: .module),
                    [15, 20, 25, 30, 45, 50, 60, 90], pomodoro),
                // Short break.
                minutesRow(
                    settings, TimerSettings.shortBreakMinutes, "shortBreakMinutes",
                    String(localized: "Short break", bundle: .module), [3, 5, 10, 15], pomodoro),
                // Long break.
                minutesRow(
                    settings, TimerSettings.longBreakMinutes, "longBreakMinutes",
                    String(localized: "Long break", bundle: .module), [10, 15, 20, 30], pomodoro),
                // Sessions before a long break.
                SettingsRow(
                    id: "sessions", title: String(localized: "Sessions before a long break", bundle: .module),
                    section: pomodoro, keywords: ["pomodoro", "sessions", "long break"]
                ) {
                    // 2 to 6.
                    ChoicePickerRow(
                        settings: settings, key: TimerSettings.sessionsBeforeLongBreak,
                        title: String(localized: "Sessions before a long break", bundle: .module),
                        choices: [2, 3, 4, 5, 6].map { SettingChoice($0, $0.formatted()) })
                },
                // Toggles.
                toggleRow(
                    settings, TimerSettings.autoStartBreaks, "autoStartBreaks",
                    String(localized: "Start breaks by themselves", bundle: .module), pomodoro),
                // Focus auto-start.
                toggleRow(
                    settings, TimerSettings.autoStartFocus, "autoStartFocus",
                    String(localized: "Start focus by itself after a break", bundle: .module), pomodoro),
                // Pomodoro only.
                toggleRow(
                    settings, TimerSettings.pomodoroOnly, "pomodoroOnly",
                    String(localized: "Show only Pomodoro in the tab", bundle: .module), pomodoro),
                // The mascot.
                toggleRow(
                    settings, TimerSettings.showMascot, "mascot", String(localized: "Show the sprout", bundle: .module),
                    pomodoro),
                // The shortcut.
                SettingsRow(
                    id: "pomodoroShortcut", title: String(localized: "Start or pause Pomodoro", bundle: .module),
                    section: pomodoro, keywords: ["shortcut", "hotkey", "keyboard", "pomodoro"]
                ) {
                    // Record keys.
                    FeatureShortcutRow(
                        pomodoroShortcut, title: String(localized: "Start or pause Pomodoro", bundle: .module))
                },
                // Blocking on or off.
                SettingsRow(
                    id: "blocking", title: String(localized: "Hide distracting apps during focus", bundle: .module),
                    section: blocking, keywords: ["block", "distraction", "hide", "focus"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: TimerSettings.blockingEnabled,
                        title: String(localized: "Hide distracting apps during focus", bundle: .module),
                        detail: String(
                            localized:
                                "Apps on the list are hidden when they come forward during a focus session. They are never quit.",
                            bundle: .module))
                },
                // The list.
                SettingsRow(
                    id: "blockedApps", title: String(localized: "Apps to hide", bundle: .module), section: blocking,
                    keywords: ["block", "apps", "list"]
                ) {
                    // Add and remove apps.
                    AppListRow(
                        settings: settings, key: TimerSettings.blockedApps,
                        title: String(localized: "Apps to hide", bundle: .module))
                },
            ])
    }

    /// A menu of minute lengths.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The setting.
    ///   - id: The row's ID.
    ///   - title: The label.
    ///   - minutes: The choices.
    ///   - section: The heading.
    private static func minutesRow(
        _ settings: SettingsStore, _ key: SettingKey<Int>, _ id: String, _ title: String, _ minutes: [Int],
        _ section: String
    ) -> SettingsRow {
        // The row.
        SettingsRow(id: id, title: title, section: section, keywords: ["pomodoro", "minutes", "length"]) {
            // The menu.
            ChoicePickerRow(
                settings: settings, key: key, title: title,
                choices: minutes.map { SettingChoice($0, String(localized: "\($0) min", bundle: .module)) })
        }
    }

    /// A toggle row.
    /// - Parameters:
    ///   - settings: The settings store.
    ///   - key: The setting.
    ///   - id: The row's ID.
    ///   - title: The label.
    ///   - section: The heading.
    private static func toggleRow(
        _ settings: SettingsStore, _ key: SettingKey<Bool>, _ id: String, _ title: String, _ section: String
    ) -> SettingsRow {
        // The row.
        SettingsRow(id: id, title: title, section: section, keywords: ["pomodoro"]) {
            // The toggle.
            SettingToggleRow(settings: settings, key: key, title: title)
        }
    }
}

/// Display names for the alarm sounds.
enum TimerSettingsNames {
    /// A sound's name.
    /// - Parameter sound: The sound.
    static func sound(_ sound: AlarmSound) -> String {
        // One each.
        switch sound {
        case .chime:
            // Chime.
            return String(localized: "Chime", bundle: .module)
        case .bell:
            // Bell.
            return String(localized: "Bell", bundle: .module)
        case .digital:
            // Digital.
            return String(localized: "Digital", bundle: .module)
        case .marimba:
            // Marimba.
            return String(localized: "Marimba", bundle: .module)
        case .soft:
            // Soft.
            return String(localized: "Soft", bundle: .module)
        case .silent:
            // Silent.
            return String(localized: "Silent", bundle: .module)
        }
    }
}
