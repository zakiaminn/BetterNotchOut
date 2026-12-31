// Foundation provides Data and Date.
import Foundation
// NotchKit provides the feature protocol, Home cards and popups.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's view.
import SwiftUI

/// The AirPods feature's settings.
enum AirPodsSettings {
    /// Show the batteries when the case opens nearby.
    static let casePopup = SettingKey<Bool>("airPods.casePopup", default: true)
    /// Say when AirPods or Beats connect or disconnect.
    static let connectAlerts = SettingKey<Bool>("airPods.connectAlerts", default: true)
}

/// The last announcement and the paired headphones, for the card.
@MainActor
@Observable
final class AirPodsModel {
    /// The latest announcement from nearby AirPods, if any.
    var latest: AirPodsAdvert?
    /// Paired AirPods and Beats.
    var paired: [PairedHeadphones] = []
    /// Whether Bluetooth can be used.
    var bluetoothAvailable = true
}

/// Shows AirPods batteries when their case opens nearby, connects them with one click, and says
/// when they connect or disconnect (AUD-09).
///
/// Only announcements with a strong signal count (strangers' AirPods across the room don't), and
/// nothing is scanned unless AirPods or Beats are paired with this Mac. Connecting happens only
/// from the card's button.
@MainActor
final class AirPodsFeature: Feature {
    /// Stable key; also names its settings (`airPods.*`).
    static let id: FeatureID = "airPods"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "AirPods", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "See AirPods batteries when you open the case, and connect them in one click.", bundle: .texts)
    }
    /// Weaker announcements come from someone else's AirPods.
    static let minimumSignal = -65
    /// The case counts as opened again after this long without an announcement.
    static let quietGap: TimeInterval = 60
    /// How often the scan restarts, so a case opened again is seen again.
    static let restartInterval: TimeInterval = 15

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Scans for announcements.
    private let scanner: any AirPodsScanning
    /// Paired devices.
    private let pairing: any HeadphonesPairing
    /// The clock (tests move it).
    private let now: @MainActor () -> Date
    /// The card's state.
    let model = AirPodsModel()
    /// When each model was last heard, and its lid counter.
    private var lastHeard: [UInt16: (date: Date, lid: UInt8)] = [:]

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real radios and clock.
        self.init(context: context, scanner: CoreBluetoothScanner(), pairing: IOBluetoothPairing(), now: { Date() })
    }

    /// Creates the feature with its radios (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - scanner: Scans for announcements.
    ///   - pairing: Paired devices.
    ///   - now: The clock.
    init(
        context: FeatureContext, scanner: any AirPodsScanning, pairing: any HeadphonesPairing,
        now: @escaping @MainActor () -> Date
    ) {
        // Keep each one.
        self.context = context
        // The scanner.
        self.scanner = scanner
        // Pairing.
        self.pairing = pairing
        // The clock.
        self.now = now
    }

    /// Reads the paired devices, scans if any are AirPods, and follows connections.
    func start() async throws {
        // Whether Bluetooth can be used at all.
        model.bluetoothAvailable = pairing.isAvailable
        // Paired headphones.
        model.paired = pairing.paired()
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "airPods.card", title: String(localized: "AirPods", bundle: .texts), systemImage: "airpods",
                order: 55, defaultSpan: .wide
            ) { [model, weak self] _ in
                // Batteries and the button.
                AirPodsCard(model: model) { self?.connect() }
            })
        // Connections and disconnections.
        let stopWatching = pairing.watchConnections { [weak self] name, connected in
            // Show and refresh.
            self?.connectionChanged(name: name, connected: connected)
        }
        // Released with the feature.
        context.resources.track(.observer) { stopWatching() }
        // Scan only with headphones paired.
        if !model.paired.isEmpty { startScanning() }
        // Note the start.
        context.logger.info("airpods started, paired headphones: \(self.model.paired.count)")
    }

    /// Stops scanning and watching.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Note the stop.
        context.logger.info("airpods stopped")
    }

    /// Starts the scan and its restarts.
    private func startScanning() {
        // Announcements.
        scanner.start { [weak self] data, strength in self?.receive(data, signal: strength) }
        // Restarted regularly so repeats are delivered.
        context.resources.repeating(every: Self.restartInterval, leeway: 0.2) { [weak self] in self?.scanner.restart() }
        // Stopped with the feature.
        context.resources.track(.observer) { [scanner] in scanner.stop() }
    }

    /// Handles one Apple announcement.
    /// - Parameters:
    ///   - data: Its manufacturer data.
    ///   - signal: Its strength (RSSI).
    func receive(_ data: Data, signal: Int) {
        // Proximity pairing messages only.
        guard let advert = AirPodsAdvert(manufacturerData: data) else { return }
        // Close by only.
        guard signal >= Self.minimumSignal else { return }
        // The card shows the latest.
        model.latest = advert
        // When this model was last heard.
        let last = lastHeard[advert.model]
        // The time now.
        let date = now()
        // Remember it.
        lastHeard[advert.model] = (date, advert.lidCounter)
        // Opened: first time, after a quiet gap, or the lid counter moved.
        let opened =
            last.map { date.timeIntervalSince($0.date) >= Self.quietGap || $0.lid != advert.lidCounter } ?? true
        // Popups can be turned off.
        guard opened, context.settings[AirPodsSettings.casePopup] else { return }
        // The batteries.
        context.showPopup(
            IslandPopup(
                systemImage: advert.symbol,
                title: advert.summary.isEmpty ? advert.name : "\(advert.name) · \(advert.summary)", duration: 4))
    }

    /// Connects the first paired AirPods that isn't connected (the card's button).
    func connect() {
        // The first one not yet connected.
        guard let target = model.paired.first(where: { !$0.isConnected }) else { return }
        // Connect it.
        let started = pairing.connect(target.address)
        // Say so.
        context.showPopup(
            IslandPopup(
                systemImage: "airpods",
                title: started
                    ? String(localized: "Connecting \(target.name)…", bundle: .texts)
                    : String(localized: "Couldn't connect \(target.name)", bundle: .texts)))
    }

    /// A pair of headphones connected or disconnected.
    /// - Parameters:
    ///   - name: Its name.
    ///   - connected: Whether it connected.
    private func connectionChanged(name: String, connected: Bool) {
        // Whether scanning was on.
        let wasScanning = !model.paired.isEmpty
        // Refresh the list.
        model.paired = pairing.paired()
        // Newly paired headphones start the scan.
        if !wasScanning, !model.paired.isEmpty { startScanning() }
        // Alerts can be turned off.
        guard context.settings[AirPodsSettings.connectAlerts] else { return }
        // Say so.
        context.showPopup(
            IslandPopup(
                systemImage: "airpods",
                title: connected
                    ? String(localized: "\(name) connected", bundle: .texts)
                    : String(localized: "\(name) disconnected", bundle: .texts)))
    }
}

