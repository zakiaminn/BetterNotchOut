// CoreGraphics provides event flags.
import CoreGraphics
// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context, the tap and popups.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the hardware doubles.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import HUDs

/// Counts feedback sounds instead of playing them.
@MainActor
final class CountingSound: HUDSoundPlaying {
    /// How many times it played.
    var plays = 0
    /// Counts a play.
    func play() {
        // One more.
        plays += 1
    }
}

/// The HUDs: stepping like macOS, swallowing only what can be handled, popups, and sounds.
@MainActor
struct HUDsTests {
    /// Built-in speakers.
    static let speakers = AudioDevice(
        id: 10, uid: "speakers", name: "Speakers", hasOutput: true, hasInput: false, transport: .builtIn)
    /// A display whose speakers have a fixed volume.
    static let display = AudioDevice(
        id: 11, uid: "display", name: "Display", hasOutput: true, hasInput: false, transport: .display)

    /// Everything a feature test needs.
    struct Rig {
        /// The feature.
        let feature: HUDsFeature
        /// Its context.
        let context: FeatureContext
        /// A tap that never touches the real one.
        let tap: EventTapCenter
        /// The audio double.
        let audio: MemoryAudioHardware
        /// The display double.
        let brightness: MemoryDisplayBrightness
        /// The keyboard double.
        let backlight: MemoryKeyboardBacklight
        /// The Focus state.
        let focus: SystemFocus
        /// The sound counter.
        let sound: CountingSound
        /// The popups shown.
        let popups: PopupRecorder
    }

    /// Builds a started feature over doubles.
    /// - Parameter displayAvailability: What the display bridge reports.
    static func makeRig(displayAvailability: BridgeAvailability = .available) async throws -> Rig {
        // Speakers at half volume, unmuted, by default; the display's speakers are fixed.
        let audio = MemoryAudioHardware(devices: [speakers, display], defaults: [.output: 10])
        // Their volumes.
        audio.volumes = [.init(10, .output): 0.5, .init(11, .output): 1]
        // The speakers have a mute.
        audio.mutes = [.init(10, .output): false]
        // The display can't change.
        audio.fixedVolume = [11]
        // Display 1 at half brightness.
        let brightness = MemoryDisplayBrightness(levels: [1: 0.5], availability: displayAvailability)
        // Keyboard 7 at half.
        let backlight = MemoryKeyboardBacklight(levels: [7: 0.5])
        // Popups.
        let popups = PopupRecorder()
        // The context.
        let context = FeatureContext(
            featureID: HUDsFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: popups.center())
        // Sounds on, so they can be counted.
        context.settings[HUDSettings.sounds] = true
        // A detached tap.
        let tap = EventTapCenter.detached()
        // The Focus state.
        let focus = SystemFocus()
        // The sound counter.
        let sound = CountingSound()
        // The feature.
        let feature = HUDsFeature(
            context: context, tapCenter: tap, audio: audio, display: brightness, backlight: backlight, focus: focus,
            sound: sound, displayID: { 1 })
        // Start it.
        try await feature.start()
        // Ready.
        return Rig(
            feature: feature, context: context, tap: tap, audio: audio, brightness: brightness, backlight: backlight,
            focus: focus, sound: sound, popups: popups)
    }

