// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import AppMixer

/// App Mixer: untouched apps are never tapped, changes follow devices, and everything goes on stop.
@MainActor
struct AppMixerTests {
    /// Speakers.
    static let speakers = AudioDevice(
        id: 10, uid: "speakers", name: "Speakers", hasOutput: true, hasInput: false, transport: .builtIn)
    /// Headphones.
    static let headphones = AudioDevice(
        id: 12, uid: "headphones", name: "Headphones", hasOutput: true, hasInput: false, transport: .usb)
    /// A music app, playing.
    static let music = AudioProcess(id: 1, pid: 101, bundleID: "com.example.music", isPlaying: true)
    /// A browser, playing.
    static let browser = AudioProcess(id: 2, pid: 102, bundleID: "com.example.browser", isPlaying: true)
    /// A chat app, quiet.
    static let chat = AudioProcess(id: 3, pid: 103, bundleID: "com.example.chat", isPlaying: false)

    /// The pieces of one test.
    struct Rig {
        /// The feature.
        let feature: AppMixerFeature
        /// Devices.
        let audio: MemoryAudioHardware
        /// Processes.
        let processes: MemoryProcessList
        /// Routes.
        let router: MemoryAudioRouter
        /// The context.
        let context: FeatureContext
    }

    /// Builds and starts a rig.
    /// - Parameter access: System Audio Recording.
    static func rig(access: AudioCaptureAccess = .granted) async throws -> Rig {
        // Two outputs, speakers by default.
        let audio = MemoryAudioHardware(devices: [speakers, headphones], defaults: [.output: 10])
        // Three apps.
        let processes = MemoryProcessList([music, browser, chat])
        // No real taps.
        let router = MemoryAudioRouter()
        // The context.
        let context = FeatureContext(
            featureID: AppMixerFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = AppMixerFeature(
            context: context, audio: audio, processes: processes, router: router,
            access: MemoryAudioCaptureAccess(access))
        // Start.
        try await feature.start()
        // Ready.
        return Rig(feature: feature, audio: audio, processes: processes, router: router, context: context)
    }

    /// Only changed apps get a route; neutral and reset remove it.
    @Test func touchesOnlyChangedApps() async throws {
        // Started.
        let rig = try await Self.rig()
        // Playing apps are listed; the quiet one isn't.
        #expect(rig.feature.model.apps.map(\.id) == ["com.example.browser", "com.example.music"])
        // Nothing tapped yet.
        #expect(rig.router.started.isEmpty)
        // Turn the music down.
        rig.feature.setMix(AudioMix(volume: 0.3), for: "com.example.music")
        // Only the music is routed, to the speakers.
        #expect(rig.router.running.map(\.process.pid) == [101] && rig.router.running.first?.outputUID == "speakers")
        // Add bass: the same route is updated, not restarted.
        rig.feature.setMix(AudioMix(volume: 0.3, bass: 6), for: "com.example.music")
        // One route, new mix.
        #expect(rig.router.started.count == 1 && rig.router.running.first?.mix == AudioMix(volume: 0.3, bass: 6))
        // Back to neutral by hand.
        rig.feature.setMix(.neutral, for: "com.example.music")
        // Untapped again.
        #expect(rig.router.running.isEmpty)
        // Change the browser, then reset it.
        rig.feature.setMix(AudioMix(treble: -4), for: "com.example.browser")
        // Routed.
        #expect(rig.router.running.count == 1)
        // Reset.
        rig.feature.reset("com.example.browser")
        // Gone.
        #expect(rig.router.running.isEmpty && rig.feature.routeCount == 0)
        // Stop.
        await rig.feature.stop()
    }

    /// Output choices and the system output are followed; ended apps lose their route.
    @Test func followsOutputs() async throws {
        // Started.
        let rig = try await Self.rig()
        // Send the browser to the headphones, untouched otherwise.
        rig.feature.setOutput("headphones", for: "com.example.browser")
        // Routed there.
        #expect(rig.router.running.map(\.outputUID) == ["headphones"])
        // Change the music, which follows the system.
        rig.feature.setMix(AudioMix(volume: 0.5), for: "com.example.music")
        // The system output moves to the headphones.
        rig.audio.setDefaultDevice(12, for: .output)
        // The music's route was restarted there; the browser's kept.
        #expect(Set(rig.router.running.map(\.outputUID)) == ["headphones"] && rig.router.running.count == 2)
        // The headphones are unplugged.
        rig.audio.deviceList.removeAll { $0.id == 12 }
        // The system falls back to the speakers.
        rig.audio.setDefaultDevice(10, for: .output)
        // The music follows to the speakers; the browser, changed only by its missing device, is untouched again.
        #expect(rig.router.running.map(\.process.pid) == [101] && rig.router.running.map(\.outputUID) == ["speakers"])
        // The headphones come back.
        rig.audio.deviceList.append(Self.headphones)
        // The browser's choice was remembered.
        #expect(Set(rig.router.running.map(\.process.pid)) == [101, 102])
        // The music app quits.
        rig.processes.list.removeAll { $0.pid == 101 }
        // Its route is gone; the browser plays to the headphones.
        #expect(rig.router.running.map(\.process.pid) == [102] && rig.router.running.map(\.outputUID) == ["headphones"])
        // Stop.
        await rig.feature.stop()
        // Every route stopped, every change forgotten, nothing observed.
        #expect(rig.router.running.isEmpty && rig.feature.model.mixes.isEmpty && rig.feature.model.outputs.isEmpty)
        // Nothing held.
        #expect(rig.context.resources.isEmpty && rig.processes.observerCount == 0 && rig.audio.observerCount == 0)
    }

    /// Without System Audio Recording nothing is tapped (it would silence the app).
    @Test func noTapsWithoutAccess() async throws {
        // Denied.
        let rig = try await Self.rig(access: .denied)
        // A change.
        rig.feature.setMix(AudioMix(volume: 0.2), for: "com.example.music")
        // Kept, but not applied.
        #expect(rig.feature.model.mixes.count == 1 && rig.router.started.isEmpty)
        // Stop.
        await rig.feature.stop()
    }

    /// A failed route leaves the app alone and says why.
    @Test func failuresAreShown() async throws {
        // Started.
        let rig = try await Self.rig()
        // Taps fail.
        rig.router.failure = .coreAudio(-50)
        // A change.
        rig.feature.setMix(AudioMix(volume: 0.2), for: "com.example.music")
        // Nothing running, a note on the row.
        #expect(rig.router.running.isEmpty && rig.feature.model.problems["com.example.music"] != nil)
        // Stop.
        await rig.feature.stop()
    }
}
