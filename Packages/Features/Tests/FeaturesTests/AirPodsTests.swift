// Foundation provides Data, Date and UserDefaults.
import Foundation
// NotchKit provides the context.
import NotchKit
// Swift Testing.
import Testing

// The feature under test.
@testable import AirPods

/// A scanner that never touches the radio: tests push adverts by hand.
@MainActor
final class FakeScanner: AirPodsScanning {
    /// Where adverts go.
    var handler: (@MainActor (Data, Int) -> Void)?
    /// How many restarts were asked for.
    var restarts = 0
    /// Whether scanning.
    var isScanning = false

    /// Starts "scanning".
    /// - Parameter handler: Where adverts go.
    func start(_ handler: @escaping @MainActor (Data, Int) -> Void) {
        // Keep it.
        self.handler = handler
        // On.
        isScanning = true
    }

    /// Counts a restart.
    func restart() {
        // One more.
        restarts += 1
    }

    /// Stops.
    func stop() {
        // Off.
        isScanning = false
        // Forget the handler.
        handler = nil
    }
}

/// Paired devices held in memory; connecting is only recorded.
@MainActor
final class FakePairing: HeadphonesPairing {
    /// Always usable.
    var isAvailable: Bool {
        // Yes.
        true
    }
    /// The paired list.
    var devices: [PairedHeadphones]
    /// Addresses asked to connect.
    var connected: [String] = []
    /// The connection handler, while watched.
    var watcher: (@MainActor (String, Bool) -> Void)?

    /// Creates a list.
    /// - Parameter devices: The paired devices.
    init(_ devices: [PairedHeadphones]) {
        // Keep them.
        self.devices = devices
    }

    /// The paired list.
    func paired() -> [PairedHeadphones] {
        // As set.
        devices
    }

    /// Records a connection.
    /// - Parameter address: The address.
    func connect(_ address: String) -> Bool {
        // Record it.
        connected.append(address)
        // Started.
        return true
    }

    /// Keeps the handler.
    /// - Parameter handler: The handler.
    func watchConnections(_ handler: @escaping @MainActor (String, Bool) -> Void) -> () -> Void {
        // Keep it.
        watcher = handler
        // Stopping forgets it.
        return { [weak self] in self?.watcher = nil }
    }
}

/// AirPods: advert parsing from synthetic bytes, the case-open popup, connecting and alerts.
@MainActor
struct AirPodsTests {
    /// A synthetic proximity pairing message: AirPods Pro, left 80 %, right 70 %, case 50 %, case charging.
    static func advert(lid: UInt8 = 1, status: UInt8 = 0x2B, buds: UInt8 = 0x87, charging: UInt8 = 0x45) -> Data {
        // Company ID (little-endian), type, length, prefix, model, status, buds, charging+case, lid, padding.
        Data([0x4C, 0x00, 0x07, 0x19, 0x01, 0x0E, 0x20, status, buds, charging, lid, 0x00, 0x00])
    }

    /// Bytes decode to levels, in the order the status bit gives.
    @Test func parsesAdverts() throws {
        // Status bit 0x20 set: right nibble first.
        let advert = try #require(AirPodsAdvert(manufacturerData: Self.advert()))
        // The model.
        #expect(advert.model == 0x0E20 && advert.name == "AirPods Pro" && advert.symbol == "airpodspro")
        // Right is the high nibble (8 → 80), left the low (7 → 70); the case is 5 → 50.
        #expect(advert.right == 80 && advert.left == 70 && advert.caseLevel == 50)
        // The case is charging (0x4), the buds aren't.
        #expect(advert.caseCharging && !advert.leftCharging && !advert.rightCharging)
        // Bit clear: left first.
        let flipped = try #require(AirPodsAdvert(manufacturerData: Self.advert(status: 0x0B)))
        // Swapped.
        #expect(flipped.left == 80 && flipped.right == 70)
        // Unknown levels (15) are nil; the summary skips them.
        let unknown = try #require(AirPodsAdvert(manufacturerData: Self.advert(buds: 0xF9, charging: 0x0F)))
        // Only one bud known.
        #expect(unknown.summary == "L 90%")
        // Not Apple.
        #expect(AirPodsAdvert(manufacturerData: Data([0x06, 0x00, 0x07, 0, 0, 0, 0, 0, 0, 0, 0])) == nil)
        // Another Apple message type.
        #expect(AirPodsAdvert(manufacturerData: Data([0x4C, 0x00, 0x10, 0, 0, 0, 0, 0, 0, 0, 0])) == nil)
        // Too short.
        #expect(AirPodsAdvert(manufacturerData: Data([0x4C, 0x00, 0x07])) == nil)
    }

