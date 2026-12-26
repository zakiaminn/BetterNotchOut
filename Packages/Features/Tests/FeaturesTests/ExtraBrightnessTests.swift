// AppKit provides a window that is never shown.
import AppKit
// CoreGraphics provides display IDs.
import CoreGraphics
// Foundation provides the thermal state.
import Foundation
// SwiftUI provides the view that holds the page's row.
import SwiftUI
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
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: 2, ceiling: 16)])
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
            context: harness.context, range: range, presets: MemoryDisplayPresets(), gamma: gamma, power: power,
            heat: { heat.state })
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
        range.current = [BrightScreen(id: 1, headroom: 1.25, ceiling: 16)]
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
            context: harness.context, range: MemoryBrightRange([]), presets: MemoryDisplayPresets(),
            gamma: MemoryGamma(), power: MemoryPowerSource(nil), heat: { .nominal })
        // Started.
        try await feature.start()
        // On.
        feature.toggle()
        // Not really.
        #expect(
            await harness.eventually {
                // Off again, and why.
                !feature.model.isOn && harness.said == ["No display here can go brighter"]
            })
        // Stopped.
        await feature.stop()
    }
}

/// Extra brightness on a screen that has none to give: it says so and goes off, instead of being on for nothing.
@MainActor
struct BrightnessLimitTests {
    /// The preset a MacBook Pro comes with.
    private static let xdr = DisplayPreset(name: "XDR (1600 nits)", whiteNits: 500, peakNits: 1600)
    /// The one that ends at plain white.
    private static let plain = DisplayPreset(name: "Plain (500 nits)", whiteNits: 500, peakNits: 500)
    /// A display in the plain one that has the other, too.
    private static let held = DisplayPresets(current: plain, brighter: xdr)
    /// A display as it comes.
    private static let free = DisplayPresets(current: xdr, brighter: xdr)

    /// Makes the feature with everything in memory, with the charger and cool. Its clock is so slow that only the
    /// test looks: on a busy Mac a test takes longer than two seconds, and a look by the clock would count, too.
    /// - Parameters:
    ///   - harness: Its services.
    ///   - range: The screens.
    ///   - presets: Their presets.
    ///   - gamma: The pictures.
    private func makeFeature(
        _ harness: FeatureHarness, _ range: MemoryBrightRange, _ presets: MemoryDisplayPresets, _ gamma: MemoryGamma
    ) -> ExtraBrightnessFeature {
        // Nothing here is real.
        ExtraBrightnessFeature(
            context: harness.context, range: range, presets: presets, gamma: gamma,
            power: MemoryPowerSource(BatteryDetails(percent: 100, isPluggedIn: true)), heat: { .nominal },
            interval: 3600)
    }

