// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the audio double.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import SoundOutput

/// Sound Output: lists outputs only, switches the default, follows changes made elsewhere.
@MainActor
struct SoundOutputTests {
    /// Switches outputs and follows the list.
    @Test func switchesOutputs() async throws {
        // Speakers, headphones and a microphone.
        let speakers = AudioDevice(
            id: 10, uid: "s", name: "Speakers", hasOutput: true, hasInput: false, transport: .builtIn)
        // Headphones.
        let headphones = AudioDevice(
            id: 12, uid: "h", name: "AirPods", hasOutput: true, hasInput: true, transport: .bluetooth)
        // A microphone.
        let mic = AudioDevice(id: 20, uid: "m", name: "Mic", hasOutput: false, hasInput: true, transport: .usb)
        // Speakers by default.
        let audio = MemoryAudioHardware(devices: [speakers, headphones, mic], defaults: [.output: 10])
        // Volumes.
        audio.volumes = [.init(10, .output): 0.5, .init(12, .output): 0.3]
        // The tabs.
        let tabs = TabRegistry()
        // The context.
        let context = FeatureContext(
            featureID: SoundOutputFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: tabs)
        // The feature.
        let feature = SoundOutputFeature(context: context, audio: audio)
        // Start.
        try await feature.start()
        // Outputs only, by name; the speakers are current at half.
        #expect(feature.model.outputs.map(\.name) == ["AirPods", "Speakers"] && feature.model.current == 10)
        // Their volume.
        #expect(feature.model.volume == 0.5 && feature.model.canSetVolume)
        // Pick the headphones.
        feature.select(12)
        // Switched, and the slider shows their volume.
        #expect(audio.defaultDevice(.output) == 12 && feature.model.current == 12 && feature.model.volume == 0.3)
        // Changed elsewhere.
        audio.setDefaultDevice(10, for: .output)
        // Followed.
        #expect(feature.model.current == 10)
        // The slider.
        feature.setVolume(0.8)
        // Set on the current output.
        #expect(audio.volume(of: 10, .output) == 0.8)
        // A device unplugged.
        audio.deviceList.removeAll { $0.id == 12 }
        // Gone from the list.
        #expect(feature.model.outputs.map(\.name) == ["Speakers"])
        // Stop.
        await feature.stop()
        // Nothing held, nothing observed.
        #expect(context.resources.isEmpty && audio.observerCount == 0)
    }
}