    /// Steps snap to sixteenths, or sixty-fourths with Shift and Option, and stay in range.
    @Test func stepping() {
        // Up and down from the middle.
        #expect(HUDLevels.step(from: 0.5, up: true, fine: false) == 0.5625)
        // Down.
        #expect(HUDLevels.step(from: 0.5, up: false, fine: false) == 0.4375)
        // Off-grid levels snap to the next grid point.
        #expect(HUDLevels.step(from: 0.52, up: true, fine: false) == 0.5625)
        // Quarter steps.
        #expect(HUDLevels.step(from: 0.5, up: true, fine: true) == 0.515625)
        // Never past the ends.
        #expect(
            HUDLevels.step(from: 1, up: true, fine: false) == 1 && HUDLevels.step(from: 0, up: false, fine: false) == 0)
        // Muted shows the slashed speaker.
        #expect(HUDLevels.volumeSymbol(level: 0.8, muted: true) == "speaker.slash.fill")
    }

    /// Volume keys are swallowed and handled: a step, a popup in the level group, one sound per
    /// fresh press, mute, and louder unmuting.
    @Test func volumeKeys() async throws {
        // The rig.
        let rig = try await Self.makeRig()
        // Volume up is swallowed.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent) == .swallow)
        // Handled on the main actor.
        await BreakRemindersTests.waitUntil { rig.audio.volume(of: 10, .output) == 0.5625 }
        // One step up, shown with a level in the shared group.
        #expect(rig.audio.volume(of: 10, .output) == 0.5625 && rig.popups.popups.last?.level == 0.5625)
        // In the group, segmented.
        #expect(rig.popups.popups.last?.group == HUDLevels.group && rig.popups.popups.last?.steps == 16)
        // A held key repeats without another sound.
        rig.tap.deliver(SystemKeyPress(key: .volumeUp, isRepeat: true).tapEvent)
        // Handled.
        await BreakRemindersTests.waitUntil { rig.audio.volume(of: 10, .output) == 0.625 }
        // One sound so far.
        #expect(rig.sound.plays == 1)
        // Mute.
        rig.tap.deliver(SystemKeyPress(key: .mute).tapEvent)
        // Handled.
        await BreakRemindersTests.waitUntil { rig.audio.isMuted(10, .output) == true }
        // Shown dimmed and named.
        #expect(rig.popups.popups.last?.isDimmed == true && rig.popups.popups.last?.title == "Muted")
        // Louder unmutes.
        rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent)
        // Handled.
        await BreakRemindersTests.waitUntil { rig.audio.isMuted(10, .output) == false }
        // At the next step.
        #expect(rig.audio.volume(of: 10, .output) == 0.6875)
        // Releases do nothing.
        rig.tap.deliver(SystemKeyPress(key: .volumeUp, isDown: false).tapEvent)
        // Stop.
        await rig.feature.stop()
        // Nothing held, no observers left.
        #expect(rig.context.resources.isEmpty && rig.audio.observerCount == 0)
        // Keys reach macOS again.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent) == .pass)
    }

    /// Keys that can't be handled pass through to macOS: a fixed-volume output, a switched-off
    /// HUD, an unavailable brightness bridge.
    @Test func passesWhatItCantHandle() async throws {
        // Brightness unavailable.
        let rig = try await Self.makeRig(displayAvailability: .killed)
        // Brightness passes.
        #expect(rig.tap.deliver(SystemKeyPress(key: .brightnessUp).tapEvent) == .pass)
        // The display's fixed speakers become the default.
        rig.audio.setDefaultDevice(11, for: .output)
        // Volume passes, nothing written to the display.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent) == .pass)
        // Back to the speakers.
        rig.audio.setDefaultDevice(10, for: .output)
        // Swallowed again.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeDown).tapEvent) == .swallow)
        // Volume switched off in Settings.
        rig.context.settings[HUDSettings.volume] = false
        // Passes.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeDown).tapEvent) == .pass)
        // Let the one swallowed press finish.
        await BreakRemindersTests.waitUntil { rig.audio.volume(of: 10, .output) == 0.4375 }
        // Only the speakers were written: two default switches and that one press.
        #expect(rig.audio.writes == ["default output 11", "default output 10", "volume output 10 0.4375"])
        // Stop.
        await rig.feature.stop()
    }

    /// Brightness and the keyboard backlight step, and the backlight toggle remembers its level.
    @Test func brightnessAndBacklight() async throws {
        // The rig.
        let rig = try await Self.makeRig()
        // Brighter.
        #expect(rig.tap.deliver(SystemKeyPress(key: .brightnessUp).tapEvent) == .swallow)
        // Handled.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 1 }
        // One step up.
        #expect(await rig.brightness.brightness(of: 1) == 0.5625)
        // Backlight off.
        rig.tap.deliver(SystemKeyPress(key: .backlightToggle).tapEvent)
        // Handled.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 2 }
        // Off.
        #expect(await rig.backlight.brightness(of: 7) == 0)
        // Back on.
        rig.tap.deliver(SystemKeyPress(key: .backlightToggle).tapEvent)
        // Handled.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 3 }
        // Where it was.
        #expect(await rig.backlight.brightness(of: 7) == 0.5)
        // Stop.
        await rig.feature.stop()
    }

    /// Caps Lock shows a popup and is never swallowed; a Focus keeps the feedback sound quiet.
    @Test func capsLockAndFocus() async throws {
        // The rig.
        let rig = try await Self.makeRig()
        // Caps Lock turns on: passed through.
        let caps = TapEvent(type: .flagsChanged, keyCode: HUDsFeature.capsLockKeyCode, flags: .maskAlphaShift)
        // Never swallowed.
        #expect(rig.tap.deliver(caps) == .pass)
        // Shown.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 1 }
        // Named.
        #expect(rig.popups.popups.last?.title == "Caps Lock on")
        // The same key also arrives as a special key (number 4), which isn't one of ours: it goes on to macOS.
        let special = TapEvent(
            type: try #require(CGEventType(rawValue: TapEventMask.systemDefinedType)), subtype: 8, data1: 0x4_0A00)
        // Pressed.
        #expect(rig.tap.deliver(special) == .pass)
        // Caps Lock turns off.
        #expect(rig.tap.deliver(TapEvent(type: .flagsChanged, keyCode: HUDsFeature.capsLockKeyCode)) == .pass)
        // Shown.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 2 }
        // Named, and nothing came from the special key.
        #expect(rig.popups.popups.map(\.title) == ["Caps Lock on", "Caps Lock off"])
        // A Focus is on.
        rig.focus.isOn = true
        // Volume up.
        rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent)
        // Handled.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 3 }
        // No sound.
        #expect(rig.sound.plays == 0)
        // Stop.
        await rig.feature.stop()
    }
}
