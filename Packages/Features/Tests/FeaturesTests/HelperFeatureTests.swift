// Foundation provides notifications.
import Foundation
// NotchKit provides the helper's controller.
import NotchKit
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The features under test.
@testable import ChargeLimit
@testable import Fans
@testable import LidAwake
@testable import LowPower

/// Mice and keyboards that only remember.
@MainActor
final class MemoryInputs: BluetoothInputs {
    /// The connected ones.
    var connected = ["mouse-1", "keyboard-1"]
    /// How often Bluetooth was asked for.
    private(set) var questions = 0

    /// Counts the question.
    func prepare() {
        // Once more.
        questions += 1
    }

    /// Disconnects all.
    func disconnectAll() -> [String] {
        // Nothing left afterwards.
        defer { connected = [] }
        // What was.
        return connected
    }

    /// Connects some again.
    /// - Parameter addresses: Their addresses.
    func reconnect(_ addresses: [String]) {
        // Back.
        connected += addresses
    }
}

/// Low Power Mode and the lid: switched through the helper, and only there.
@MainActor
struct LowPowerAndLidTests {
    /// The button asks the helper for the other way round, and says when that isn't possible.
    @Test func lowPower() async throws {
        // A Mac that isn't saving energy.
        let mac = LowPowerState(isOn: false)
        // A helper in memory.
        let helper = MemoryHelper()
        // Fresh services.
        let harness = FeatureHarness(LowPowerFeature.id)
        // Looks at the made-up state.
        let feature = LowPowerFeature(context: harness.context, helper: HelperController(helper: helper)) { mac.isOn }
        // Started.
        try await feature.start()
        // The button.
        #expect(harness.buttons.buttons.map(\.id) == ["lowPower"])
        // On.
        #expect(await harness.commands.run(id: "lowPower.toggle"))
        // Asked for.
        #expect(await harness.eventually { await helper.commands == [.lowPowerMode(true)] })
        // Said.
        #expect(await harness.eventually { harness.said == ["Low Power Mode on"] })
        // macOS agrees.
        mac.isOn = true
        // Off, through the command.
        #expect(await harness.commands.run(id: "lowPower.toggle"))
        // Asked for.
        #expect(await harness.eventually { await helper.commands.last == .lowPowerMode(false) })
        // A helper that isn't there.
        await helper.fail(with: .notInstalled)
        // Once the last one is done.
        #expect(await harness.eventually { harness.said.count == 2 })
        // Again.
        #expect(await harness.commands.run(id: "lowPower.toggle"))
        // Said.
        #expect(await harness.eventually { harness.said.last == HelperController.text(for: .notInstalled) })
        // Stopped.
        await feature.stop()
        // Nothing left, and nothing more was sent.
        #expect(harness.context.resources.isEmpty && harness.buttons.buttons.isEmpty)
        // Two in all.
        #expect(await helper.commands.count == 2)
    }

    /// It stays awake until it's turned off, the battery runs low, the helper goes away or the
    /// feature stops.
    @Test func lid() async throws {
        // A helper in memory.
        let helper = MemoryHelper()
        // On battery.
        let power = MemoryPowerSource(BatteryDetails(percent: 60, isPluggedIn: false))
        // Open.
        let lid = MemoryLid()
        // Two of them.
        let inputs = MemoryInputs()
        // Fresh services.
        let harness = FeatureHarness(LidAwakeFeature.id)
        // With everything in memory.
        let feature = LidAwakeFeature(
            context: harness.context, helper: HelperController(helper: helper), power: power, lid: lid, inputs: inputs)
        // Started.
        try await feature.start()
        // Off, with nothing watched.
        #expect(!feature.state.isOn && harness.context.resources.count(of: .task) == 0)
        // Bluetooth asks right away.
        harness.settings[LidAwakeSettings.disconnectsInputs] = true
        // Once.
        #expect(inputs.questions == 1)
        // On.
        #expect(await harness.commands.run(id: "lidAwake.toggle"))
        // It is.
        #expect(await harness.eventually { feature.state.isOn })
        // Asked for, and shown beside the notch.
        #expect(await helper.commands == [.stayAwakeLidClosed(true)])
        // The icon.
        #expect(harness.status.items.map(\.id) == ["lidAwake.on"])
        // Closed.
        await lid.set(isClosed: true)
        // Quiet in the bag.
        #expect(await harness.eventually { inputs.connected.isEmpty })
        // Open.
        await lid.set(isClosed: false)
        // Back.
        #expect(await harness.eventually { inputs.connected.count == 2 })
        // Running out.
        await power.set(BatteryDetails(percent: 19, isPluggedIn: false))
        // Off.
        #expect(await harness.eventually { !feature.state.isOn })
        // Said, and nothing is watched any more.
        #expect(harness.said.last == "Battery low: your Mac can sleep again" && harness.status.items.isEmpty)
        // Plugged in.
        await power.set(BatteryDetails(percent: 19, isPluggedIn: true))
        // On again.
        #expect(await harness.commands.run(id: "lidAwake.toggle"))
        // It is.
        #expect(await harness.eventually { feature.state.isOn })
        // The helper crashes.
        await helper.lose()
        // Off.
        #expect(await harness.eventually { !feature.state.isOn })
        // On once more.
        #expect(await harness.commands.run(id: "lidAwake.toggle"))
        // It is.
        #expect(await harness.eventually { feature.state.isOn })
        // Switched off.
        await feature.stop()
        // The Mac sleeps as usual.
        #expect(await helper.commands.last == .stayAwakeLidClosed(false))
        // Nothing left.
        #expect(harness.context.resources.isEmpty && !feature.state.isOn)
    }

