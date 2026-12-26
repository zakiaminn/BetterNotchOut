// AppKit provides windows that are never shown.
import AppKit
// CoreGraphics provides display IDs.
import CoreGraphics
// NotchKit provides keys and permissions.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws the tab.
import SwiftUI
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import Displays

/// Every display's controls, with displays held in memory: nothing on this Mac changes.
@MainActor
struct DisplaysTests {
    /// The Mac's own screen.
    nonisolated static let builtIn: CGDirectDisplayID = 1
    /// A monitor that answers.
    nonisolated static let monitor: CGDirectDisplayID = 2
    /// A monitor that doesn't.
    nonisolated static let silent: CGDirectDisplayID = 3

    /// Three displays in memory.
    struct Rig {
        /// macOS's own.
        let system = MemoryDisplayBrightness(levels: [DisplaysTests.builtIn: 0.5])
        /// The monitor that answers; it says it shows HDMI 1 with noise in the high byte.
        let monitors = MemoryMonitors([
            DisplaysTests.monitor: [
                .brightness: MonitorLevel(current: 25, maximum: 50), .contrast: MonitorLevel(current: 75, maximum: 100),
                .input: MonitorLevel(current: 0x0F11, maximum: 18), .colorPreset: MonitorLevel(current: 5, maximum: 11),
            ]
        ])
        /// The pictures.
        let gamma = MemoryGamma()
        /// The refresh rates.
        let modes = MemoryDisplayModes([
            DisplayModes(id: DisplaysTests.builtIn, isBuiltIn: true, rates: [60, 120], currentRate: 120),
            DisplayModes(id: DisplaysTests.monitor, isBuiltIn: false, rates: [60], currentRate: 60),
            DisplayModes(id: DisplaysTests.silent, isBuiltIn: false, rates: [60], currentRate: 60),
        ])

        /// All of it.
        var hardware: DisplayHardware {
            // In memory.
            DisplayHardware(system: system, monitors: monitors, gamma: gamma, modes: modes)
        }
    }

    /// Each display is read the way it answers.
    @Test func readsEachDisplay() async throws {
        // Three displays.
        let rig = Rig()
        // With names.
        let model = DisplaysModel(hardware: rig.hardware) { [Self.builtIn: "Mac", Self.monitor: "Wide"] }
        // Read.
        await model.load()
        // The Mac's.
        let mac = try #require(model.state(of: Self.builtIn))
        // By macOS.
        #expect(mac.method == .system && mac.brightness == 0.5 && mac.name == "Mac" && mac.contrast == nil)
        // The monitor.
        let wide = try #require(model.state(of: Self.monitor))
        // Over the cable.
        #expect(wide.method == .monitor && wide.brightness == 0.5 && wide.input == MonitorInput.hdmi1.rawValue)
        // Its white point.
        #expect(wide.colorPreset == ColorTemperature.k6500.rawValue && wide.contrast?.current == 75)
        // The silent one.
        let silent = try #require(model.state(of: Self.silent))
        // Bright, by its picture.
        #expect(silent.method == .software && silent.brightness == 1 && silent.pictureFactor == 1)
        // Nobody's picture changed by looking.
        #expect(await rig.gamma.factors.isEmpty)
    }

