// AVFoundation provides PCM buffers and files.
import AVFoundation
// Foundation provides UUID and file URLs.
import Foundation
// NotchKit provides the feature context and the event tap.
import NotchKit
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import TypingSounds

/// Counts clicks instead of playing them.
@MainActor
final class RecordingClicker: KeyClicking {
    /// The volume set.
    var volume: Double = 0
    /// The preset set.
    var preset: KeySoundPreset = .tactile
    /// The file set.
    var customFile: URL?
    /// Every click, in order.
    private(set) var played: [KeyKind] = []
    /// How often it was torn down.
    private(set) var tearDowns = 0

    /// Records a click.
    /// - Parameter kind: The kind of key.
    func play(_ kind: KeyKind) {
        // Remember it.
        played.append(kind)
    }

    /// Records a teardown.
    func tearDown() {
        // Count it.
        tearDowns += 1
    }
}

/// The app in front, which a test changes.
@MainActor
final class FrontApp {
    /// Its bundle ID.
    var id: String?

    /// Starts with an app.
    /// - Parameter id: Its bundle ID.
    init(id: String?) {
        // Store it.
        self.id = id
    }
}

/// A secure-input switch the test flips.
@MainActor
final class FakeSecureInput: SecureInputChecking {
    /// Whether a password field has focus.
    var isSecureInputOn = false
}

/// An audio check the test flips.
@MainActor
final class FakeAudio: AudioActivityChecking {
    /// Whether another app plays.
    var playing = false
    /// How often it was asked.
    private(set) var asks = 0

    /// Answers with `playing`.
    func otherAppIsPlaying() -> Bool {
        // Count the ask.
        asks += 1
        // The answer.
        return playing
    }
}

/// TIME-12: which presses click, and that the synthesized sounds are real.
@MainActor
struct TypingSoundsTests {
    /// Through the event tap: presses click, releases and repeats don't, and a password field
    /// silences everything without even asking about other audio.
    @Test func featureFollowsTheTap() async throws {
        // A tap center that never installs a real tap.
        let center = EventTapCenter.detached()
        // The parts.
        let clicker = RecordingClicker()
        // Secure input off for now.
        let secure = FakeSecureInput()
        // Nothing else playing.
        let audio = FakeAudio()
        // Settings of its own.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // The context.
        let context = FeatureContext(
            featureID: TypingSoundsFeature.id, settings: settings, permissions: PermissionsCenter(),
            tabs: TabRegistry())
        // The feature.
        let feature = TypingSoundsFeature(
            context: context, player: clicker, secureInput: secure, audio: audio, tapCenter: center,
            frontApp: { "com.example.editor" })
        // Start.
        try await feature.start()
        // It listens to key presses only.
        #expect(center.wanted?.mask == TypingSoundsFeature.keyPresses && center.wanted?.filters == false)
        // A press of A.
        center.deliver(TapEvent(type: .keyDown, keyCode: 0))
        // Its release.
        center.deliver(TapEvent(type: .keyUp, keyCode: 0))
        // An auto-repeat.
        center.deliver(TapEvent(type: .keyDown, keyCode: 0, isRepeat: true))
        // Space.
        center.deliver(TapEvent(type: .keyDown, keyCode: 49))
        // Let the hops to the main actor run.
        await Self.settle()
        // Two clicks: A and space.
        #expect(clicker.played == [.normal, .space])
        // A password field takes focus.
        secure.isSecureInputOn = true
        // The audio check count so far.
        let asksBefore = audio.asks
        // Typing the password.
        center.deliver(TapEvent(type: .keyDown, keyCode: 1))
        // Let it run.
        await Self.settle()
        // Silent, and other audio wasn't even asked about.
        #expect(clicker.played.count == 2 && audio.asks == asksBefore)
        // Stop.
        await feature.stop()
        // The tap is no longer wanted, and the player was released.
        #expect(center.wanted == nil && clicker.tearDowns >= 1 && context.resources.isEmpty)
    }

    /// Settings reach the player and gate, live.
    @Test func settingsApply() async throws {
        // The parts.
        let clicker = RecordingClicker()
        // Settings of its own.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // The context.
        let context = FeatureContext(
            featureID: TypingSoundsFeature.id, settings: settings, permissions: PermissionsCenter(),
            tabs: TabRegistry())
        // The app in front, changed by the test.
        let front = FrontApp(id: "com.example.other")
        // The feature.
        let feature = TypingSoundsFeature(
            context: context, player: clicker, secureInput: FakeSecureInput(), audio: FakeAudio(),
            tapCenter: .detached(), frontApp: { front.id })
        // Start.
        try await feature.start()
        // Choose a preset, volume and allow list.
        settings[TypingSoundsSettings.preset] = .typewriter
        // Volume.
        settings[TypingSoundsSettings.volume] = 0.8
        // Only the editor.
        settings[TypingSoundsSettings.apps] = ["com.example.editor"]
        // Applied.
        #expect(clicker.preset == .typewriter && clicker.volume == 0.8)
        // A press in another app stays silent.
        feature.keyPressed(keyCode: 0, isRepeat: false)
        // Nothing.
        #expect(clicker.played.isEmpty)
        // The editor comes forward.
        front.id = "com.example.editor"
        // A press there clicks.
        feature.keyPressed(keyCode: 0, isRepeat: false)
        // One click.
        #expect(clicker.played == [.normal])
        // Stop.
        await feature.stop()
    }

    /// Yields so queued main-actor tasks run.
    static func settle() async {
        // A few turns of the main actor.
        for _ in 0..<5 { await Task.yield() }
        // And a short sleep for good measure.
        try? await Task.sleep(for: .milliseconds(20))
    }
}