    /// Only mice, trackpads and keyboards count.
    @Test func inputClasses() {
        // Keyboard, pointer, both.
        #expect([0x10, 0x20, 0x30].allSatisfy { MacBluetoothInputs.isInput(major: 5, minor: $0) })
        // A game controller and a pair of headphones.
        #expect(!MacBluetoothInputs.isInput(major: 5, minor: 2) && !MacBluetoothInputs.isInput(major: 4, minor: 0x10))
    }
}

/// The charge limit: through macOS where that's enough, through the helper otherwise.
@MainActor
struct ChargeLimitTests {
    /// A charge limit with everything in memory.
    @MainActor
    struct Rig {
        /// The services.
        let harness = FeatureHarness(ChargeLimitFeature.id)
        /// The helper.
        let helper: MemoryHelper
        /// macOS's own limit.
        let system: MemorySystemChargeLimit
        /// The feature.
        let feature: ChargeLimitFeature

        /// Creates one that hasn't started.
        /// - Parameters:
        ///   - installation: Whether the helper is there.
        ///   - isSystemSupported: Whether macOS has a limit.
        init(_ installation: HelperInstallation = .installed, isSystemSupported: Bool = false) {
            // In memory.
            helper = MemoryHelper(installation)
            // In memory.
            system = MemorySystemChargeLimit(isSupported: isSystemSupported)
            // Without waiting for more changes.
            feature = ChargeLimitFeature(
                context: harness.context, power: MemoryPowerSource(BatteryDetails(percent: 60, isPluggedIn: true)),
                system: system, helper: HelperController(helper: helper), settling: .milliseconds(1))
        }
    }

    /// What the user wants becomes a plan, kept by macOS only when it can do exactly that.
    @Test func plans() {
        // Plain.
        let plain = ChargeWish(percent: 80)
        // Hardly drifting.
        #expect(plain.plan == ChargePlan(stopAt: 80, resumeAt: 78, discharges: false))
        // Drifting and running down.
        let sailing = ChargeWish(percent: 70, gap: 20, discharges: true)
        // Down to half.
        #expect(sailing.plan == ChargePlan(stopAt: 70, resumeAt: 50, discharges: true))
        // Every choice there is makes a plan the helper takes.
        for percent in stride(
            from: ChargeLimitSettings.range.lowerBound, through: ChargeLimitSettings.range.upperBound, by: 5)
        {
            // Every drift.
            for gap in stride(
                from: ChargeLimitSettings.gaps.lowerBound, through: ChargeLimitSettings.gaps.upperBound, by: 5)
            {
                // Valid.
                #expect(ChargeWish(percent: Int(percent), gap: Int(gap)).plan.isValid)
            }
        }
        // macOS can do the plain one.
        #expect(plain.keeper(isSystemSupported: true) == .system)
        // On a Mac without one, the helper.
        #expect(plain.keeper(isSystemSupported: false) == .helper)
        // Below 80 %, drifting or running down: always the helper.
        #expect(ChargeWish(percent: 75).keeper(isSystemSupported: true) == .helper)
        // Drifting.
        #expect(ChargeWish(percent: 80, gap: 10).keeper(isSystemSupported: true) == .helper)
        // Running down.
        #expect(ChargeWish(percent: 80, discharges: true).keeper(isSystemSupported: true) == .helper)
    }

