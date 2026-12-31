// AppKit provides workspace notifications.
import AppKit
// NotchKit provides the Feature protocol, popups and live activities.
import NotchKit
// NotchUI provides colors for the activity.
import NotchUI
// SwiftUI provides the activity's views.
import SwiftUI

/// Break Reminders' settings (TIME-06). Keys start with `breaks.`.
enum BreakSettings {
    /// Whether a kind of reminder is on.
    /// - Parameter kind: The kind.
    static func enabled(_ kind: BreakKind) -> SettingKey<Bool> {
        // breaks.<kind>.enabled.
        SettingKey("breaks.\(kind.rawValue).enabled", default: kind.isOnByDefault)
    }

    /// Minutes between reminders of a kind.
    /// - Parameter kind: The kind.
    static func minutes(_ kind: BreakKind) -> SettingKey<Int> {
        // breaks.<kind>.minutes.
        SettingKey("breaks.\(kind.rawValue).minutes", default: kind.defaultMinutes)
    }

    /// The custom reminder's text.
    static let customText = SettingKey<String>("breaks.custom.text", default: "")
    /// Minutes away (idle, locked or asleep) that count as a break and start every interval over.
    static let awayMinutes = SettingKey<Int>("breaks.awayMinutes", default: 5)
    /// The longest interval allowed, in minutes.
    static let minutesRange = 1...240
}

