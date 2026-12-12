// CoreGraphics provides display IDs.
import CoreGraphics
// Foundation provides the thermal state.
import Foundation
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import ExtraBrightness

/// Made-up screens that allow what a test says.
@MainActor
final class MemoryBrightRange: BrightRange {
    /// The screens.
    var current: [BrightScreen]
    /// Whether the brightness is being asked for.
    private(set) var isHeld = false

    /// Creates the screens.
    /// - Parameter screens: The screens.
    init(_ screens: [BrightScreen]) {
        // Kept.
        current = screens
    }

    /// The screens.
    func screens() -> [BrightScreen] {
        // As given.
        current
    }

    /// Remembers it.
    func hold() {
        // Asked.
        isHeld = true
    }

    /// Remembers it.
    func release() {
        // Not any more.
        isHeld = false
    }
}

/// How hot a made-up Mac is.
@MainActor
final class Heat {
    /// Cool, until a test says otherwise.
    var state = ProcessInfo.ThermalState.nominal
}

/// Extra brightness: as far as the screen allows, and off when it gets hot or the battery runs low.
@MainActor
struct ExtraBrightnessTests {
    /// The picture is never brightened past what the screen shows.
    @Test func staysWithinHeadroom() {
        // Nothing allowed yet.
        #expect(ExtraBrightnessFeature.factor(headroom: 1, strength: 1) == 1)
        // All of a little.
        #expect(ExtraBrightnessFeature.factor(headroom: 1.4, strength: 1) == 1.4)
        // Half of a lot: half of the most.
        #expect(abs(ExtraBrightnessFeature.factor(headroom: 5, strength: 0.5) - 1.3) < 0.001)
        // Odd values.
        #expect(ExtraBrightnessFeature.factor(headroom: 0, strength: 7) == 1)
    }

    /// It follows the screen while it's on, and stops on heat, a low battery or a missing charger.
    @Test func stopsWhenItShould() async throws {
        // One bright screen.
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: 2)])
        // Pictures in memory.
        let gamma = MemoryGamma()
        // Plugged in.
        let power = MemoryPowerSource(BatteryDetails(percent: 80, isPluggedIn: true))
        // Cool.
        let heat = Heat()
        // Fresh services.
        let harness = FeatureHarness(ExtraBrightnessFeature.id)
        // All of it.
        harness.settings[ExtraBrightnessSettings.strength] = 1
        // The feature.
        let feature = ExtraBrightnessFeature(
            context: harness.context, range: range, gamma: gamma, power: power, heat: { heat.state })
        // Started: nothing is brighter.
        try await feature.start()
        // Nor ticking.
        #expect(!range.isHeld && harness.context.resources.count(of: .timer) == 0)
        // On.
        await harness.commands.run(id: "extraBrightness.toggle")
        // Brighter.
        #expect(await harness.eventually { await gamma.factors[1] == ["extraBrightness": 1.6] })
        // Asked for.
        #expect(feature.model.isOn && range.isHeld && harness.context.resources.count(of: .timer) == 1)
        // With the charger there's nothing to warn about.
        #expect(harness.said.isEmpty)
        // macOS allows less.
        range.current = [BrightScreen(id: 1, headroom: 1.25)]
        // Looked.
        await feature.tick()
        // Less.
        #expect(await gamma.factors[1] == ["extraBrightness": 1.25])
        // Hot.
        heat.state = .serious
        // Looked.
        await feature.tick()
        // Off, with the reason.
        #expect(!feature.model.isOn && !range.isHeld && harness.said.count == 1)
        // The picture is back.
        #expect(await harness.eventually { await gamma.restored == ["extraBrightness"] })
        // Cool again, on battery.
        heat.state = .fair
        // Unplugged.
        await power.set(BatteryDetails(percent: 50))
        // On: warned about the battery.
        feature.toggle()
        // Said.
        #expect(await harness.eventually { harness.said.count == 2 && feature.model.isOn })
        // Nearly empty.
        await power.set(BatteryDetails(percent: 20))
        // Looked.
        await feature.tick()
        // Off.
        #expect(!feature.model.isOn && harness.said.count == 3)
        // Only with the charger.
        harness.settings[ExtraBrightnessSettings.needsCharger] = true
        // Full, but unplugged.
        await power.set(BatteryDetails(percent: 100))
        // On.
        feature.toggle()
        // And off again.
        #expect(await harness.eventually { !feature.model.isOn && harness.said.count == 4 })
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }

    /// A Mac without such a screen says so.
    @Test func saysWhenNothingCanGoBrighter() async throws {
        // Fresh services.
        let harness = FeatureHarness(ExtraBrightnessFeature.id)
        // No screens.
        let feature = ExtraBrightnessFeature(
            context: harness.context, range: MemoryBrightRange([]), gamma: MemoryGamma(),
            power: MemoryPowerSource(nil), heat: { .nominal })
        // Started.
        try await feature.start()
        // On.
        feature.toggle()
        // Not really.
        #expect(!feature.model.isOn && harness.said == ["No display here can go brighter"])
        // Stopped.
        await feature.stop()
    }
}