    /// What the battery is doing, in words.
    @Test func words() {
        // Plugged in at 60 %.
        let low = BatteryDetails(percent: 60, isPluggedIn: true)
        // Unplugged, or so it seems.
        let unplugged = BatteryDetails(percent: 90, isPluggedIn: false)
        // Up to 80 %.
        let wish = ChargeWish(percent: 80)
        // No limit.
        #expect(ChargeLimitModel.text(wish: nil, battery: low, state: nil) == "No limit")
        // On the way.
        #expect(ChargeLimitModel.text(wish: wish, battery: low, state: .charging) == "Charging to 80%")
        // Drifting below the limit.
        #expect(ChargeLimitModel.text(wish: wish, battery: low, state: .holding) == "Holding")
        // The charger is cut, so macOS thinks it's unplugged.
        #expect(ChargeLimitModel.text(wish: wish, battery: unplugged, state: .discharging) == "Running down to 80%")
        // Really unplugged.
        #expect(ChargeLimitModel.text(wish: wish, battery: unplugged, state: .holding) == "On battery")
        // Once to the top.
        #expect(ChargeLimitModel.text(wish: wish, battery: low, state: .toppingUp) == "Charging to 100% once")
    }

    /// The limit is set, changed, topped up and taken back through the helper.
    @Test func throughTheHelper() async throws {
        // Without macOS's own.
        let rig = Rig()
        // Started.
        try await rig.feature.start()
        // Nothing happens unasked.
        #expect(await rig.helper.commands.isEmpty)
        // Limited.
        #expect(await rig.harness.commands.run(id: "chargeLimit.toggle"))
        // To 80 %.
        #expect(await rig.harness.eventually { await rig.helper.commands == [.limitCharge(ChargeWish().plan)] })
        // A moving slider.
        for percent in [75.0, 70, 65] { rig.harness.settings[ChargeLimitSettings.percent] = percent }
        // Where it stopped.
        #expect(
            await rig.harness.eventually {
                await rig.helper.commands.last == .limitCharge(ChargeWish(percent: 65).plan)
            })
        // Once it's remembered.
        #expect(await rig.harness.eventually { rig.harness.settings[ChargeLimitSettings.keeper] == "helper" })
        // Before a trip.
        #expect(await rig.harness.commands.run(id: "chargeLimit.full"))
        // Asked for.
        #expect(await rig.harness.eventually { await rig.helper.commands.last == .chargeFully })
        // Not any more.
        rig.harness.settings[ChargeLimitSettings.isOn] = false
        // As macOS wants it.
        #expect(await rig.harness.eventually { await rig.helper.commands.last == .chargeNormally })
        // Forgotten.
        #expect(await rig.harness.eventually { rig.harness.settings[ChargeLimitSettings.keeper].isEmpty })
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.harness.context.resources.isEmpty)
    }

    /// macOS's own limit is used where it's enough, and the two are never on together.
    @Test func throughMacOS() async throws {
        // With macOS's own.
        let rig = Rig(isSystemSupported: true)
        // Started.
        try await rig.feature.start()
        // Limited.
        rig.harness.settings[ChargeLimitSettings.isOn] = true
        // By macOS.
        #expect(await rig.harness.eventually { await rig.system.percent == 80 })
        // Remembered.
        #expect(await rig.harness.eventually { rig.harness.settings[ChargeLimitSettings.keeper] == "system" })
        // Once to the top.
        #expect(await rig.harness.commands.run(id: "chargeLimit.full"))
        // By macOS too.
        #expect(await rig.harness.eventually { await rig.system.fullCharges == 1 })
        // The helper wasn't needed.
        #expect(await rig.helper.commands.isEmpty)
        // Something only the helper can do.
        rig.harness.settings[ChargeLimitSettings.sails] = true
        // Asked for.
        #expect(await rig.harness.eventually { await rig.helper.commands.count == 1 })
        // macOS's is gone.
        #expect(await rig.system.percent == nil)
        // Plain again.
        rig.harness.settings[ChargeLimitSettings.sails] = false
        // Back to macOS.
        #expect(await rig.harness.eventually { await rig.system.percent == 80 })
        // The helper's is gone.
        #expect(await rig.helper.commands.last == .chargeNormally)
        // Switched off.
        await rig.feature.stop()
        // Gone.
        #expect(await rig.system.percent == nil)
    }

    /// Quitting leaves the limit, switching the feature off removes it.
    @Test func outlivesTheApp() async throws {
        // Without macOS's own.
        let rig = Rig()
        // Limited before it starts.
        rig.harness.settings[ChargeLimitSettings.isOn] = true
        // Started.
        try await rig.feature.start()
        // Made sure of.
        #expect(await rig.harness.eventually { rig.harness.settings[ChargeLimitSettings.keeper] == "helper" })
        // The app quits.
        rig.harness.context.isQuitting = true
        // Stopped.
        await rig.feature.stop()
        // Only the limit itself was ever sent.
        #expect(await rig.helper.commands == [.limitCharge(ChargeWish().plan)])
        // Switched off instead.
        rig.harness.context.isQuitting = false
        // Stopped.
        await rig.feature.stop()
        // Taken back.
        #expect(await rig.helper.commands.last == .chargeNormally)
    }

    /// Without the helper nothing is sent; installing it sends what was chosen meanwhile.
    @Test func waitsForTheHelper() async throws {
        // Not installed.
        let rig = Rig(.missing)
        // Started.
        try await rig.feature.start()
        // Limited.
        rig.harness.settings[ChargeLimitSettings.isOn] = true
        // It says what's missing.
        #expect(await rig.harness.eventually { rig.feature.model.problem == .notInstalled })
        // Nothing to take back.
        #expect(rig.feature.model.needsHelper && rig.harness.settings[ChargeLimitSettings.keeper].isEmpty)
        // Installed from the tab.
        await rig.feature.model.helper.install()
        // Sent.
        #expect(await rig.harness.eventually { await rig.helper.commands == [.limitCharge(ChargeWish().plan)] })
        // All fine.
        #expect(await rig.harness.eventually { rig.feature.model.problem == nil && !rig.feature.model.needsHelper })
        // Stopped.
        await rig.feature.stop()
    }
}