    /// The case-open popup: close by only, once per opening, again after the lid counter moves.
    @Test func caseOpenPopup() async throws {
        // AirPods paired.
        let pairing = FakePairing([
            PairedHeadphones(address: "00-11-22-33-44-55", name: "AirPods Pro", isConnected: false)
        ])
        // The radio.
        let scanner = FakeScanner()
        // Popups.
        let popups = PopupRecorder()
        // A clock.
        var clock = Date(timeIntervalSince1970: 1_000_000)
        // The context.
        let context = FeatureContext(
            featureID: AirPodsFeature.id,
            settings: SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: popups.center(),
            homeCards: HomeCardRegistry())
        // The feature.
        let feature = AirPodsFeature(context: context, scanner: scanner, pairing: pairing, now: { clock })
        // Start.
        try await feature.start()
        // Paired headphones: scanning.
        #expect(scanner.isScanning)
        // Far away: ignored.
        scanner.handler?(Self.advert(), -80)
        // Nothing.
        #expect(popups.popups.isEmpty && feature.model.latest == nil)
        // Close by: the batteries.
        scanner.handler?(Self.advert(), -50)
        // Shown.
        #expect(popups.popups.map(\.title) == ["AirPods Pro · L 70% · R 80% · Case 50%"])
        // Repeats a few seconds later: quiet.
        clock += 5
        // Again.
        scanner.handler?(Self.advert(), -50)
        // Still one.
        #expect(popups.popups.count == 1)
        // The lid opened again.
        scanner.handler?(Self.advert(lid: 2), -50)
        // Shown again.
        #expect(popups.popups.count == 2)
        // A minute of silence, then heard again.
        clock += 61
        // Again.
        scanner.handler?(Self.advert(lid: 2), -50)
        // Shown again.
        #expect(popups.popups.count == 3)
        // Connect from the card.
        feature.connect()
        // Asked once, for the paired address.
        #expect(pairing.connected == ["00-11-22-33-44-55"])
        // They connect.
        pairing.devices = [PairedHeadphones(address: "00-11-22-33-44-55", name: "AirPods Pro", isConnected: true)]
        // Reported.
        pairing.watcher?("AirPods Pro", true)
        // Said.
        #expect(popups.popups.last?.title == "AirPods Pro connected")
        // Stop.
        await feature.stop()
        // Scanning stopped, nothing watched or held.
        #expect(!scanner.isScanning && pairing.watcher == nil && context.resources.isEmpty)
    }

    /// Nothing paired: no scanning at all.
    @Test func noScanWithoutPairedHeadphones() async throws {
        // Nothing paired.
        let pairing = FakePairing([])
        // The radio.
        let scanner = FakeScanner()
        // The context.
        let context = FeatureContext(
            featureID: AirPodsFeature.id,
            settings: SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            permissions: PermissionsCenter(), tabs: TabRegistry(), homeCards: HomeCardRegistry())
        // The feature.
        let feature = AirPodsFeature(context: context, scanner: scanner, pairing: pairing, now: { Date() })
        // Start.
        try await feature.start()
        // No radio use.
        #expect(!scanner.isScanning)
        // Stop.
        await feature.stop()
    }
}
