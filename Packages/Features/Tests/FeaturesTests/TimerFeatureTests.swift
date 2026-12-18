// AppKit provides pid_t and NSRunningApplication.
import AppKit
// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context, registries and settings.
import NotchKit
// SwiftUI provides the hosting view that measures the tab.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides the lock behind the manual clock.
import os

// The feature under test.
@testable import Timers

/// A clock the test moves by hand.
final class ManualClock: TimeSource {
    /// Where the clock starts.
    let origin = ContinuousClock.now
    /// How far it has moved.
    private let offset = OSAllocatedUnfairLock(initialState: Duration.zero)

    /// The current instant.
    var now: ContinuousClock.Instant {
        // Origin plus the offset.
        origin + offset.withLock { $0 }
    }

    /// Moves the clock forward.
    /// - Parameter duration: How far.
    func advance(_ duration: Duration) {
        // Add to the offset.
        offset.withLock { $0 += duration }
    }
}

/// An idle source with a fixed answer.
struct FixedIdle: IdleSource {
    /// Seconds since the last input.
    let secondsSinceLastInput: TimeInterval
}

/// Records what the blocker hid, and has no way to quit anything.
@MainActor
final class RecordingHider: AppHiding {
    /// Processes hidden, in order.
    private(set) var hidden: [pid_t] = []

    /// Records the request.
    /// - Parameter processID: The app's process.
    func hide(processID: pid_t) -> Bool {
        // Remember it.
        hidden.append(processID)
        // Pretend macOS accepted.
        return true
    }
}

