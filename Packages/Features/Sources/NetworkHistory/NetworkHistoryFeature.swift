// AppKit provides the sleep and wake notifications.
import AppKit
// NotchKit provides the feature protocol, tabs and cards.
import NotchKit
// SystemBridge provides the interface counters.
import SystemBridge

/// How much went over Wi-Fi and Ethernet each day, month and year (SYS-02). It counts every few
/// minutes, leaves out what happens while the Mac sleeps, and keeps a year on this Mac only.
@MainActor
final class NetworkHistoryFeature: Feature {
    /// Stable key; also names its settings and its file.
    static let id: FeatureID = "networkHistory"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Network History", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "See how much data went over Wi-Fi and Ethernet each day, month and year.", bundle: .texts)
    }
    /// Posted when Settings cleared the history.
    static let cleared = Notification.Name("BetterNotchOut.networkHistory.cleared")
    /// Seconds between counts while nobody looks: counters only ever grow, so nothing is missed.
    static let interval: TimeInterval = 5 * 60
    /// Where the history is kept.
    static let file = FeatureDataFile<TrafficLog>(feature: id, name: "traffic.json")

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Counts and saves.
    private let recorder: TrafficRecorder
    /// What the views show.
    let model = NetworkHistoryModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real counters and file.
        self.init(context: context, recorder: TrafficRecorder(stats: SystemStatsBridge.shared, file: Self.file))
    }

    /// Creates the feature with its recorder (tests pass one with a double and a temporary file).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - recorder: Counts and saves.
    init(context: FeatureContext, recorder: TrafficRecorder) {
        // Kept.
        self.context = context
        // Kept.
        self.recorder = recorder
    }

    /// Starts counting and adds the tab and the card.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: "networkHistory", title: String(localized: "Data", bundle: .texts),
                systemImage: "arrow.up.arrow.down", order: 72, preferredHeight: 190
            ) { [weak self, model] in
                // The totals and the bars.
                NetworkHistoryTab(model: model) { await self?.count() }
            })
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "networkHistory.card", title: String(localized: "Data", bundle: .texts),
                systemImage: "arrow.up.arrow.down", order: 102, showsByDefault: false, defaultSpan: .wide
            ) { [weak self, model] span in
                // Only the totals.
                NetworkHistoryCard(model: model, span: span).whileVisible(every: .seconds(10)) { await self?.count() }
            })
        // Every few minutes.
        context.resources.repeating(every: Self.interval, leeway: 0.3) { [weak self] in self?.countSoon() }
        // The workspace's news.
        let center = NSWorkspace.shared.notificationCenter
        // Before sleep: count up to now, then stop counting.
        context.resources.observe(NSWorkspace.willSleepNotification, in: center) { [weak self] in
            // In the background.
            Task { @MainActor in await self?.fallAsleep() }
        }
        // After waking: from here on.
        context.resources.observe(NSWorkspace.didWakeNotification, in: center) { [weak self] in
            // In the background.
            Task { @MainActor in await self?.wake() }
        }
        // Cleared in Settings.
        context.resources.observe(Self.cleared) { [weak self] in
            // Empty here too.
            Task { @MainActor in await self?.clear() }
        }
        // The starting point.
        await count()
        // Note the start.
        context.logger.info("network history started")
    }

    /// Counts one last time and stops.
    func stop() async {
        // What went through so far.
        await count()
        // The next start begins anew.
        await recorder.pause()
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("network history stopped")
    }

    /// Counts now and shows the result.
    func count() async {
        // Off the main thread.
        let log = await recorder.count()
        // Only real changes reach the views.
        if model.log != log { model.log = log }
    }

    /// Counts up to now; what follows isn't counted.
    func fallAsleep() async {
        // Up to now.
        await count()
        // Then nothing.
        await recorder.pause()
    }

    /// Sets a new starting point, leaving out what went through while asleep.
    func wake() async {
        // In case something counted meanwhile.
        await recorder.pause()
        // From here on.
        await count()
    }

    /// Forgets the history.
    private func clear() async {
        // On disk and in memory.
        await recorder.clear()
        // Shown.
        await count()
    }

    /// Counts from the timer.
    private func countSoon() {
        // In the background, gone when the feature stops.
        context.resources.task { [weak self] in await self?.count() }
    }
}
