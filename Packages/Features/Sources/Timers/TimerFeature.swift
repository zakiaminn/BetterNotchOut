// AppKit provides NSWorkspace.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// Timer, stopwatch and Pomodoro with distraction blocking (TIME-01…04).
///
/// Costs nothing until something runs: one wake-up per running countdown at its deadline, and
/// views that redraw once a second only while they're on screen.
@MainActor
final class TimerFeature: Feature {
    /// Stable key; also names its settings (`timer.*`) and its tab.
    static let id: FeatureID = "timer"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Timers", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A timer, a stopwatch and Pomodoro, live in the notch.", bundle: .texts)
    }
    /// On for new installs: it costs nothing until a timer runs.
    static var isEnabledByDefault: Bool {
        // On.
        true
    }

    /// The tab's ID, also the "open on current activity" target (CORE-06).
    static let tabID = "timer"
    /// The Pomodoro start/pause shortcut (TIME-03).
    static let pomodoroShortcut = FeatureShortcut(id, "togglePomodoro")

    /// The services the registry gave us.
    let context: FeatureContext
    /// The live state.
    let model: TimersModel
    /// Plays alarms.
    private let alarm = AlarmPlayer()
    /// Hides distracting apps during focus.
    private(set) lazy var blocker = DistractionBlocker(resources: context.resources)
    /// The focus signal other features follow.
    private let focusSession: FocusSession
    /// Wakes when the shown countdown enters its last minute, to raise its rank.
    private let endingAlarm = DeadlineAlarm()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real clock, idle source and shared focus signal.
        self.init(context: context, model: TimersModel(), focusSession: .shared)
    }

    /// Creates the feature with its collaborators (tests pass their own).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - model: The live state.
    ///   - focusSession: The focus signal to report to.
    init(context: FeatureContext, model: TimersModel, focusSession: FocusSession) {
        // Keep the context.
        self.context = context
        // Keep the model.
        self.model = model
        // Keep the signal.
        self.focusSession = focusSession
    }

    /// Adds the tab, header buttons and shortcut, and follows settings.
    func start() async throws {
        // The settings store.
        let settings = context.settings
        // The tool shown last.
        model.mode = settings[TimerSettings.mode]
        // The countdown's length.
        model.setLength(.seconds(max(1, settings[TimerSettings.length])))
        // Whether it repeats.
        model.repeats = settings[TimerSettings.repeats]
        // The Pomodoro plan.
        model.setPlan(TimerSettings.plan(from: settings))
        // Events: alarms, repeats, Pomodoro transitions.
        model.onEvent = { [weak self] event in
            // Handle on the main actor.
            self?.handle(event)
        }
        // Any change updates the island and the focus signal.
        model.onChange = { [weak self] in
            // Re-derive everything that follows the state.
            self?.stateChanged()
        }
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Timer", bundle: .texts), systemImage: "timer",
                preferredHeight: 170
            ) { [model, settings] in
                // The tab reads the shared model and its settings.
                TimerTabRoot(model: model, settings: settings)
            })
        // The header buttons (CORE-08).
        addHeaderButtons()
        // The Pomodoro shortcut.
        context.onShortcut(Self.pomodoroShortcut) { [weak self] in
            // Start or pause Pomodoro.
            self?.model.togglePomodoro()
        }
        // Follow the settings the running state depends on.
        followSettings()
        // After sleep, deadlines that passed are handled at once.
        context.resources.observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) {
            [weak self] in
            // Catch up.
            self?.model.checkDeadlines()
        }
        // Derive the island state once.
        stateChanged()
        // Note the start.
        context.logger.info("timer feature started")
        // The lock screen and the desktop widgets can show the timers.
        context.offerGlance(\.timers, GlanceSource(read: { [model] in model.glances() }))
    }

    /// Releases everything start() acquired.
    func stop() async {
        // No more wake-ups.
        model.cancelAlarms()
        // Silence any alarm.
        alarm.stop()
        // Stop hiding apps.
        blocker.update(active: false, blocked: [])
        // The focus session ends with the feature.
        focusSession.set(false, from: Self.id)
        // No rank change pending.
        endingAlarm.cancel()
        // The tab no longer marks an activity (unless another feature's mark replaced it).
        context.clearActivityTab(Self.tabID)
        // Drop the callbacks.
        model.onEvent = nil
        // And the change callback.
        model.onChange = nil
        // Tab, buttons, observers, newest first.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("timer feature stopped")
    }

    /// Registers the Pomodoro, stopwatch and timer header buttons.
    private func addHeaderButtons() {
        // Pomodoro: start or pause, and show it.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "timer.pomodoro", title: String(localized: "Pomodoro", bundle: .texts),
                systemImage: "leaf", activeSystemImage: "leaf.fill",
                isActive: { [model] _ in model.pomodoro.isRunning },
                action: { [weak self] button in
                    // Show Pomodoro in the tab.
                    self?.show(.pomodoro, in: button)
                    // Start or pause.
                    self?.model.togglePomodoro()
                }))
        // Stopwatch: start or pause, and show it.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "timer.stopwatch", title: String(localized: "Stopwatch", bundle: .texts),
                systemImage: "stopwatch", activeSystemImage: "stopwatch.fill",
                isActive: { [model] _ in model.stopwatch.isRunning },
                action: { [weak self] button in
                    // Show the stopwatch in the tab.
                    self?.show(.stopwatch, in: button)
                    // Start or pause.
                    self?.model.toggleStopwatch()
                }))
        // Timer: show it; pause or resume one that's already set.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "timer.timer", title: String(localized: "Timer", bundle: .texts),
                systemImage: "timer", activeSystemImage: "timer.circle.fill",
                isActive: { [model] _ in model.countdown.isRunning },
                action: { [weak self] button in
                    // Show the countdown in the tab.
                    self?.show(.timer, in: button)
                    // A countdown in progress pauses or resumes; an idle one waits for a length.
                    if self?.model.countdown.isActive == true { self?.model.toggleTimer() }
                }))
    }

    /// Switches the tab to a tool and opens it in the island the button was clicked in.
    /// - Parameters:
    ///   - mode: The tool.
    ///   - button: The clicked button's context.
    private func show(_ mode: TimerMode, in button: IslandButtonContext) {
        // Pick the tool.
        setMode(mode)
        // Open the tab there.
        button.island?.openTab(Self.tabID)
    }

    /// Picks a tool and remembers it.
    /// - Parameter mode: The tool.
    func setMode(_ mode: TimerMode) {
        // Show it.
        model.mode = mode
        // Remember it.
        context.settings[TimerSettings.mode] = mode
    }

    /// Applies settings changes to the running state.
    private func followSettings() {
        // Every key that shapes the Pomodoro plan.
        let planKeys: [SettingKey<Int>] = [
            TimerSettings.focusMinutes, TimerSettings.shortBreakMinutes, TimerSettings.longBreakMinutes,
            TimerSettings.sessionsBeforeLongBreak,
        ]
        // Re-read the plan when any length changes.
        for key in planKeys {
            // Apply the whole plan again.
            context.onSettingChange(key) { [weak self] _ in self?.applyPlan() }
        }
        // And when auto-start changes.
        for key in [TimerSettings.autoStartBreaks, TimerSettings.autoStartFocus] {
            // Apply the whole plan again.
            context.onSettingChange(key) { [weak self] _ in self?.applyPlan() }
        }
        // Repeat follows its switch.
        context.onSettingChange(TimerSettings.repeats) { [weak self] repeats in
            // Copy it to the model.
            self?.model.repeats = repeats
        }
        // Blocking follows its switch and its list.
        context.onSettingChange(TimerSettings.blockingEnabled) { [weak self] _ in self?.updateBlocking() }
        // The list too.
        context.onSettingChange(TimerSettings.blockedApps) { [weak self] _ in self?.updateBlocking() }
        // A cleared stats list in Settings empties the totals.
        context.onSettingChange(TimerSettings.stats) { [weak self] entries in
            // Only an explicit reset (an empty list) clears the model.
            if entries.isEmpty, self?.model.stats.totalSessions ?? 0 > 0 { self?.model.resetStats() }
        }
    }

    /// Re-reads the Pomodoro plan from Settings.
    private func applyPlan() {
        // Hand it to the model.
        model.setPlan(TimerSettings.plan(from: context.settings))
    }

    /// Reacts to the model's events.
    /// - Parameter event: What happened.
    private func handle(_ event: TimerEvent) {
        // The settings store.
        let settings = context.settings
        // One response per event.
        switch event {
        case .timerEnded:
            // Ring with the user's sound and policy.
            alarm.play(
                settings[TimerSettings.alarmSound], repeat: settings[TimerSettings.alarmRepeat],
                volume: settings[TimerSettings.alarmVolume])
            // Say so on the island.
            context.showPopup(
                IslandPopup(
                    systemImage: "bell.fill", title: String(localized: "Time's up", bundle: .texts), duration: 3))
            // Log it (no user data).
            context.logger.info("timer ended")
        case .timerRepeated:
            // One short round as a marker.
            alarm.play(settings[TimerSettings.alarmSound], repeat: .once, volume: settings[TimerSettings.alarmVolume])
        case .pomodoroPhaseEnded(let transition):
            // Save the stats when a focus session counted.
            if transition.focusedTime > .zero { settings[TimerSettings.stats] = model.stats.encoded }
            // One round of the alarm marks every phase change.
            alarm.play(settings[TimerSettings.alarmSound], repeat: .once, volume: settings[TimerSettings.alarmVolume])
            // Say what's next on the island.
            context.showPopup(
                IslandPopup(
                    systemImage: transition.next == .focus ? "leaf.fill" : "cup.and.saucer.fill",
                    title: transition.next == .focus
                        ? String(localized: "Back to focus", bundle: .texts)
                        : String(localized: "Time for a break", bundle: .texts), duration: 3))
            // Log it (no user data).
            context.logger.info("pomodoro \(transition.ended.rawValue, privacy: .public) ended")
        }
    }

    /// Re-derives everything that follows the timers' state.
    private func stateChanged() {
        // Silence the alarm once nothing rings any more.
        if !model.countdown.isFinished && !model.pomodoroAwaitingStart { alarm.stop() }
        // "Open on current activity" jumps to the tab while anything runs (CORE-06).
        if model.isAnythingActive { context.setActivityTab(Self.tabID) } else { context.clearActivityTab(Self.tabID) }
        // The closed island's activity.
        updateActivity()
        // Report focus sessions to the features that follow them.
        focusSession.set(model.pomodoro.isFocusing, from: Self.id)
        // Block or unblock apps.
        updateBlocking()
    }

    /// Shows, updates or removes the timer's live activity, ranked higher in its last minute.
    func updateActivity() {
        // Nothing active: take it down.
        guard let shown = model.shownTimer else {
            // Remove it.
            context.hideActivity(id: TimerActivity.id)
            // No rank change pending.
            endingAlarm.cancel()
            // Done.
            return
        }
        // Now.
        let now = model.now
        // Ringing or in its last minute.
        let ending = model.isEnding(at: now)
        // Post or update it.
        context.showActivity(TimerActivity.make(model: model, shown: shown, ending: ending, tabID: Self.tabID))
        // Raise its rank when the last minute starts.
        if !ending, let start = model.endingStarts(after: now) {
            // Wake then.
            endingAlarm.arm(at: start) { [weak self] in self?.updateActivity() }
        } else {
            // Nothing to wait for.
            endingAlarm.cancel()
        }
    }

    /// Starts or stops hiding distracting apps.
    private func updateBlocking() {
        // On while blocking is enabled and a focus session runs.
        let active = context.settings[TimerSettings.blockingEnabled] && model.pomodoro.isFocusing
        // Apply with the current list.
        blocker.update(active: active, blocked: context.settings[TimerSettings.blockedApps])
    }
}

/// The tab's root: reads the settings the panes depend on, so they redraw when those change.
struct TimerTabRoot: View {
    /// The shared state.
    let model: TimersModel
    /// The settings store.
    let settings: SettingsStore

    /// The tab.
    var body: some View {
        // The panes with the current settings.
        TimerTabView(
            model: model, pomodoroOnly: settings[TimerSettings.pomodoroOnly],
            showsMascot: settings[TimerSettings.showMascot],
            onModeChange: { mode in
                // Show and remember the tool.
                model.mode = mode
                // Remember it.
                settings[TimerSettings.mode] = mode
            },
            onLengthChange: { length in
                // Apply the length.
                model.setLength(length)
                // Remember it.
                settings[TimerSettings.length] = length.timeInterval
            })
    }
}