/// TIME-12's pure parts, off the main actor so rendering doesn't hold up timing tests.
struct TypingSoundSynthTests {
    /// The gate: password fields, repeats, the allow list and other audio.
    @Test func gateDecides() {
        // Defaults: every app, pause for audio.
        var gate = TypingSoundGate()
        // A plain press clicks.
        #expect(gate.shouldPlay(KeyPressFacts()))
        // Never with secure input on.
        #expect(!gate.shouldPlay(KeyPressFacts(secureInput: true)))
        // Never for auto-repeat.
        #expect(!gate.shouldPlay(KeyPressFacts(isRepeat: true)))
        // Quiet while other audio plays.
        #expect(!gate.shouldPlay(KeyPressFacts(otherAudioPlaying: true)))
        // Unless that's turned off.
        gate.pausesForOtherAudio = false
        // Then it clicks.
        #expect(gate.shouldPlay(KeyPressFacts(otherAudioPlaying: true)))
        // An allow list.
        gate.allowList = ["com.example.editor"]
        // A listed app clicks.
        #expect(gate.shouldPlay(KeyPressFacts(frontApp: "com.example.editor")))
        // Another app doesn't.
        #expect(!gate.shouldPlay(KeyPressFacts(frontApp: "com.example.other")))
        // An unknown app doesn't.
        #expect(!gate.shouldPlay(KeyPressFacts()))
        // Secure input wins even in a listed app.
        #expect(!gate.shouldPlay(KeyPressFacts(secureInput: true, frontApp: "com.example.editor")))
    }

    /// Key codes map to the kinds that sound different.
    @Test func keyKinds() {
        // Space.
        #expect(KeyKind(keyCode: 49) == .space)
        // Return and keypad Enter.
        #expect(KeyKind(keyCode: 36) == .returnKey && KeyKind(keyCode: 76) == .returnKey)
        // Delete.
        #expect(KeyKind(keyCode: 51) == .delete)
        // A letter.
        #expect(KeyKind(keyCode: 0) == .normal)
    }

    /// Every synthesized preset makes a short, audible, unclipped sound for every kind of key,
    /// and the presets sound different from each other.
    @Test func presetsAreAudibleAndDistinct() throws {
        // The synth's format.
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: KeySoundSynth.sampleRate, channels: 1))
        // One fingerprint per preset.
        var fingerprints: [KeySoundPreset: [Float]] = [:]
        // Each preset.
        for preset in KeySoundPreset.synthesized {
            // Each kind of key.
            for kind in KeyKind.allCases {
                // Render the first variant.
                let buffer = try #require(KeySoundSynth.render(preset, kind: kind, variant: 0, format: format))
                // Its samples.
                let samples = Array(
                    UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: Int(buffer.frameLength)))
                // The loudest sample.
                let peak = samples.map(abs).max() ?? 0
                // Audible but never clipping.
                #expect(peak > 0.05 && peak <= 0.95, "\(preset) \(kind) peak \(peak)")
                // Short (the typewriter bell is the longest).
                #expect(Double(buffer.frameLength) / format.sampleRate <= 0.6)
                // Ends silently, so there's no click at the end.
                #expect(abs(samples.last ?? 1) < 0.01)
                // Keep the normal key's first 400 samples as a fingerprint.
                if kind == .normal { fingerprints[preset] = Array(samples.prefix(400)) }
            }
        }
        // Every pair of presets differs.
        let presets = KeySoundPreset.synthesized
        // Each pair once.
        for (index, first) in presets.enumerated() {
            // Later ones.
            for second in presets[(index + 1)...] {
                // They differ somewhere.
                #expect(fingerprints[first] != fingerprints[second], "\(first) sounds like \(second)")
            }
        }
    }

    /// Rendering is repeatable, and variants differ.
    @Test func variantsAreStable() throws {
        // The synth's format.
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: KeySoundSynth.sampleRate, channels: 1))
        // Samples of a buffer.
        func samples(_ variant: Int) throws -> [Float] {
            // Render.
            let buffer = try #require(KeySoundSynth.render(.wooden, kind: .normal, variant: variant, format: format))
            // Copy out.
            return Array(UnsafeBufferPointer(start: buffer.floatChannelData?[0], count: Int(buffer.frameLength)))
        }
        // Same variant, same sound.
        #expect(try samples(1) == samples(1))
        // Different variant, different sound.
        #expect(try samples(1) != samples(2))
    }

    /// A custom file loads, and a long one is cut to the limit.
    @Test func customFileLoads() throws {
        // A temporary file.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).caf")
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: url) }
        // Mono float at 44.1 kHz.
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1))
        // Five seconds of a quiet tone.
        let frames = AVAudioFrameCount(5 * 44_100)
        // The buffer.
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        // Fill it.
        buffer.frameLength = frames
        // Each sample.
        for index in 0..<Int(frames) {
            // A 440 Hz tone.
            buffer.floatChannelData?[0][index] = 0.2 * sin(2 * .pi * 440 * Float(index) / 44_100)
        }
        // Write it (the file closes when it goes out of scope).
        do {
            // Open for writing.
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            // Write.
            try file.write(from: buffer)
        }
        // Load it back.
        let loaded = try #require(KeySoundPlayer.load(url))
        // Cut to two seconds.
        #expect(Double(loaded.frameLength) / loaded.format.sampleRate <= KeySoundPlayer.customFileLimit + 0.01)
        // A missing file loads nothing.
        #expect(KeySoundPlayer.load(url.appendingPathExtension("missing")) == nil)
    }
}
