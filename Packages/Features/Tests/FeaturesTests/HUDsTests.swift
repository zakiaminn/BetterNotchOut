// CoreGraphics provides event flags.
import CoreGraphics
// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context, the tap and popups.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the motion system for a real island.
import NotchUI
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
    /// - Parameters:
    ///   - displayAvailability: What the display bridge reports.
    ///   - activities: Where popups go instead of the recorder.
    static func makeRig(
        displayAvailability: BridgeAvailability = .available, activities: ActivityCenter? = nil
    ) async throws -> Rig {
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
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: activities ?? popups.center())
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

    /// The keys that change a level.
    static let levelKeys: [SystemKeyPress.Key] = [
        .volumeUp, .volumeDown, .mute, .brightnessUp, .brightnessDown, .backlightUp, .backlightDown, .backlightToggle,
    ]

    /// A key is never swallowed with nothing to see: in full screen its level comes out on the island, and hidden for
    /// any other reason the island stays hidden and macOS gets the key.
    @Test(arguments: IslandHideReason.allCases) func hiddenIsland(_ reason: IslandHideReason) async throws {
        // A real island on a display without a notch, with no window.
        let island = IslandController(
            displayID: 1,
            layout: IslandLayout(
                geometry: NotchGeometry(
                    screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
                    notchRect: CGRect(x: 870, y: 1056, width: 180, height: 24), hasHardwareNotch: false)),
            settings: SettingsStore(defaults: MemoryDefaults()), motion: MotionSystem(readSystemReduceMotion: { true }),
            scheduler: TaskIslandScheduler(), input: SystemIslandInputMonitor())
        // Its timers end with the test.
        defer { island.tearDown() }
        // Popups go to it.
        let activities = ActivityCenter()
        // As the displays do it.
        activities.popupHandler = { island.showPopup($0) }
        // The feature.
        let rig = try await Self.makeRig(activities: activities)
        // Hidden.
        island.setHideReasons([reason])
        // Noted, as the displays do it.
        activities.islandReach.update([.init(frame: .zero, showsLevels: island.showsLevels, cardIslands: [])])
        // Every key.
        for key in Self.levelKeys {
            // Only full screen leaves it to the island; the release goes the same way.
            let expected: TapDecision = reason == .fullScreen ? .swallow : .pass
            // Pressed.
            #expect(rig.tap.deliver(SystemKeyPress(key: key).tapEvent) == expected, "\(key)")
            // Let go.
            #expect(rig.tap.deliver(SystemKeyPress(key: key, isDown: false).tapEvent) == expected, "\(key)")
            // The level is on the island, or nothing is.
            if reason == .fullScreen {
                // Handled on the main actor.
                await BreakRemindersTests.waitUntil { island.shownPopup?.level != nil }
                // Over the full-screen app.
                #expect(island.presentation == .popup && island.shownPopup?.level != nil, "\(key)")
                // Put away for the next key.
                island.dismissPopup()
                // Hidden again.
                #expect(island.presentation == .hidden && island.state == .hidden)
            }
        }
        // Whatever was passed on wasn't changed here as well.
        if reason != .fullScreen {
            // Time for anything that was started.
            try await Task.sleep(for: .milliseconds(20))
            // No volume, no brightness, no backlight, no popup.
            #expect(rig.audio.writes.isEmpty && island.popup == nil && rig.sound.plays == 0)
            // The display's level is macOS's business.
            #expect(await rig.brightness.brightness(of: 1) == 0.5)
            // So is the keyboard's.
            #expect(await rig.backlight.brightness(of: 7) == 0.5)
        }
        // Stop.
        await rig.feature.stop()
    }

    /// Caps Lock isn't a level, and macOS never lost the key: it stays off a full-screen app.
    @Test func onlyLevelsComeOverFullScreen() async throws {
        // The rig.
        let rig = try await Self.makeRig()
        // Caps Lock.
        rig.tap.deliver(TapEvent(type: .flagsChanged, keyCode: HUDsFeature.capsLockKeyCode, flags: .maskAlphaShift))
        // Said.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 1 }
        // The volume.
        rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent)
        // Shown.
        await BreakRemindersTests.waitUntil { rig.popups.popups.count == 2 }
        // Only the second.
        #expect(rig.popups.popups.map(\.showsOverFullScreen) == [false, true])
        // Stop.
        await rig.feature.stop()
    }

    /// The release of a key goes where its press went, even when the island was hidden or came back in between.
    @Test func releasesFollowTheirPress() async throws {
        // The rig, with an island on screen.
        let rig = try await Self.makeRig()
        // Pressed: ours.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent) == .swallow)
        // The user hides the island.
        rig.context.islandReach.update([.init(frame: .zero, showsLevels: false, cardIslands: [])])
        // Let go: ours too.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp, isDown: false).tapEvent) == .swallow)
        // Pressed again: macOS's.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent) == .pass)
        // The island is back.
        rig.context.islandReach.update([.init(frame: .zero, showsLevels: true, cardIslands: [1])])
        // Let go: macOS's too.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp, isDown: false).tapEvent) == .pass)
        // Held down while the island goes.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp).tapEvent) == .swallow)
        // Gone.
        rig.context.islandReach.update([.init(frame: .zero, showsLevels: false, cardIslands: [])])
        // From here on macOS repeats it.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp, isRepeat: true).tapEvent) == .pass)
        // And hears that it was let go.
        #expect(rig.tap.deliver(SystemKeyPress(key: .volumeUp, isDown: false).tapEvent) == .pass)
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