    /// What's in the way is told apart: another preset helps, nothing helps, or nothing is in the way.
    @Test func findsWhatIsInTheWay() {
        // The built-in screen, which macOS says could go to five times white.
        let screen = BrightScreen(id: 1, headroom: 5, ceiling: 5)
        // A monitor without presets.
        let monitor = BrightScreen(id: 2, headroom: 2, ceiling: 2)
        // As in issue 89: room while it's turned down, but none that its own slider doesn't reach.
        let blocked = ScreenFinding(screens: [screen], presets: [1: Self.held])
        // It doesn't count, and the other preset is named.
        #expect(blocked.screens.isEmpty && blocked.limit == .preset(current: Self.plain, brighter: Self.xdr))
        // A preset for the web: macOS doesn't even list the screen.
        #expect(ScreenFinding(screens: [], presets: [1: Self.held]).limit == blocked.limit)
        // The other preset.
        #expect(
            ScreenFinding(screens: [screen], presets: [1: Self.free]) == ScreenFinding(screens: [screen], presets: [:]))
        // Nothing in the way of the monitor, and the built-in screen is left alone.
        let mixed = ScreenFinding(screens: [screen, monitor], presets: [1: Self.held])
        // Only the monitor.
        #expect(mixed.screens == [monitor] && mixed.limit == nil)
        // No other preset helps.
        let hopeless = DisplayPresets(current: Self.plain, brighter: nil)
        // So it isn't named.
        #expect(ScreenFinding(screens: [screen], presets: [1: hopeless]).limit == .noDisplay)
        // Nothing there at all.
        #expect(ScreenFinding(screens: [], presets: [:]).limit == .noDisplay)
    }

    /// The presets are read once, and again only when a screen's ceiling moves or somebody insists.
    @Test func readsPresetsOnlyWhenNeeded() async {
        // One screen.
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: 1, ceiling: 16)])
        // Its preset.
        let presets = MemoryDisplayPresets([1: Self.free])
        // The survey.
        let survey = ScreenSurvey(range: range, reader: presets)
        // Twice.
        for _ in 0..<2 { #expect(await survey.look().limit == nil) }
        // Turned down: more room, the same ceiling.
        range.current = [BrightScreen(id: 1, headroom: 9, ceiling: 16)]
        // The new room is seen.
        #expect(await survey.look().screens == range.current)
        // Read once so far.
        #expect(await presets.looks == 1)
        // Another preset.
        await presets.set([1: Self.held])
        // Its ceiling.
        range.current = [BrightScreen(id: 1, headroom: 5, ceiling: 5)]
        // Seen.
        #expect(await survey.look().limit == .preset(current: Self.plain, brighter: Self.xdr))
        // Read again.
        #expect(await presets.looks == 2)
        // Insisted.
        _ = await survey.look(fresh: true)
        // Once more.
        #expect(await presets.looks == 3)
    }

    /// Issue 94: the page names the new preset although AppKit still tells the old one's ceiling, and it doesn't
    /// look while nobody can see it.
    @Test func pageFollowsThePreset() async {
        // The built-in screen in the plain preset.
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: 1, ceiling: 5)])
        // Its preset.
        let presets = MemoryDisplayPresets([1: Self.held])
        // Used by the page.
        let survey = ScreenSurvey(range: range, reader: presets)
        // The page.
        let watch = BrightnessLimitWatch(survey: survey)
        // The first look, before its window is there.
        await watch.look(isSeen: false)
        // The plain preset is in the way.
        #expect(watch.limit == .preset(current: Self.plain, brighter: Self.xdr))
        // The user chooses the other one. The ceiling stays as it was, as seen on a real screen.
        await presets.set([1: Self.free])
        // An ordinary look doesn't notice, which is why the page insists.
        #expect(await survey.look().limit == watch.limit)
        // Under other windows nothing is read.
        for _ in 0..<5 { await watch.look(isSeen: false) }
        // Only the first time.
        #expect(await presets.looks == 1)
        // In sight again.
        await watch.look(isSeen: true)
        // Nothing in the way any more.
        #expect(watch.limit == nil)
        // And back.
        await presets.set([1: Self.held])
        // Seen.
        await watch.look(isSeen: true)
        // In the way again.
        #expect(watch.limit == .preset(current: Self.plain, brighter: Self.xdr))
    }

    /// The row looks by itself as soon as it's there, and a window that isn't on the screen counts as unseen.
    @Test func rowLooksByItself() async {
        // Fresh services, for waiting.
        let harness = FeatureHarness(ExtraBrightnessFeature.id)
        // The plain preset.
        let presets = MemoryDisplayPresets([1: Self.held])
        // One screen.
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: 1, ceiling: 5)])
        // Asks for the window.
        let sight = WindowSight()
        // No view yet.
        #expect(!sight.isSeen)
        // A window that is never shown.
        let window = NSWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 400, height: 200), styleMask: [.titled],
            backing: .buffered, defer: false)
        // Ours to release.
        window.isReleasedWhenClosed = false
        // The row as on the page.
        let host = NSHostingView(
            rootView: BrightnessLimitRow(survey: ScreenSurvey(range: range, reader: presets), model: nil)
                // With a second pair of eyes for the test.
                .background(WindowSightView(sight: sight)))
        // In the window.
        window.contentView = host
        // It looks.
        #expect(
            await harness.eventually {
                // Laid out, as a window does it.
                host.layoutSubtreeIfNeeded()
                // Read.
                return await presets.looks > 0
            })
        // The window is found, and it isn't on the screen.
        #expect(sight.view?.window === window && !sight.isSeen)
        // Done with it.
        window.close()
    }

    /// Issue 89: with a preset that ends at white the button doesn't stay on, however bright the screen is set.
    @Test(arguments: [1.0, 5.0]) func namesThePreset(headroom: Double) async throws {
        // Fresh services.
        let harness = FeatureHarness(ExtraBrightnessFeature.id)
        // At full brightness, and turned down.
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: headroom, ceiling: 5)])
        // The plain preset.
        let presets = MemoryDisplayPresets([1: Self.held])
        // Pictures in memory.
        let gamma = MemoryGamma()
        // The feature.
        let feature = makeFeature(harness, range, presets, gamma)
        // Started.
        try await feature.start()
        // On.
        feature.toggle()
        // Off again, with the reason.
        #expect(await harness.eventually { !feature.model.isOn && harness.said == [PresetCard.title] })
        // On a card with a button.
        #expect(harness.popups.popups.first?.card != nil)
        // The card names both.
        #expect(
            PresetCard.detail(current: Self.plain, brighter: Self.xdr)
                == "“Plain (500 nits)” ends at 500 nits. Choose “XDR (1600 nits)” instead.")
        // The picture wasn't touched, and nothing is left running.
        #expect(await gamma.factors.isEmpty)
        // No dot, no clock.
        #expect(!range.isHeld && harness.context.resources.count(of: .timer) == 0)
        // The user chooses the other preset.
        await presets.set([1: Self.free])
        // Which has more room, also at full brightness.
        range.current = [BrightScreen(id: 1, headroom: 3.2, ceiling: 16)]
        // On.
        feature.toggle()
        // Now it's brighter.
        #expect(await harness.eventually { await gamma.factors[1]?["extraBrightness"] ?? 1 > 1.4 })
        // And stays on.
        #expect(feature.model.isOn && range.isHeld && harness.said.count == 1)
        // Back to the plain one while it's on.
        await presets.set([1: Self.held])
        // With its lower ceiling.
        range.current = [BrightScreen(id: 1, headroom: 5, ceiling: 5)]
        // Looked.
        await feature.tick()
        // Off, with the same reason.
        #expect(!feature.model.isOn && harness.said == [PresetCard.title, PresetCard.title])
        // The picture is back.
        #expect(await harness.eventually { await gamma.restored == ["extraBrightness", "extraBrightness"] })
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }

    /// macOS gives nothing and no preset explains it: after a few looks it goes off and says so.
    @Test func givesUpWhenNothingComes() async throws {
        // Fresh services.
        let harness = FeatureHarness(ExtraBrightnessFeature.id)
        // A screen at its limit.
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: 1, ceiling: 16)])
        // Pictures in memory.
        let gamma = MemoryGamma()
        // The feature.
        let feature = makeFeature(harness, range, MemoryDisplayPresets(), gamma)
        // Started.
        try await feature.start()
        // On.
        feature.toggle()
        // Asked for.
        #expect(await harness.eventually { range.isHeld })
        // Looks that don't count, as when the strength slider moves.
        for _ in 0..<20 { await feature.tick() }
        // All but the last one that counts.
        for _ in 1..<ExtraBrightnessFeature.patience { await feature.tick(isRegular: true) }
        // Still waiting.
        #expect(feature.model.isOn && harness.said.isEmpty)
        // Room for a moment.
        range.current = [BrightScreen(id: 1, headroom: 1.6, ceiling: 16)]
        // Seen.
        await feature.tick(isRegular: true)
        // Brighter.
        #expect(await gamma.factors[1]?["extraBrightness"] ?? 1 > 1.3)
        // Gone again.
        range.current = [BrightScreen(id: 1, headroom: 1, ceiling: 16)]
        // Counted from the start.
        for _ in 1..<ExtraBrightnessFeature.patience { await feature.tick(isRegular: true) }
        // Not brighter than the screen allows, but still asking.
        #expect(feature.model.isOn && !feature.model.wasRefused)
        // Behind the lock screen nothing can be told.
        harness.screenLock.receive(.saverStarted)
        // However often it looks.
        for _ in 0..<10 { await feature.tick(isRegular: true) }
        // Still on.
        #expect(feature.model.isOn)
        // Back.
        harness.screenLock.receive(.saverStopped)
        // From the start once more, to the end.
        for _ in 0..<ExtraBrightnessFeature.patience { await feature.tick(isRegular: true) }
        // Off, and why.
        #expect(!feature.model.isOn && harness.said == ["macOS allows no extra brightness right now"])
        // The page knows, too.
        #expect(feature.model.wasRefused)
        // Stopped.
        await feature.stop()
    }

    /// With the lid shut there's no such screen for a while; that's no reason to give up.
    @Test func waitsWhileTheLidIsShut() async throws {
        // Fresh services.
        let harness = FeatureHarness(ExtraBrightnessFeature.id)
        // One bright screen.
        let range = MemoryBrightRange([BrightScreen(id: 1, headroom: 3, ceiling: 16)])
        // Pictures in memory.
        let gamma = MemoryGamma()
        // The feature.
        let feature = makeFeature(harness, range, MemoryDisplayPresets([1: Self.free]), gamma)
        // Started.
        try await feature.start()
        // On.
        feature.toggle()
        // Brighter.
        #expect(await harness.eventually { await gamma.factors[1] != nil })
        // Shut.
        range.current = []
        // For a while.
        for _ in 0..<10 { await feature.tick(isRegular: true) }
        // Still wanted.
        #expect(feature.model.isOn && harness.said.isEmpty)
        // Stopped.
        await feature.stop()
    }

    /// The page says what's in the way.
    @Test func pageSaysWhy() {
        // The sentence for each case.
        let preset = BrightnessLimitNote.text(for: .preset(current: Self.plain, brighter: Self.xdr), wasRefused: false)
        // Both names and the way there.
        #expect(preset.contains(Self.plain.name) && preset.contains(Self.xdr.name) && preset.contains("500 nits"))
        // Nothing in the way, refused, and no display: three different sentences.
        let others = [
            BrightnessLimitNote.text(for: nil, wasRefused: false), BrightnessLimitNote.text(for: nil, wasRefused: true),
            BrightnessLimitNote.text(for: .noDisplay, wasRefused: false),
        ]
        // None is the same as another.
        #expect(Set(others + [preset]).count == 4)
        // What's known beats what happened the last time.
        #expect(BrightnessLimitNote.text(for: .noDisplay, wasRefused: true) == others[2])
        // The button's address.
        #expect(DisplaySettings.page != nil)
    }
}