/// The fans: choices, curves and giving up safely.
@MainActor
struct FansTests {
    /// A MacBook Pro's fan.
    static let fan = FanReading(id: 0, speed: 1200, minimum: 1000, maximum: 5000)
    /// The other one.
    static let other = FanReading(id: 1, speed: 1200, minimum: 1000, maximum: 5000)

    /// A processor at a temperature.
    /// - Parameter celsius: The temperature.
    static func chip(_ celsius: Double) -> [TemperatureReading] {
        // One sensor is enough.
        [TemperatureReading(sensor: "PMU tdie1", celsius: celsius)]
    }

    /// Auto holds nothing, Manual a set speed, a curve follows the temperature.
    @Test func speeds() {
        // Auto.
        var choice = FanChoice()
        // The firmware's.
        #expect(choice.speed(of: Self.fan, celsius: 90, isHeld: true) == nil)
        // Half speed.
        choice.mode = .manual
        // Halfway between slowest and fastest.
        #expect(choice.speed(of: Self.fan, celsius: nil, isHeld: false) == 3000)
        // From 55 to 85 °C.
        choice.mode = .curve
        // Cool.
        #expect(choice.speed(of: Self.fan, celsius: 54, isHeld: false) == nil)
        // Just cooled down: not given back yet.
        #expect(choice.speed(of: Self.fan, celsius: 54, isHeld: true) == 1000)
        // Cool enough.
        #expect(choice.speed(of: Self.fan, celsius: 51, isHeld: true) == nil)
        // Halfway.
        #expect(choice.speed(of: Self.fan, celsius: 70, isHeld: true) == 3000)
        // Hot.
        #expect(choice.speed(of: Self.fan, celsius: 99, isHeld: true) == 5000)
        // No temperature: the firmware's.
        #expect(choice.speed(of: Self.fan, celsius: nil, isHeld: true) == nil)
    }