/// Tests for the Timer feature's model, blocking and lifecycle (TIME-01…04).
@MainActor
@Suite("Timer feature")
struct TimerFeatureTests {
    /// A throwaway settings store.
    func makeSettings() -> SettingsStore {
        // A unique suite.
        let name = "TimerFeatureTests.\(UUID().uuidString)"
        // Fresh defaults (fall back to standard only to avoid a force unwrap).
        let defaults = UserDefaults(suiteName: name) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: name)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// Every tool fits the default panel, so its buttons aren't cut off at the bottom.
    @Test(arguments: [TimerMode.timer, .stopwatch, .pomodoro])
    func fitsTheDefaultPanel(mode: TimerMode) {
        // An idle model shows the most controls.
        let model = TimersModel(
            clock: ManualClock(), idle: FixedIdle(secondsSinceLastInput: 0), length: .seconds(300))
        // The tool.
        model.mode = mode
        // The tab as the panel shows it, without saving anything.
        let host = NSHostingView(
            rootView: TimerTabView(
                model: model, pomodoroOnly: false, showsMascot: true, onModeChange: { _ in }, onLengthChange: { _ in }))
        // The panel keeps some space free below a tab.
        let available = AppearanceSettings.panelHeight.defaultValue - TabBarGeometry.bottomPadding
        // Everything shows.
        #expect(host.fittingSize.height <= available)
        // Also in the narrowest panel, which keeps some free on each side.
        #expect(
            host.fittingSize.width <= AppearanceSettings.panelWidthRange.lowerBound - 2 * TabBarGeometry.sidePadding)
    }

    /// A countdown that reaches its deadline rings once and stops waking.
    @Test func timerEndsAndRings() {
        // A hand-moved clock.
        let clock = ManualClock()
        // A model on it.
        let model = TimersModel(clock: clock, idle: FixedIdle(secondsSinceLastInput: 0), length: .seconds(90))
        // Events seen.
        var events: [TimerEvent] = []
        // Record them.
        model.onEvent = { events.append($0) }
        // Start.
        model.startTimer()
        // One wake-up scheduled.
        #expect(model.hasArmedAlarms)
        // Not due yet.
        clock.advance(.seconds(89))
        // Check.
        model.checkDeadlines()
        // Nothing yet.
        #expect(events.isEmpty)
        // Past the deadline.
        clock.advance(.seconds(2))
        // Check.
        model.checkDeadlines()
        // It rang.
        #expect(events == [.timerEnded])
        // Ringing, with no further wake-ups.
        #expect(model.countdown.isFinished && !model.hasArmedAlarms)
        // Stopping silences it.
        model.stopTimer()
        // Idle again.
        #expect(!model.countdown.isActive)
    }

    /// A repeating timer starts over from its deadline while someone's there, and stops repeating
    /// when nobody is.
    @Test func timerRepeatsUntilAway() {
        // A hand-moved clock.
        let clock = ManualClock()
        // Someone active a moment ago.
        let model = TimersModel(clock: clock, idle: FixedIdle(secondsSinceLastInput: 3), length: .seconds(60))
        // Events seen.
        var events: [TimerEvent] = []
        // Record them.
        model.onEvent = { events.append($0) }
        // Repeat on.
        model.repeats = true
        // Start at the origin.
        model.startTimer()
        // Noticed 400 ms late.
        clock.advance(.milliseconds(60_400))
        // Check.
        model.checkDeadlines()
        // It repeated, chained to the old deadline.
        #expect(events == [.timerRepeated] && model.countdown.deadline == clock.origin + .seconds(120))
        // The same model, but the user's been away ten minutes.
        let away = TimersModel(clock: clock, idle: FixedIdle(secondsSinceLastInput: 600), length: .seconds(60))
        // Events seen.
        var awayEvents: [TimerEvent] = []
        // Record them.
        away.onEvent = { awayEvents.append($0) }
        // Repeat on.
        away.repeats = true
        // Start now.
        away.startTimer()
        // Past the deadline.
        clock.advance(.seconds(61))
        // Check.
        away.checkDeadlines()
        // Rings instead of repeating.
        #expect(awayEvents == [.timerEnded])
        // No wake-ups left in either model's test.
        model.cancelAlarms()
    }

    /// A finished focus session counts in the stats and starts the break by itself.
    @Test func pomodoroRecordsStats() {
        // A hand-moved clock.
        let clock = ManualClock()
        // A model on it.
        let model = TimersModel(clock: clock, idle: FixedIdle(secondsSinceLastInput: 0))
        // Start focus.
        model.togglePomodoro()
        // Focusing.
        #expect(model.pomodoro.isFocusing)
        // Through the 25 minutes.
        clock.advance(.minutes(25) + .milliseconds(100))
        // Check.
        model.checkDeadlines()
        // One session, 25 minutes, today.
        #expect(model.stats.totalSessions == 1 && model.stats.day(Date()).minutes == 25)
        // The short break started by itself.
        #expect(model.pomodoro.phase == .shortBreak && model.pomodoro.isRunning)
        // Through the break.
        clock.advance(.minutes(5))
        // Check.
        model.checkDeadlines()
        // Focus waits for the user, with the alarm state up.
        #expect(model.pomodoro.phase == .focus && !model.pomodoro.isRunning && model.pomodoroAwaitingStart)
        // Clean up.
        model.cancelAlarms()
    }

    /// The blocker hides listed apps only, never us, and only while active.
    @Test func blockerHidesOnlyListedApps() {
        // A ledger to own its observer.
        let ledger = ResourceLedger()
        // A recording hider.
        let hider = RecordingHider()
        // The blocker.
        let blocker = DistractionBlocker(resources: ledger, hider: hider, ownBundleID: "io.example.self")
        // Active with TextEdit listed.
        blocker.update(active: true, blocked: ["com.apple.TextEdit"])
        // It watches activations through the ledger.
        #expect(blocker.isActive && ledger.count(of: .observer) == 1)
        // TextEdit comes forward.
        blocker.appCameForward(AppIdentity(bundleID: "com.apple.TextEdit", processID: 4242))
        // Calculator isn't listed.
        blocker.appCameForward(AppIdentity(bundleID: "com.apple.calculator", processID: 4343))
        // Only TextEdit was hidden.
        #expect(hider.hidden.contains(4242) && !hider.hidden.contains(4343))
        // We never hide ourselves even if listed.
        #expect(
            !DistractionBlocker.shouldHide(
                bundleID: "io.example.self", blocked: ["io.example.self"], ownBundleID: "io.example.self"))
        // Focus ends: stop watching.
        blocker.update(active: false, blocked: ["com.apple.TextEdit"])
        // The observer is gone.
        #expect(!blocker.isActive && ledger.isEmpty)
        // An empty list never watches.
        blocker.update(active: true, blocked: [])
        // Nothing installed.
        #expect(!blocker.isActive)
    }

    /// Starting registers the tab and header buttons; focus reports to the shared signal; stopping
    /// ends the session and releases everything.
    @Test func featureLifecycle() async throws {
        // Shared registries.
        let tabs = TabRegistry()
        // Header buttons.
        let buttons = HeaderButtonRegistry()
        // The context.
        let context = FeatureContext(
            featureID: TimerFeature.id, settings: makeSettings(), permissions: PermissionsCenter(), tabs: tabs,
            buttons: buttons)
        // A private focus signal.
        let focus = FocusSession()
        // The feature on a manual clock.
        let feature = TimerFeature(
            context: context, model: TimersModel(clock: ManualClock(), idle: FixedIdle(secondsSinceLastInput: 0)),
            focusSession: focus)
        // Start.
        try await feature.start()
        // The tab is there.
        #expect(tabs.tab(id: "timer") != nil)
        // So are the three header buttons.
        #expect(Set(buttons.buttons.map { $0.id }) == ["timer.pomodoro", "timer.stopwatch", "timer.timer"])
        // Start a focus session.
        feature.model.togglePomodoro()
        // The signal follows, and the tab is the current activity.
        #expect(focus.isFocusing && tabs.activityTabID == "timer")
        // Stop the feature.
        await feature.stop()
        // The session ended, the activity cleared, the ledger is empty.
        #expect(!focus.isFocusing && tabs.activityTabID == nil && context.resources.isEmpty)
    }

    /// The closed island shows the running timer, ranks it above music only in its last minute
    /// and while ringing, and takes it down when the timer stops.
    @Test func timerActivityFollowsTheCountdown() async throws {
        // Where activities are posted.
        let activities = ActivityCenter()
        // Settings with a three-minute timer (the feature applies the saved length on start).
        let settings = makeSettings()
        // Three minutes.
        settings[TimerSettings.length] = 180
        // The context.
        let context = FeatureContext(
            featureID: TimerFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: activities)
        // A hand-moved clock.
        let clock = ManualClock()
        // A three-minute timer.
        let model = TimersModel(clock: clock, idle: FixedIdle(secondsSinceLastInput: 0), length: .seconds(180))
        // The feature.
        let feature = TimerFeature(context: context, model: model, focusSession: FocusSession())
        // Start.
        try await feature.start()
        // Nothing running, nothing shown.
        #expect(activities.activity(id: TimerActivity.id) == nil)
        // Start the timer.
        model.startTimer()
        // Shown at the running rank.
        #expect(activities.activity(id: TimerActivity.id)?.priority == TimerActivity.runningPriority)
        // Into the last minute.
        clock.advance(.seconds(130))
        // The feature re-ranks (the alarm would call this at the minute mark).
        feature.updateActivity()
        // Now it outranks music.
        #expect(activities.activity(id: TimerActivity.id)?.priority == .timerEnding)
        // Past the end: it rings.
        clock.advance(.seconds(60))
        // Handle the deadline.
        model.checkDeadlines()
        // Still at the ending rank while ringing.
        #expect(model.countdown.isFinished && activities.activity(id: TimerActivity.id)?.priority == .timerEnding)
        // Stop it.
        model.stopTimer()
        // Gone.
        #expect(activities.activity(id: TimerActivity.id) == nil)
        // A stopwatch shows instead when it runs.
        model.toggleStopwatch()
        // Shown at the running rank.
        #expect(model.shownTimer == .stopwatch && activities.activity(id: TimerActivity.id) != nil)
        // Stop the feature.
        await feature.stop()
        // Gone, nothing held.
        #expect(activities.activity(id: TimerActivity.id) == nil && context.resources.isEmpty)
    }
}
