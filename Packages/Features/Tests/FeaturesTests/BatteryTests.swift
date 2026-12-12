// AppKit provides the menu bar picture.
import AppKit
// SwiftUI provides the glow's colors.
import SwiftUI
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import Battery

/// Remembers the colors it was asked for.
@MainActor
final class MemoryGlow: ScreenGlowing {
    /// The colors, in order.
    private(set) var colors: [Color] = []

    /// Remembers a glow.
    /// - Parameter color: The color.
    func glow(_ color: Color) {
        // Kept.
        colors.append(color)
    }

    /// Nothing to end.
    func cancel() {}
}

/// Battery details, alerts and the menu bar battery.
@MainActor
struct BatteryTests {
    /// Everything on.
    static let options = BatteryAlertOptions(low: 20, charged: 80, plugged: true)

    /// Each alert comes once, at the right moment.
    @Test func alertsOnce() {
        // Nothing known.
        var rules = BatteryRules()
        /// Checks a reading.
        /// - Parameters:
        ///   - percent: The level.
        ///   - plugged: Whether the charger is in.
        func check(_ percent: Int, plugged: Bool) -> [BatteryAlert] {
            // With everything on.
            rules.check(BatteryDetails(percent: percent, isPluggedIn: plugged), options: Self.options)
        }
        // The first reading has nothing to compare with.
        #expect(check(21, plugged: false).isEmpty)
        // Low.
        #expect(check(20, plugged: false) == [.low(BatteryDetails(percent: 20))])
        // Said already.
        #expect(check(15, plugged: false).isEmpty)
        // Plugged in.
        #expect(check(15, plugged: true) == [.pluggedIn(BatteryDetails(percent: 15, isPluggedIn: true))])
        // Unplugged while still low: both, the warning first.
        #expect(
            check(16, plugged: false) == [.low(BatteryDetails(percent: 16)), .unplugged(BatteryDetails(percent: 16))])
        // Charging.
        _ = check(79, plugged: true)
        // Charged.
        #expect(check(81, plugged: true) == [.charged(BatteryDetails(percent: 81, isPluggedIn: true))])
        // Once.
        #expect(check(82, plugged: true).isEmpty)
        // Low right at the start is said.
        var fresh = BatteryRules()
        // At the first look.
        let first = fresh.check(BatteryDetails(percent: 5), options: Self.options)
        // Warned.
        #expect(first == [.low(BatteryDetails(percent: 5))])
        // Nothing with everything off.
        var quiet = BatteryRules()
        // Off.
        let off = BatteryAlertOptions(low: nil, charged: nil, plugged: false)
        // Low.
        let one = quiet.check(BatteryDetails(percent: 5), options: off)
        // Charged and plugged in.
        let two = quiet.check(BatteryDetails(percent: 100, isPluggedIn: true), options: off)
        // Silence.
        #expect(one.isEmpty && two.isEmpty)
    }

    /// An app is named after five busy minutes, once, and not for a short burst.
    @Test func findsBusyApps() {
        // Nobody known.
        var watch = DrainWatch()
        // Seconds used by the steady and the bursty one.
        var (steady, bursty) = (0.0, 0.0)
        // Who was named, by look.
        var named: [Int: [String]] = [:]
        // Ten minutes.
        for look in 0..<10 {
            // Every process.
            let samples = [
                ProcessSample(id: 1, started: 1, name: "Steady", path: "", cpuSeconds: steady, joules: 0, memory: 0),
                ProcessSample(id: 2, started: 1, name: "Bursty", path: "", cpuSeconds: bursty, joules: 0, memory: 0),
                // A new process every time, with the same number.
                ProcessSample(
                    id: 3, started: UInt64(look), name: "New", path: "", cpuSeconds: Double(look) * 60, joules: 0,
                    memory: 0),
            ]
            // Looked.
            named[look] = watch.check(samples, seconds: 60).map(\.name)
            // Always busy.
            steady += 57
            // Every third minute it rests.
            bursty += look % 3 == 2 ? 0 : 60
        }
        // Once, at the fifth busy look.
        #expect(named.filter { !$0.value.isEmpty } == [5: ["Steady"]])
    }

    /// The words for each state, with only what the Mac reports.
    @Test func describes() {
        // Filling up.
        let charging = BatteryDetails(percent: 40, isPluggedIn: true, isCharging: true, minutesLeft: 65)
        // With the time.
        #expect(BatteryText.time(charging)?.contains("until full") == true)
        // On its own.
        let running = BatteryDetails(percent: 90, minutesLeft: 125, cycles: 200, capacity: 5000, designCapacity: 6000)
        // With the time.
        #expect(BatteryText.time(running)?.contains("left") == true)
        // Cycles, health and capacity.
        #expect(BatteryText.rows(running).count == 3)
        // Held by a limit: no time, no details.
        let held = BatteryDetails(percent: 80, isPluggedIn: true)
        // Nothing made up.
        #expect(BatteryText.time(held) == nil && BatteryText.rows(held).isEmpty)
        // Said as it is.
        #expect(BatteryText.state(held) == "Plugged in, not charging")
    }

    /// The menu bar picture is colored like an iPhone's, and the menu lists every device.
    @Test func menuBar() {
        // On battery.
        #expect(BatteryIcon.tint(BatteryDetails(percent: 50), isLowPower: false) == .plain)
        // Saving.
        #expect(BatteryIcon.tint(BatteryDetails(percent: 50), isLowPower: true) == .lowPower)
        // Nearly empty wins.
        #expect(BatteryIcon.tint(BatteryDetails(percent: 20), isLowPower: true) == .low)
        // The charger wins.
        #expect(BatteryIcon.tint(BatteryDetails(percent: 5, isPluggedIn: true), isLowPower: true) == .charging)
        // The plain one takes the menu bar's color, the others keep theirs.
        #expect(BatteryIcon.image(percent: 50, tint: .plain).isTemplate)
        // Red.
        let red = BatteryIcon.image(percent: 10, tint: .low)
        // It draws.
        #expect(!red.isTemplate && red.tiffRepresentation != nil)
        // The Mac, a separator and a mouse.
        let lines = BatteryMenuBar.lines(
            battery: BatteryDetails(percent: 50),
            devices: [DeviceBattery(id: "1", name: "Mouse", percent: 30, kind: .mouse)])
        // In that order.
        #expect(lines.map { $0?.title } == ["This Mac: 50% – On battery", nil, "Mouse: 30%"])
        // A desktop Mac has only the mouse.
        #expect(BatteryMenuBar.lines(battery: nil, devices: []).isEmpty)
    }

    /// The feature follows macOS's announcements, glows only when asked, and looks for busy apps
    /// only on battery.
    @Test func followsChanges() async throws {
        // Plugged in.
        let power = MemoryPowerSource(BatteryDetails(percent: 50, isPluggedIn: true, isCharging: true))
        // Nobody busy.
        let stats = MemorySystemStats()
        // A glow that remembers.
        let glow = MemoryGlow()
        // Fresh services.
        let harness = FeatureHarness(BatteryFeature.id)
        // Look for busy apps.
        harness.settings[BatterySettings.alertsDrain] = true
        // The feature.
        let feature = BatteryFeature(
            context: harness.context, power: power, stats: stats, devices: MemoryBatteryReader(), glow: glow)
        // Started.
        try await feature.start()
        // Read, with nothing to say and no clock.
        #expect(feature.model.battery?.percent == 50 && harness.said.isEmpty)
        // None while plugged in.
        #expect(harness.context.resources.count(of: .timer) == 0)
        // Unplugged.
        await power.set(BatteryDetails(percent: 49, minutesLeft: 60))
        // Said with the time.
        #expect(await harness.eventually { harness.said.first?.hasPrefix("On battery, 49%") == true })
        // Now there's a clock.
        #expect(harness.context.resources.count(of: .timer) == 1)
        // No glow unless asked for.
        #expect(glow.colors.isEmpty)
        // Asked for.
        harness.settings[BatterySettings.glows] = true
        // Low.
        await power.set(BatteryDetails(percent: 20))
        // Said, in red.
        #expect(await harness.eventually { glow.colors == [.red] })
        // Plugged in.
        await power.set(BatteryDetails(percent: 20, isPluggedIn: true))
        // The clock stops.
        #expect(await harness.eventually { harness.context.resources.count(of: .timer) == 0 })
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }
}