    /// A curve's ends push each other and stay in range, and choices survive being written down.
    @Test func curvesAndStorage() {
        // From 55 to 85 °C.
        var choice = FanChoice(mode: .curve)
        // Past the end.
        choice.start(at: 88)
        // Pushed, with room between them.
        #expect(choice.from == 85 && choice.to == 90)
        // Before the start.
        choice.end(at: 40)
        // Pushed.
        #expect(choice.from == 40 && choice.to == 45)
        // A private store.
        let harness = FeatureHarness(FansFeature.id)
        // Two fans.
        let choices = [0: choice, 1: FanChoice(mode: .manual, share: 0.25)]
        // Written.
        FanSettings.write(choices, to: harness.settings)
        // The same.
        #expect(FanSettings.read(harness.settings) == choices)
        // Nonsense is left out.
        harness.settings[FanSettings.choices] = [
            "0 curve 0.5 80 20", "x", "1 manual 7 50 80", "2 manual 1.0 50.0 80.0",
        ]
        // Only the last.
        #expect(FanSettings.read(harness.settings).keys.sorted() == [2])
    }

    /// Changes reach the helper, a curve follows the heat, and small steps aren't sent.
    @Test func steers() async throws {
        // A helper in memory.
        let helper = MemoryHelper()
        // Cool.
        let sensors = MemoryTemperatureSensors(Self.chip(40))
        // Fresh services.
        let harness = FeatureHarness(FansFeature.id)
        // Two fans.
        let feature = FansFeature(
            context: harness.context, reader: MemoryFans([Self.fan, Self.other]), sensors: sensors,
            helper: HelperController(helper: helper), settling: .milliseconds(1))
        // Started.
        try await feature.start()
        // Nothing happens unasked, and nothing runs.
        #expect(await helper.commands.isEmpty)
        // No clock.
        #expect(harness.context.resources.count(of: .timer) == 0)
        // Half speed.
        feature.choose(FanChoice(mode: .manual), for: 0)
        // Held.
        #expect(await harness.eventually { await helper.commands == [.holdFan(index: 0, speed: 3000)] })
        // The other one follows a curve.
        feature.choose(FanChoice(mode: .curve), for: 1)
        // The clock runs.
        #expect(harness.context.resources.count(of: .timer) == 1)
        // Warm.
        await sensors.set(Self.chip(70))
        // Held.
        #expect(
            await harness.eventually {
                // One look.
                await feature.steer()
                // At half speed.
                return feature.held[1] == 3000
            })
        // So far.
        let sent = await helper.commands.count
        // Hardly warmer.
        await sensors.set(Self.chip(70.5))
        // Looked.
        await feature.steer()
        // Not worth it.
        #expect(await helper.commands.count == sent)
        // Cool.
        await sensors.set(Self.chip(45))
        // Looked.
        await feature.steer()
        // Given back.
        #expect(await helper.commands.last == .releaseFan(index: 1))
        // All automatic.
        #expect(await harness.commands.run(id: "fans.automatic"))
        // The first one too.
        #expect(await harness.eventually { feature.held.isEmpty })
        // No clock.
        #expect(harness.context.resources.count(of: .timer) == 0)
        // As fast as they go.
        #expect(await harness.commands.run(id: "fans.full"))
        // Both.
        #expect(await harness.eventually { feature.held == [0: 5000, 1: 5000] })
        // Switched off.
        await feature.stop()
        // Both given back.
        #expect(await helper.commands.suffix(2) == [.releaseFan(index: 0), .releaseFan(index: 1)])
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }

    /// When the helper goes away or refuses, every fan is on Auto again, also after a restart.
    @Test func givesUp() async throws {
        // A helper in memory.
        let helper = MemoryHelper()
        // Fresh services.
        let harness = FeatureHarness(FansFeature.id)
        // Chosen before.
        FanSettings.write([0: FanChoice(mode: .manual)], to: harness.settings)
        // One fan.
        let feature = FansFeature(
            context: harness.context, reader: MemoryFans([Self.fan]), sensors: MemoryTemperatureSensors(),
            helper: HelperController(helper: helper), settling: .milliseconds(1))
        // Started.
        try await feature.start()
        // Taken up again.
        #expect(await harness.eventually { feature.held == [0: 3000] })
        // The helper crashes.
        await helper.lose()
        // Auto.
        #expect(await harness.eventually { !feature.model.isActive && feature.held.isEmpty })
        // Written down, with the speed for next time.
        #expect(FanSettings.read(harness.settings) == [0: FanChoice(mode: .automatic)])
        // Said.
        #expect(harness.said.count == 1)
        // The hardware refuses.
        await helper.fail(with: .refused)
        // Once more.
        feature.choose(FanChoice(mode: .manual), for: 0)
        // Auto.
        #expect(await harness.eventually { !feature.model.isActive && harness.said.count == 2 })
        // Stopped.
        await feature.stop()
    }
}