/// The Home card: the latest batteries, and a button to connect.
struct AirPodsCard: View {
    /// The state.
    let model: AirPodsModel
    /// Connects the AirPods.
    let onConnect: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Batteries and the button.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // Bluetooth refused: nothing else works.
            if !model.bluetoothAvailable {
                // Where to allow it.
                Text("Allow Bluetooth for BetterNotchOut in System Settings → Privacy & Security.", bundle: .texts)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else if let latest = model.latest {
                // Icon and name.
                Label(latest.name, systemImage: latest.symbol).lineLimit(1)
                // Levels.
                Text(latest.summary).font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else if model.paired.isEmpty {
                // Nothing paired.
                Text("Pair AirPods with this Mac to see them here.", bundle: .texts)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else {
                // Paired but not heard.
                Text("Open the case near your Mac to see the batteries.", bundle: .texts)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            }
            // Connect, when paired headphones aren't connected.
            if let target = model.paired.first(where: { !$0.isConnected }) {
                // The button.
                Button {
                    // Connect.
                    onConnect()
                } label: {
                    // Its label.
                    Text("Connect \(target.name)", bundle: .texts).lineLimit(1)
                }
                // Island style.
                .buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 4)
                // A pill behind it.
                .background(Capsule().fill(theme.primary.opacity(0.15)))
            }
        }
        // Body text.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
    }
}
