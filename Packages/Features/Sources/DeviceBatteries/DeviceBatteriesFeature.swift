// AppKit provides the wake notification.
import AppKit
// NotchKit provides the feature protocol, Home cards and popups.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's view.
import SwiftUI
// SystemBridge provides the battery reader.
import SystemBridge

/// The Device Batteries feature's settings.
enum DeviceBatteriesSettings {
    /// Warn when an accessory drops to this percentage.
    static let lowThreshold = SettingKey<Int>("deviceBatteries.lowThreshold", default: 20)
    /// Warn about low batteries.
    static let alertLow = SettingKey<Bool>("deviceBatteries.alertLow", default: true)
    /// Say when an accessory is fully charged.
    static let alertFull = SettingKey<Bool>("deviceBatteries.alertFull", default: true)
}

/// The accessories, for the card.
@MainActor
@Observable
final class DeviceBatteriesModel {
    /// Every accessory with a battery, by name.
    var batteries: [DeviceBattery] = []
}

/// Decides which alerts to show from one reading to the next.
struct BatteryAlerts {
    /// What to say.
    enum Alert: Equatable {
        /// Dropped to or below the threshold.
        case low(DeviceBattery)
        /// Reached 100 %.
        case full(DeviceBattery)
    }

    /// The last percentage per accessory.
    private(set) var last: [String: Int] = [:]

    /// Compares a reading with the last one.
    /// - Parameters:
    ///   - batteries: The new reading.
    ///   - threshold: The low percentage.
    ///   - low: Whether low alerts are on.
    ///   - full: Whether full alerts are on.
    /// - Returns: The alerts, in reading order.
    mutating func check(_ batteries: [DeviceBattery], threshold: Int, low: Bool, full: Bool) -> [Alert] {
        // The alerts.
        var alerts: [Alert] = []
        // Each accessory.
        for battery in batteries {
            // The last percentage, if seen before.
            let previous = last[battery.id]
            // Low: at or under the threshold, and it wasn't before (or it's new).
            if low, battery.percent <= threshold, previous.map({ $0 > threshold }) ?? true {
                // Warn once.
                alerts.append(.low(battery))
            }
            // Full: reached 100 from below (never on first sight).
            if full, battery.percent >= 100, let previous, previous < 100 {
                // Say once.
                alerts.append(.full(battery))
            }
            // Remember it.
            last[battery.id] = battery.percent
        }
        // Forget accessories that went away, so they warn again when back.
        let present = Set(batteries.map(\.id))
        // Drop the rest.
        last = last.filter { present.contains($0.key) }
        // Done.
        return alerts
    }
}