/// Reminders to rest the eyes (20-20-20), stand, drink water, or the user's own (TIME-06).
/// Quiet during calls, full-screen apps and presentations; time away counts as a break.
@MainActor
final class BreakRemindersFeature: Feature {
    /// Stable key; also names its settings (`breaks.*`).
    static let id: FeatureID = "breakReminders"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Break Reminders", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Rest your eyes, stand up and drink water, quietly skipped during calls.", bundle: .texts)
    }
    /// The ID of the eye-break countdown activity.
    static let eyeActivityID = "breakReminders.eyes"
    /// How long the eye break lasts.
    static let eyeBreak: Duration = .seconds(20)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The alarms.
    let scheduler: BreakScheduler
    /// When the user went away (locked or asleep), while away.
    private var awaySince: Date?
    /// Removes the eye-break countdown.
    private let eyeAlarm = DeadlineAlarm()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real conditions.
        self.init(context: context, scheduler: BreakScheduler(conditions: SystemBreakConditions()))
    }

    /// Creates the feature with its scheduler (tests pass one with fake conditions).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - scheduler: The alarms.
    init(context: FeatureContext, scheduler: BreakScheduler) {
        // Keep the context.
        self.context = context
        // Keep the scheduler.
        self.scheduler = scheduler
    }

    /// Arms the reminders and follows lock, sleep and the settings.
    func start() async throws {
        // Reminders show through the island.
        scheduler.onRemind = { [weak self] kind in self?.remind(kind) }
        // Apply the settings.
        applySettings()
        // Each kind's settings.
        for kind in BreakKind.allCases {
            // On or off.
            context.onSettingChange(BreakSettings.enabled(kind)) { [weak self] _ in self?.applySettings() }
            // The interval.
            context.onSettingChange(BreakSettings.minutes(kind)) { [weak self] _ in self?.applySettings() }
        }
        // The away threshold.
        context.onSettingChange(BreakSettings.awayMinutes) { [weak self] _ in self?.applySettings() }
        // The workspace's notifications.
        let workspace = NSWorkspace.shared.notificationCenter
        // Sleep and display sleep start time away.
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            // Note when.
            context.resources.observe(name, in: workspace) { [weak self] in self?.wentAway(at: Date()) }
        }
        // Waking ends it.
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            // Restart the intervals if away long enough.
            context.resources.observe(name, in: workspace) { [weak self] in self?.cameBack(at: Date()) }
        }
        // Screen lock and unlock come as distributed notifications.
        let distributed = DistributedNotificationCenter.default()
        // Locked.
        context.resources.observe(Notification.Name("com.apple.screenIsLocked"), in: distributed) { [weak self] in
            // Away from now.
            self?.wentAway(at: Date())
        }
        // Unlocked.
        context.resources.observe(Notification.Name("com.apple.screenIsUnlocked"), in: distributed) {
            [weak self] in
            // Back.
            self?.cameBack(at: Date())
        }
        // The scheduler's alarms are released with the feature.
        context.resources.track(.timer) { [scheduler, eyeAlarm] in
            // Every reminder alarm.
            scheduler.cancelAll()
            // The eye countdown's end.
            eyeAlarm.cancel()
        }
        // Note the start.
        context.logger.info("break reminders feature started")
    }

    /// Stops every alarm and removes anything shown.
    func stop() async {
        // Alarms, observers and the countdown.
        context.resources.releaseAll()
        // No callbacks.
        scheduler.onRemind = nil
        // Note the stop.
        context.logger.info("break reminders feature stopped")
    }

    /// Shows a reminder: a 20-second countdown for the eyes, a popup for the rest.
    /// - Parameter kind: The kind.
    func remind(_ kind: BreakKind) {
        // Note it.
        context.logger.info("break reminder: \(kind.rawValue, privacy: .public)")
        // The eye break counts down beside the notch.
        if kind == .eyes {
            // When it ends.
            let end = ContinuousClock.now + Self.eyeBreak
            // Show it.
            context.showActivity(Self.eyeActivity(until: end))
            // Take it down at the end.
            eyeAlarm.arm(at: end) { [weak self] in self?.context.hideActivity(id: Self.eyeActivityID) }
        } else {
            // A popup for a few seconds.
            context.showPopup(
                IslandPopup(systemImage: kind.systemImage, title: title(for: kind), duration: 6, alert: .breaks))
        }
    }

    /// The reminder's words.
    /// - Parameter kind: The kind.
    func title(for kind: BreakKind) -> String {
        // One each.
        switch kind {
        case .eyes:
            // 20-20-20.
            return String(localized: "Look at something far away for 20 seconds", bundle: .texts)
        case .stand:
            // Stand.
            return String(localized: "Time to stand up and stretch", bundle: .texts)
        case .water:
            // Water.
            return String(localized: "Time for a glass of water", bundle: .texts)
        case .custom:
            // The user's text, or a plain default.
            let text = context.settings[BreakSettings.customText]
            // Fall back when empty.
            return text.isEmpty ? String(localized: "Time for a break", bundle: .texts) : text
        }
    }

    /// The eye-break countdown: an eye on the left, seconds left on the right.
    /// - Parameter end: When the break ends.
    static func eyeActivity(until end: ContinuousClock.Instant) -> LiveActivity {
        // Above the clock, below meeting countdowns.
        LiveActivity(
            id: eyeActivityID, priority: ActivityPriority(rawValue: 650),
            accent: RGBAColor(red: 0.35, green: 0.8, blue: 0.6),
            leading: {
                // An eye.
                Image(systemName: "eye").foregroundStyle(Color(red: 0.35, green: 0.8, blue: 0.6))
            },
            trailing: {
                // Seconds left.
                EyeCountdown(end: end)
            },
            minimal: {
                // Just the eye.
                Image(systemName: "eye").foregroundStyle(Color(red: 0.35, green: 0.8, blue: 0.6))
            })
    }

    /// Reads the settings into the scheduler.
    private func applySettings() {
        // The settings store.
        let settings = context.settings
        // The away threshold, at least a minute.
        scheduler.awaySeconds = TimeInterval(max(1, settings[BreakSettings.awayMinutes]) * 60)
        // The enabled kinds and their intervals.
        var intervals: [BreakKind: Duration] = [:]
        // Each kind.
        for kind in BreakKind.allCases where settings[BreakSettings.enabled(kind)] {
            // Its minutes, kept in range.
            let minutes = min(
                BreakSettings.minutesRange.upperBound,
                max(BreakSettings.minutesRange.lowerBound, settings[BreakSettings.minutes(kind)]))
            // As a duration.
            intervals[kind] = .seconds(minutes * 60)
        }
        // Apply.
        scheduler.configure(intervals)
    }

    /// Notes when the user went away (locked or asleep).
    /// - Parameter now: When.
    private func wentAway(at now: Date) {
        // Keep the first moment.
        if awaySince == nil { awaySince = now }
    }

    /// The user is back: if away long enough, that was a break, so every interval starts over.
    /// - Parameter now: When.
    func cameBack(at now: Date) {
        // When they left.
        guard let since = awaySince else { return }
        // Back now.
        awaySince = nil
        // A real break.
        if now.timeIntervalSince(since) >= scheduler.awaySeconds {
            // Start over.
            scheduler.restartAll()
        }
    }
}

/// Whole seconds left in the eye break, once a second.
struct EyeCountdown: View {
    /// When the break ends.
    let end: ContinuousClock.Instant

    /// The seconds.
    var body: some View {
        // Once a second, only while shown.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            // Seconds left, rounded up.
            Text("\(max(0, Int((end - .now).timeInterval.rounded(.up))))")
                // Even digits.
                .monospacedDigit()
                // Small and bold.
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                // White on the island.
                .foregroundStyle(.white)
        }
    }
}
