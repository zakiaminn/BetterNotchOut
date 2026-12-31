// AppKit provides NSWorkspace and its notifications.
import AppKit
// NotchKit provides the Feature protocol and data files.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// Screen Time's settings (TIME-11). Keys start with `screenTime.`.
enum ScreenTimeSettings {
    /// Minutes without input before counting pauses.
    static let idleMinutes = SettingKey<Int>("screenTime.idleMinutes", default: 2)
}

/// Time per app, today and this week (TIME-11). Counts only while the screen is unlocked, the
/// Mac awake and someone at it (or a video playing). Stored locally and clearable.
@MainActor
final class ScreenTimeFeature: Feature {
    /// Stable key; also names its settings (`screenTime.*`) and its tab.
    static let id: FeatureID = "screenTime"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Screen Time", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "How long you spend in each app, today and this week. Kept on this Mac.", bundle: .texts)
    }
    /// Seconds between idle checks.
    static let tickInterval: TimeInterval = 60
    /// Seconds between saves.
    static let saveInterval: TimeInterval = 300

    /// The running instance, so its Settings page can clear the history it holds.
    private(set) static weak var running: ScreenTimeFeature?

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Where usage is stored.
    private let file: FeatureDataFile<UsageLedger>
    /// The input and video checks.
    private let presence: any PresenceSource
    /// The tracker, while running.
    private(set) var tracker: ScreenTimeTracker?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real file and checks.
        self.init(
            context: context, file: FeatureDataFile(feature: Self.id, name: "usage.json"), presence: SystemPresence())
    }

    /// Creates the feature with its storage and checks (tests pass their own).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - file: Where usage is stored.
    ///   - presence: The input and video checks.
    init(context: FeatureContext, file: FeatureDataFile<UsageLedger>, presence: any PresenceSource) {
        // Keep the context.
        self.context = context
        // The file.
        self.file = file
        // The checks.
        self.presence = presence
    }

    /// Loads usage, follows the front app, locks and sleep, and adds the tab.
    func start() async throws {
        // The saved usage.
        let tracker = ScreenTimeTracker(ledger: file.load() ?? UsageLedger(), presence: presence)
        // Keep it.
        self.tracker = tracker
        // The idle threshold.
        applyIdle()
        // Follow changes to it.
        context.onSettingChange(ScreenTimeSettings.idleMinutes) { [weak self] _ in self?.applyIdle() }
        // Start with the app in front now.
        tracker.appActivated(NSWorkspace.shared.frontmostApplication?.bundleIdentifier, at: Date())
        // The workspace's notifications.
        let workspace = NSWorkspace.shared.notificationCenter
        // The app in front changes.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: workspace,
            extract: { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier },
            handler: { [weak tracker] app in tracker?.appActivated(app, at: Date()) })
        // Sleep and display sleep pause; wake resumes.
        for (name, asleep) in [
            (NSWorkspace.willSleepNotification, true), (NSWorkspace.screensDidSleepNotification, true),
            (NSWorkspace.didWakeNotification, false), (NSWorkspace.screensDidWakeNotification, false),
        ] {
            // Observe each.
            context.resources.observe(name, in: workspace) { [weak tracker] in
                // Pause or resume.
                asleep ? tracker?.pause(.asleep, at: Date()) : tracker?.resume(.asleep, at: Date())
            }
        }
        // Screen lock and unlock come as distributed notifications.
        let distributed = DistributedNotificationCenter.default()
        // Locked.
        context.resources.observe(Notification.Name("com.apple.screenIsLocked"), in: distributed) { [weak tracker] in
            // Pause.
            tracker?.pause(.locked, at: Date())
        }
        // Unlocked.
        context.resources.observe(Notification.Name("com.apple.screenIsUnlocked"), in: distributed) {
            [weak tracker] in
            // Resume.
            tracker?.resume(.locked, at: Date())
        }
        // Check for idleness once a minute, with leeway.
        context.resources.repeating(every: Self.tickInterval, leeway: 0.2) { [weak tracker] in
            // Pause or resume for idleness, and record the running span.
            tracker?.tick(at: Date())
        }
        // Save every few minutes.
        context.resources.repeating(every: Self.saveInterval, leeway: 0.2) { [weak self] in self?.save() }
        // The tab.
        context.addTab(
            IslandTab(
                id: "screenTime", title: String(localized: "Screen Time", bundle: .texts), systemImage: "hourglass",
                preferredHeight: 170
            ) { [weak self] in
                // The list, with a way to clear it.
                ScreenTimeTabView(tracker: tracker) { self?.clearHistory() }
            })
        // Reachable from the Settings page.
        Self.running = self
        // Note the start.
        context.logger.info("screen time feature started")
    }

    /// Records, saves and releases everything.
    func stop() async {
        // Close the running span and save.
        tracker?.commit(until: Date())
        // Save.
        save()
        // Observers, timers and tab.
        context.resources.releaseAll()
        // Forget the tracker.
        tracker = nil
        // No longer reachable.
        if Self.running === self { Self.running = nil }
        // Note the stop.
        context.logger.info("screen time feature stopped")
    }

    /// Forgets all usage, on disk too.
    func clearHistory() {
        // Empty the tracker.
        tracker?.clear(at: Date())
        // Delete the file.
        file.remove()
    }

    /// Writes usage when it changed.
    func save() {
        // Only with news.
        guard let tracker, tracker.hasUnsavedChanges else { return }
        // Write it; a failure is logged and retried next time.
        do {
            // Atomic write.
            try file.save(tracker.ledger)
            // Saved.
            tracker.markSaved()
        } catch {
            // Say why.
            context.logger.error("screen time save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Reads the idle threshold into the tracker.
    private func applyIdle() {
        // At least a minute.
        tracker?.idleThreshold = TimeInterval(max(1, context.settings[ScreenTimeSettings.idleMinutes]) * 60)
    }
}
