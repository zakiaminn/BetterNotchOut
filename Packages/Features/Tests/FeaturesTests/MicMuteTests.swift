// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context.
import NotchKit
// SystemBridge provides the audio double.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import MicMute

/// Mic Mute: every input silenced, levels restored, new inputs follow, the icon lights up.
@MainActor
struct MicMuteTests {
    /// A built-in microphone with a mute switch.
    static let builtIn = AudioDevice(
        id: 20, uid: "mic.builtin", name: "MacBook Microphone", hasOutput: false, hasInput: true, transport: .builtIn)
    /// A USB microphone with only a level.
    static let usb = AudioDevice(
        id: 21, uid: "mic.usb", name: "USB Mic", hasOutput: false, hasInput: true, transport: .usb)
    /// Speakers, which must never be touched.
    static let speakers = AudioDevice(
        id: 10, uid: "speakers", name: "Speakers", hasOutput: true, hasInput: false, transport: .builtIn)

    /// Mutes both kinds of input, restores the USB level, and leaves outputs alone.
    @Test func mutesEveryInput() async throws {
        // Two inputs and the speakers.
        let audio = MemoryAudioHardware(
            devices: [Self.builtIn, Self.usb, Self.speakers], defaults: [.input: 20, .output: 10])
        // The built-in mic has a mute; the USB one only a level.
        audio.mutes = [.init(20, .input): false]
        // Levels.
        audio.volumes = [.init(20, .input): 0.7, .init(21, .input): 0.6, .init(10, .output): 0.5]
        // Popups.
        let popups = PopupRecorder()
        // The icons beside the notch.
        let status = StatusRegistry()
        // The context.
        let context = FeatureContext(
            featureID: MicMuteFeature.id,
            settings: SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            permissions: PermissionsCenter(), tabs: TabRegistry(), status: status, activities: popups.center())
        // The feature.
        let feature = MicMuteFeature(context: context, audio: audio)
        // Start.
        try await feature.start()
        // Not muted.
        #expect(!feature.model.isMuted && status.items.isEmpty)
        // Mute.
        feature.toggle()
        // The built-in mic is muted, the USB one at zero with its level saved.
        #expect(audio.isMuted(20, .input) == true && audio.volume(of: 21, .input) == 0)
        // Saved.
        #expect(context.settings[MicMuteSettings.savedVolumes] == ["mic.usb\t0.6"])
        // Lit, with the red icon and a popup.
        #expect(feature.model.isMuted && status.items.map(\.id) == [MicMuteFeature.statusID])
        // Said.
        #expect(popups.popups.last?.title == "Microphone muted")
        // A new microphone arrives while muted.
        let headset = AudioDevice(
            id: 22, uid: "mic.headset", name: "Headset", hasOutput: false, hasInput: true, transport: .bluetooth)
        // It has a mute switch.
        audio.mutes[.init(22, .input)] = false
        // Plugged in.
        audio.deviceList.append(headset)
        // Muted too.
        #expect(audio.isMuted(22, .input) == true && feature.model.isMuted)
        // Unmute.
        feature.toggle()
        // Everything back, the USB level restored and forgotten.
        #expect(audio.isMuted(20, .input) == false && audio.isMuted(22, .input) == false)
        // Restored.
        #expect(audio.volume(of: 21, .input) == 0.6 && context.settings[MicMuteSettings.savedVolumes].isEmpty)
        // The speakers were never written.
        #expect(!audio.writes.contains { $0.contains("output") })
        // The icon is gone.
        #expect(!feature.model.isMuted && status.items.isEmpty)
        // Stop.
        await feature.stop()
        // Nothing held, nothing observed.
        #expect(context.resources.isEmpty && audio.observerCount == 0)
    }

    /// Muting done elsewhere shows on the button.
    @Test func followsOutsideChanges() async throws {
        // One input with a mute.
        let audio = MemoryAudioHardware(devices: [Self.builtIn], defaults: [.input: 20])
        // Unmuted.
        audio.mutes = [.init(20, .input): false]
        // The context.
        let context = FeatureContext(
            featureID: MicMuteFeature.id,
            settings: SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = MicMuteFeature(context: context, audio: audio)
        // Start.
        try await feature.start()
        // Another app mutes it.
        audio.setMuted(true, 20, .input)
        // The button follows.
        #expect(feature.model.isMuted)
        // Stop.
        await feature.stop()
    }
}
