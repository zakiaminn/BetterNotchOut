// NotchKit provides the feature protocol, tabs and cards.
import NotchKit
// SystemBridge provides the statistics and sensors.
import SystemBridge

/// The System Monitor's settings.
enum SystemMonitorSettings {
    /// Seconds between readings while it's open.
    static let interval = SettingKey<Int>("systemMonitor.interval", default: 2)
    /// Sort programs by energy instead of processor use.
    static let sortsByEnergy = SettingKey<Bool>("systemMonitor.sortsByEnergy", default: false)
}

/// Processor, graphics, memory, network and temperatures, with the busiest programs (SYS-01,
/// SYS-03, SYS-04). It reads only while its tab or card is on screen.
@MainActor
final class SystemMonitorFeature: Feature {
    /// Stable key; also names its settings (`systemMonitor.*`).
    static let id: FeatureID = "systemMonitor"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "System Monitor", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "See processor, graphics, memory, network and temperatures, and which apps use the most.",
            bundle: .texts)
    }
    /// The tab's ID.
    static let tabID = "systemMonitor"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The readings.
    let model: SystemMonitorModel

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real Mac.
        self.init(
            context: context, stats: SystemStatsBridge.shared, sensors: TemperatureSensors.forThisMac)
    }

    /// Creates the feature with its readers (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - stats: The statistics.
    ///   - sensors: The temperatures.
    init(context: FeatureContext, stats: any SystemStatsReading, sensors: any TemperatureSensing) {
        // Kept.
        self.context = context
        // Reads only when asked.
        model = SystemMonitorModel(stats: stats, sensors: sensors)
    }

    /// Adds the tab and the card.
    func start() async throws {
        // The settings, for the views.
        let settings = context.settings
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "System", bundle: .texts), systemImage: "gauge.medium",
                order: 70, preferredHeight: 210
            ) { [model] in
                // The numbers and the programs.
                SystemMonitorTab(model: model, settings: settings)
            })
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "systemMonitor.card", title: String(localized: "System", bundle: .texts),
                systemImage: "gauge.medium", order: 100, defaultSpan: .large
            ) { [model] span in
                // The numbers.
                SystemMonitorCard(model: model, settings: settings, span: span)
            })
        // Note the start.
        context.logger.info("system monitor started")
        // The desktop widgets can show it. Whoever shows it asks for readings, so nothing is measured
        // while nobody looks.
        context.offerGlance(
            \.system, GlanceSource(read: { [model] in model.glance() }, refresh: { [model] in await model.update() }))
    }

    /// Removes the tab and the card.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("system monitor stopped")
    }
}