    /// Changes reach the right place in the right units.
    @Test func changesEachDisplay() async {
        // Three displays.
        let rig = Rig()
        // Services only for waiting.
        let harness = FeatureHarness(DisplaysFeature.id)
        // Read.
        let model = DisplaysModel(hardware: rig.hardware) { [:] }
        // All.
        await model.load()
        // A slider being dragged: only the last value has to arrive.
        for step in 0...10 { model.setBrightness(Double(step) / 10, of: Self.monitor) }
        // Shown at once.
        #expect(model.state(of: Self.monitor)?.brightness == 1)
        // In the monitor's own steps.
        #expect(
            await harness.eventually { await rig.monitors.settings[Self.monitor]?[.brightness]?.current == 50 })
        // The Mac's.
        model.setBrightness(0.25, of: Self.builtIn)
        // By macOS.
        #expect(await harness.eventually { await rig.system.levels[Self.builtIn] == 0.25 })
        // The silent one, all the way down.
        model.setBrightness(0, of: Self.silent)
        // Dark, but still readable.
        #expect(
            await harness.eventually {
                await rig.gamma.factors[Self.silent] == ["displays": DisplayState.softwareFloor]
            })
        // Extra dim on the Mac's.
        model.setDim(1, of: Self.builtIn)
        // Its picture.
        #expect(
            await harness.eventually { await rig.gamma.factors[Self.builtIn] == ["displays": DisplayState.dimFloor] })
        // Contrast, input and color.
        model.setContrast(0.5, of: Self.monitor)
        // To USB-C.
        model.setInput(.usbC, of: Self.monitor)
        // Cooler.
        model.setTemperature(.k9300, of: Self.monitor)
        // All three.
        #expect(
            await harness.eventually {
                // What the monitor has.
                let settings = await rig.monitors.settings[Self.monitor]
                // As asked.
                return settings?[.contrast]?.current == 50 && settings?[.input]?.current == 27
                    && settings?[.colorPreset]?.current == 8
            })
        // A silent monitor has no contrast to change.
        model.setContrast(0.1, of: Self.silent)
        // Nothing.
        #expect(model.state(of: Self.silent)?.contrast == nil)
        // Stopped: the pictures are back.
        await model.restore()
        // All of them.
        #expect(await rig.gamma.restored == ["displays"])
    }

    /// Steps land on macOS's grid.
    @Test func steps() {
        // Up and down from the middle.
        #expect(DisplaysModel.step(from: 0.5, up: true, fine: false) == 0.5625)
        // Down.
        #expect(DisplaysModel.step(from: 0.5, up: false, fine: false) == 0.4375)
        // From between two lines to the next one.
        #expect(DisplaysModel.step(from: 0.51, up: true, fine: false) == 0.5625)
        // Fine.
        #expect(DisplaysModel.step(from: 0.5, up: true, fine: true) == 0.515625)
        // The ends.
        #expect(
            DisplaysModel.step(from: 1, up: true, fine: false) == 1
                && DisplaysModel.step(from: 0, up: false, fine: false) == 0)
    }

    /// The keys change other makers' monitors only, only when wanted and allowed, and are never
    /// taken away from macOS.
    @Test func keysDriveExternals() async throws {
        // Three displays.
        let rig = Rig()
        // Not allowed yet.
        let permissions = TestPermissions()
        // Its center.
        let center = await permissions.center(knowing: [.inputMonitoring])
        // Fresh services.
        let harness = FeatureHarness(DisplaysFeature.id, permissions: center)
        // Keys from the test.
        let tap = EventTapCenter.detached()
        // The feature.
        let feature = DisplaysFeature(context: harness.context, hardware: rig.hardware, tapCenter: tap) { [:] }
        // Started: nobody was asked.
        try await feature.start()
        // Nothing known, nothing listened to.
        #expect(feature.model.displays == nil && harness.context.resources.count(of: .eventTap) == 0)
        // Wanted, but not allowed.
        harness.settings[DisplaysSettings.keysDriveExternals] = true
        // Still not.
        #expect(harness.context.resources.count(of: .eventTap) == 0)
        // Allowed.
        permissions.set(.inputMonitoring, granted: true)
        // Noticed.
        await center.refresh()
        // Listening.
        #expect(harness.context.resources.count(of: .eventTap) == 1)
        // Brighter.
        #expect(tap.deliver(SystemKeyPress(key: .brightnessUp).tapEvent) == .pass)
        // The monitor went up a step: 9 of 16 in 50 steps.
        #expect(
            await harness.eventually { await rig.monitors.settings[Self.monitor]?[.brightness]?.current == 28 })
        // The Mac's own is macOS's business.
        #expect(await rig.system.levels[Self.builtIn] == 0.5)
        // Other keys do nothing.
        tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent)
        // With a built-in screen, its overlay is enough.
        #expect(harness.said.isEmpty)
        // Taken back.
        permissions.set(.inputMonitoring, granted: false)
        // Noticed.
        await center.refresh()
        // Not listening.
        #expect(harness.context.resources.count(of: .eventTap) == 0)
        // Allowed again, but no longer wanted.
        harness.settings[DisplaysSettings.keysDriveExternals] = false
        // Granted.
        permissions.set(.inputMonitoring, granted: true)
        // Noticed.
        await center.refresh()
        // Still not.
        #expect(harness.context.resources.count(of: .eventTap) == 0)
        // Wanted again.
        harness.settings[DisplaysSettings.keysDriveExternals] = true
        // Listening.
        #expect(harness.context.resources.count(of: .eventTap) == 1)
        // Taken back once more.
        permissions.set(.inputMonitoring, granted: false)
        // Noticed.
        await center.refresh()
        // Not listening.
        #expect(harness.context.resources.count(of: .eventTap) == 0)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }

    /// With the lid closed nobody else shows a monitor's new brightness, so the island does, over a full-screen app too.
    @Test func keysShowTheLevelWithTheLidClosed() async throws {
        // Only the monitor is on.
        let hardware = DisplayHardware(
            system: MemoryDisplayBrightness(levels: [:]),
            monitors: MemoryMonitors([Self.monitor: [.brightness: MonitorLevel(current: 25, maximum: 50)]]),
            gamma: MemoryGamma(),
            modes: MemoryDisplayModes([
                DisplayModes(id: Self.monitor, isBuiltIn: false, rates: [60], currentRate: 60)
            ]))
        // Allowed to listen for keys.
        let permissions = TestPermissions(granted: [.inputMonitoring])
        // Services with that.
        let harness = FeatureHarness(
            DisplaysFeature.id, permissions: await permissions.center(knowing: [.inputMonitoring]))
        // Wanted.
        harness.settings[DisplaysSettings.keysDriveExternals] = true
        // Keys from the test.
        let tap = EventTapCenter.detached()
        // The feature.
        let feature = DisplaysFeature(context: harness.context, hardware: hardware, tapCenter: tap) { [:] }
        // Started.
        try await feature.start()
        // Brighter.
        #expect(tap.deliver(SystemKeyPress(key: .brightnessUp).tapEvent) == .pass)
        // Shown.
        #expect(await harness.eventually { harness.popups.popups.count == 1 })
        // One step up, and not kept back by a video.
        let popup = try #require(harness.popups.popups.first)
        // As the HUDs show it.
        #expect(popup.level == 0.5625 && popup.showsOverFullScreen)
        // Stopped.
        await feature.stop()
    }

    /// Commands change the refresh rate, the brightness and the extra dimming.
    @Test func offersCommands() async throws {
        // Three displays.
        let rig = Rig()
        // Fresh services.
        let harness = FeatureHarness(DisplaysFeature.id)
        // The feature.
        let feature = DisplaysFeature(context: harness.context, hardware: rig.hardware, tapCenter: .detached()) {
            // One name.
            [Self.builtIn: "Mac"]
        }
        // Started.
        try await feature.start()
        // Only the Mac's screen has a choice.
        #expect(
            await harness.commands.commands().map(\.title).suffix(2) == ["Mac: 120 Hz", "Mac: 60 Hz"])
        // 60 Hz.
        #expect(await harness.commands.run(id: "displays.rate.1.60.0"))
        // Taken.
        #expect(await harness.eventually { await rig.modes.displays().first?.currentRate == 60 })
        // Dimmed.
        await harness.commands.run(id: "displays.extraDim")
        // All three.
        #expect(await harness.eventually { await rig.gamma.factors.count == 3 })
        // Brighter.
        await harness.commands.run(id: "displays.brighter")
        // The Mac's too this time.
        #expect(await harness.eventually { await rig.system.levels[Self.builtIn] == 0.5625 })
        // Back.
        await harness.commands.run(id: "displays.extraDim")
        // None dimmed.
        #expect(await harness.eventually { feature.model.displays?.allSatisfy { $0.dim == 0 } == true })
        // Stopped.
        await feature.stop()
    }

    /// Every slider has its name beside it, and the sliders line up: in the narrowest panel, the usual one, and both
    /// with the largest letters.
    @Test(arguments: [440.0, 580], [IslandTextSize.standard, .extraLarge])
    func slidersHaveNames(width: Double, textSize: IslandTextSize) async throws {
        // The tab.
        let window = await Self.makeWindow(panelWidth: width, textSize: textSize)
        // Closed at the end.
        defer { window.close() }
        // What's in it.
        let tab = try #require(window.contentView)
        // Where each slider is, in the tab's own coordinates.
        let sliders = Self.all(in: tab) { ($0 as? NSView)?.subviews ?? [] }.compactMap { $0 as? NSSlider }
            // Without the views in between.
            .map { $0.convert($0.bounds, to: tab) }
        // As many as there are names.
        try #require(sliders.count == Self.sliderNames.count)
        // The letters the names are written in.
        let font = NSFont.systemFont(ofSize: (11 * textSize.scale).rounded())
        // The longest one's width.
        let longest = Self.sliderNames.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        // Each slider.
        for slider in sliders {
            // Starts where the others do.
            #expect(abs(slider.minX - sliders[0].minX) < 1)
            // Behind the tab's edge, the symbol and the longest name.
            #expect(slider.minX >= 12 + 16 + longest)
            // Long enough to use.
            #expect(slider.width >= DisplaysTab.shortestSlider)
        }
    }

    /// VoiceOver reads each name once: from the slider, not from the words beside it too.
    @Test func voiceOverReadsNamesOnce() async throws {
        // SwiftUI only says what's in a view while somebody asks; VoiceOver sets this too, here it's for this test.
        let setValue = NSSelectorFromString("accessibilitySetValue:forAttribute:")
        // On.
        _ = NSApplication.shared.perform(setValue, with: true as NSNumber, with: "AXEnhancedUserInterface")
        // And off again.
        defer { _ = NSApplication.shared.perform(setValue, with: false as NSNumber, with: "AXEnhancedUserInterface") }
        // The tab.
        let window = await Self.makeWindow(panelWidth: 440, textSize: .standard)
        // Closed at the end.
        defer { window.close() }
        /// What an element says about itself. SwiftUI's own elements only answer by name.
        /// - Parameters:
        ///   - element: The element.
        ///   - key: The question.
        func answer(_ element: Any, _ key: String) -> Any? {
            // Only elements that know the question.
            guard let element = element as? NSObject, element.responds(to: NSSelectorFromString(key)) else {
                return nil
            }
            // The answer.
            return element.value(forKey: key)
        }
        // Everything VoiceOver could read.
        let read = Self.all(in: try #require(window.contentView)) { element in
            // What's in it.
            answer(element, "accessibilityChildren") as? [Any] ?? []
        }.flatMap { element in
            // Its name, its text and its hint.
            ["accessibilityLabel", "accessibilityValue", "accessibilityHelp"].compactMap {
                answer(element, $0) as? String
            }
        }
        // Each name as often as there are sliders with it.
        #expect(read.filter(Self.sliderNames.contains) == Self.sliderNames)
    }

    /// The sliders' names are translated into every language the app has.
    @Test func sliderNamesAreTranslated() throws {
        // The languages, five folders up from here.
        let folder = (0..<5).reduce(URL(fileURLWithPath: #filePath)) { url, _ in url.deletingLastPathComponent() }
            // One file each.
            .appendingPathComponent("App/Languages")
        // All of them.
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            // Not the readme.
            .filter { $0.pathExtension == "json" }
        // There are some.
        #expect(!files.isEmpty)
        // Each language.
        for file in files {
            // As it's written.
            let language = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
            // Its texts.
            let texts = try #require(language?["texts"] as? [String: Any])
            // Each slider.
            for name in ["Brightness", "Extra dim", "Contrast"] {
                // With words in it.
                #expect((texts[name] as? String)?.isEmpty == false, "\(file.lastPathComponent): \(name)")
            }
        }
    }

    /// The names of all sliders from top to bottom: the Mac's screen, the monitor that answers, the one that doesn't.
    private static let sliderNames = [
        "Brightness", "Extra dim", "Brightness", "Extra dim", "Contrast", "Brightness", "Extra dim",
    ]

    /// The tab with three displays, in a window that never comes on screen.
    /// - Parameters:
    ///   - panelWidth: The open island's width.
    ///   - textSize: How large its letters are.
    private static func makeWindow(panelWidth: Double, textSize: IslandTextSize) async -> NSWindow {
        // Three displays.
        let model = DisplaysModel(hardware: Rig().hardware) { [:] }
        // Read.
        await model.load()
        // The panel's sides stay free.
        let size = CGSize(width: panelWidth - 2 * TabBarGeometry.sidePadding, height: 400)
        // Never shown.
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        // The test's to release.
        window.isReleasedWhenClosed = false
        // The tab.
        window.contentView = NSHostingView(
            rootView: DisplaysTab(model: model) { _, _ in }
                // With those letters.
                .environment(\.islandTheme, IslandTheme(textSize: textSize))
                // As large as in the panel.
                .frame(width: size.width, height: size.height))
        // In its place.
        window.contentView?.layoutSubtreeIfNeeded()
        // Ready.
        return window
    }

    /// Everything in a tree, from its root down.
    /// - Parameters:
    ///   - root: Where to start.
    ///   - children: What's directly below something.
    private static func all(in root: Any, children: (Any) -> [Any]) -> [Any] {
        // Itself, then each branch.
        [root] + children(root).flatMap { all(in: $0, children: children) }
    }
}
