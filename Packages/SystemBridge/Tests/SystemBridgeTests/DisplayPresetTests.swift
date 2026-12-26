// Foundation provides UserDefaults and UUID.
import Foundation
// Swift Testing.
import Testing

// SystemBridge is under test.
@testable import SystemBridge

/// Which preset a display is in, and which one to choose for more brightness. Nothing is ever changed.
struct DisplayPresetTests {
    /// The preset a MacBook Pro comes with.
    private let xdr = DisplayPreset(name: "Apple XDR Display (P3-1600 nits)", whiteNits: 500, peakNits: 1600)
    /// The one that behaves like a display without XDR.
    private let plain = DisplayPreset(name: "Apple Display (P3-500 nits)", whiteNits: 500, peakNits: 500)
    /// The one for HDR video, which holds plain white at 100 nits.
    private let video = DisplayPreset(name: "HDR Video (P3-ST 2084)", whiteNits: 100, peakNits: 1000)
    /// The one for the web.
    private let web = DisplayPreset(name: "Internet & Web (sRGB)", whiteNits: 80, peakNits: 80)

    /// Only a preset that is brighter than plain white leaves room for more.
    @Test func roomAboveWhite() {
        // Three times as bright, ten times as bright.
        #expect(xdr.goesPastWhite && video.goesPastWhite)
        // Nothing above white.
        #expect(!plain.goesPastWhite && !web.goesPastWhite)
        // Rounding isn't room.
        #expect(!DisplayPreset(name: "", whiteNits: 500, peakNits: 510).goesPastWhite)
    }

    /// macOS's own numbers are read, and a preset without them doesn't count.
    @Test func readsTheNumbers() {
        // As macOS 26 writes them, among others.
        let details: [String: Any] = [
            "PresetMaxSDRLuminance": 500, "PresetMaxHDRLuminance": 1600.0, "PresetGammaAd": "2.2",
        ]
        // The same preset.
        #expect(DisplayPreset(name: xdr.name, details: details) == xdr)
        // One number is missing.
        #expect(DisplayPreset(name: "", details: ["PresetMaxSDRLuminance": 500]) == nil)
        // A number that can't be.
        #expect(DisplayPreset(name: "", details: ["PresetMaxSDRLuminance": 0, "PresetMaxHDRLuminance": 1]) == nil)
    }

    /// The preset to choose is the usual one, never the one for video while there's another.
    @Test func picksTheBrighterOne() {
        // All of them, video first.
        let all = [video, web, plain, xdr]
        // Apple's own choice.
        #expect(DisplayPresets(current: plain, usual: xdr, all: all).brighter == xdr)
        // Not known: the one where plain white is brightest, too.
        #expect(DisplayPresets(current: plain, usual: nil, all: all).brighter == xdr)
        // The usual one is no help.
        #expect(DisplayPresets(current: web, usual: plain, all: [web, plain, video]).brighter == video)
        // A display that never goes past white.
        #expect(DisplayPresets(current: web, usual: plain, all: [web, plain]).brighter == nil)
    }

    /// The bridge reports why it can't be used, and answers nothing then.
    @Test func killSwitch() async {
        // A private suite.
        let suite = "DisplayPresetTests.\(UUID().uuidString)"
        // Its defaults.
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        // Cleared afterwards.
        defer { defaults.removePersistentDomain(forName: suite) }
        // Switched off.
        DisplayPresetBridge.killSwitch.setEngaged(true, in: defaults)
        // The bridge.
        let bridge = DisplayPresetBridge(defaultsSuiteName: suite)
        // It says so.
        #expect(await bridge.availability() == .killed)
        // And stays away from macOS.
        #expect(await bridge.presets().isEmpty)
    }

    /// Reading this Mac's displays works, or is refused with a reason; it never ends the program.
    @Test func readsThisMac() async {
        // The real framework.
        let bridge = DisplayPresetBridge()
        // What it finds; a Mac without such a display has none.
        let presets = await bridge.presets()
        // Each one has a name and a brightness.
        #expect(presets.values.allSatisfy { !$0.current.name.isEmpty && $0.current.peakNits > 0 })
        // Nothing is found without the framework.
        if await !bridge.availability().isAvailable { #expect(presets.isEmpty) }
    }
}
