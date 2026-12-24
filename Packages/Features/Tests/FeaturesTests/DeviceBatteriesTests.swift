// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the reader double and the parser.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import DeviceBatteries

/// Device Batteries: registry parsing, alert rules, and the feature's popups.
@MainActor
struct DeviceBatteriesTests {
    /// A mouse at a level.
    static func mouse(_ percent: Int) -> DeviceBattery {
        // A made-up Magic Mouse.
        DeviceBattery(id: "mouse-1", name: "Magic Mouse", percent: percent, kind: .mouse)
    }

    /// Registry properties become batteries; entries without a level are skipped.
    @Test func parsesRegistryProperties() {
        // A keyboard entry, as the registry reports it.
        let keyboard: [String: Any] = [
            "Product": "Magic Keyboard", "BatteryPercent": NSNumber(value: 64), "SerialNumber": "TESTSERIAL1",
        ]
        // Parsed.
        let parsed = DeviceBattery.parse(keyboard, registryID: 5)
        // Named, keyed by serial, a keyboard.
        #expect(parsed == DeviceBattery(id: "TESTSERIAL1", name: "Magic Keyboard", percent: 64, kind: .keyboard))
        // A trackpad without a serial is keyed by its registry entry.
        let trackpad = DeviceBattery.parse(["Product": "Magic Trackpad", "BatteryPercent": 101], registryID: 9)
        // Clamped to 100, keyed by entry.
        #expect(trackpad?.id == "registry-9" && trackpad?.percent == 100 && trackpad?.kind == .trackpad)
        // The built-in keyboard has no level.
        #expect(DeviceBattery.parse(["Product": "Apple Internal Keyboard / Trackpad"], registryID: 1) == nil)
    }

    /// Low warns once per crossing (and on first sight); full only when reaching 100 from below.
    @Test func alertRules() {
        // A fresh memory.
        var alerts = BatteryAlerts()
        // First sight, already low: one warning.
        #expect(alerts.check([Self.mouse(15)], threshold: 20, low: true, full: true) == [.low(Self.mouse(15))])
        // Still low: quiet.
        #expect(alerts.check([Self.mouse(12)], threshold: 20, low: true, full: true).isEmpty)
        // Charging up: quiet until full.
        #expect(alerts.check([Self.mouse(90)], threshold: 20, low: true, full: true).isEmpty)
        // Full.
        #expect(alerts.check([Self.mouse(100)], threshold: 20, low: true, full: true) == [.full(Self.mouse(100))])
        // Down again past the threshold: warns again.
        #expect(alerts.check([Self.mouse(20)], threshold: 20, low: true, full: true) == [.low(Self.mouse(20))])
        // Turned off: quiet.
        #expect(alerts.check([Self.mouse(100)], threshold: 20, low: false, full: false).isEmpty)
    }

    /// The feature reads on start and shows the warnings as popups.
    @Test func featureWarns() async throws {
        // A low mouse.
        let reader = MemoryBatteryReader([Self.mouse(10)])
        // Popups.
        let popups = PopupRecorder()
        // Home cards.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: DeviceBatteriesFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: popups.center(), homeCards: cards)
        // The feature.
        let feature = DeviceBatteriesFeature(context: context, reader: reader)
        // Start (reads once).
        try await feature.start()
        // Listed and warned.
        #expect(feature.model.batteries == [Self.mouse(10)])
        // The warning.
        #expect(popups.popups.map(\.title) == ["Magic Mouse battery low: 10%"])
        // The card is up.
        #expect(cards.cards.map(\.id) == ["deviceBatteries.card"])
        // Charged.
        await reader.set([Self.mouse(100)])
        // Read again.
        await feature.read()
        // Said.
        #expect(popups.popups.last?.title == "Magic Mouse is fully charged")
        // Stop.
        await feature.stop()
        // Nothing held.
        #expect(context.resources.isEmpty && cards.cards.isEmpty)
    }
}