/// Shows Magic Keyboard, Mouse and Trackpad batteries on a Home card, and warns when one runs low
/// or finishes charging (AUD-10).
@MainActor
final class DeviceBatteriesFeature: Feature {
    /// Stable key; also names its settings (`deviceBatteries.*`).
    static let id: FeatureID = "deviceBatteries"
    /// Its place in Settings.
    static let group: FeatureGroup = .battery
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Device Batteries", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "See your keyboard, mouse and trackpad batteries, and get a warning when one runs low.",
            bundle: .texts)
    }
    /// How often to read: battery levels change slowly, and a reading costs one wakeup.
    static let interval: TimeInterval = 10 * 60

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The reader.
    private let reader: any DeviceBatteryReading
    /// The card's state.
    let model = DeviceBatteriesModel()
    /// The alert memory.
    private var alerts = BatteryAlerts()
    /// A read in progress.
    private var readTask: Task<Void, Never>?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real registry.
        self.init(context: context, reader: IOKitBatteryReader())
    }

    /// Creates the feature with its reader (tests pass a double).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - reader: Reads the batteries.
    init(context: FeatureContext, reader: any DeviceBatteryReading) {
        // Keep the context.
        self.context = context
        // The reader.
        self.reader = reader
    }

    /// Reads now, then every ten minutes and after wake; adds the card.
    func start() async throws {
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "deviceBatteries.card", title: String(localized: "Batteries", bundle: .texts),
                systemImage: "battery.75percent", order: 60, defaultSpan: .wide
            ) { [model] span in
                // The list.
                DeviceBatteriesCard(model: model, span: span)
            })
        // Every ten minutes.
        context.resources.repeating(every: Self.interval) { [weak self] in self?.refresh() }
        // After the Mac wakes (accessories reconnect then).
        context.resources.observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) {
            [weak self] in self?.refresh()
        }
        // A read in progress is cancelled on stop.
        context.resources.track(.task) { [weak self] in self?.readTask?.cancel() }
        // The first read.
        await read()
        // Note the start.
        context.logger.info("device batteries started with \(self.model.batteries.count) accessories")
        // The lock screen and the desktop widgets can show them.
        context.offerGlance(
            \.devices,
            GlanceSource(read: { [model] in
                // Nothing while none is connected.
                model.batteries.isEmpty
                    ? nil
                    : model.batteries.map {
                        // Name, level and symbol.
                        DeviceGlance(id: $0.id, name: $0.name, percent: $0.percent, systemImage: $0.kind.symbol)
                    }
            }))
    }

    /// Releases the card, timer and observer.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Forget the read.
        readTask = nil
        // Note the stop.
        context.logger.info("device batteries stopped")
    }

    /// Starts a read unless one is running.
    func refresh() {
        // One at a time.
        guard readTask == nil else { return }
        // Read.
        readTask = Task { @MainActor [weak self] in
            // Read and alert.
            await self?.read()
            // Done.
            self?.readTask = nil
        }
    }

    /// Reads the batteries, updates the card and shows alerts.
    func read() async {
        // The reading.
        let batteries = await reader.batteries()
        // Stopped meanwhile.
        guard !Task.isCancelled else { return }
        // Only real changes reach the view.
        if model.batteries != batteries { model.batteries = batteries }
        // The settings.
        let settings = context.settings
        // Compare with the last reading.
        let found = alerts.check(
            batteries, threshold: settings[DeviceBatteriesSettings.lowThreshold],
            low: settings[DeviceBatteriesSettings.alertLow], full: settings[DeviceBatteriesSettings.alertFull])
        // Each alert.
        for alert in found {
            // Its popup.
            switch alert {
            // Low.
            case .low(let battery):
                // Name and level.
                context.showPopup(
                    IslandPopup(
                        systemImage: "battery.25percent",
                        title: String(localized: "\(battery.name) battery low: \(battery.percent)%", bundle: .texts),
                        duration: 4, alert: .battery))
            // Full.
            case .full(let battery):
                // Name.
                context.showPopup(
                    IslandPopup(
                        systemImage: "battery.100percent.bolt",
                        title: String(localized: "\(battery.name) is fully charged", bundle: .texts), duration: 3,
                        alert: .battery))
            }
        }
    }
}

/// The Home card: a row per accessory with its icon, name and level.
struct DeviceBatteriesCard: View {
    /// The accessories.
    let model: DeviceBatteriesModel
    /// The card's size.
    let span: HomeCardSpan
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The list, or a note when nothing reports a battery.
    var body: some View {
        // Nothing to show.
        if model.batteries.isEmpty {
            // Explain.
            Text("No accessories with a battery are connected.", bundle: .texts)
                // Small and dim.
                .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                // Centered.
                .multilineTextAlignment(.center)
        } else {
            // One per row, as many as fit.
            VStack(alignment: .leading, spacing: 4) {
                // Each accessory (two per row of card height).
                ForEach(model.batteries.prefix(span.rows * 2)) { battery in
                    // Icon, name, level.
                    HStack(spacing: 6) {
                        // What it is.
                        Image(systemName: battery.kind.symbol).frame(width: 18)
                        // Its name.
                        Text(battery.name).lineLimit(1)
                        // Push the level right.
                        Spacer(minLength: 4)
                        // The level.
                        Text(verbatim: "\(battery.percent)%").monospacedDigit()
                            // Red when low.
                            .foregroundStyle(battery.percent <= 20 ? Color.red : theme.primary)
                    }
                    // Read as one line.
                    .accessibilityElement(children: .combine)
                }
            }
            // Body text.
            .font(theme.font(.body))
            // The island's text color.
            .foregroundStyle(theme.primary)
        }
    }
}
