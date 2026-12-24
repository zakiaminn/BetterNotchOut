// AVFoundation makes sound to convert.
import AVFoundation
// CoreGraphics provides event types and flags.
import CoreGraphics
// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context and tap center.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the typing double.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Dictation

/// Dictation: fn and the shortcut, the words on the island and the typed text. The microphone is
/// never used.
@MainActor
@Suite("Dictation", .serialized)
struct DictationTests {
    /// Guesses are replaced, final words stay, and pieces are joined with one space.
    @Test func transcript() {
        // Nothing.
        var transcript = Transcript()
        // A guess.
        transcript.add("Hell", isFinal: false)
        // A better one.
        transcript.add("Hello the", isFinal: false)
        // Replaced, not added.
        #expect(transcript.text == "Hello the")
        // Settled.
        transcript.add("Hello there.", isFinal: true)
        // The next words, with a space of their own.
        transcript.add(" How", isFinal: false)
        // One space.
        #expect(transcript.text == "Hello there. How")
        // A recognizer that repeats everything.
        transcript.add("Hello there. How are you?", isFinal: true)
        // Not twice.
        #expect(transcript.text == "Hello there. How are you?" && transcript.guess.isEmpty)
        // A guess, and then an empty final piece.
        transcript.add("Fine", isFinal: false)
        // The guess counts.
        transcript.add("", isFinal: true)
        // Kept.
        #expect(transcript.settled == "Hello there. How are you? Fine")
    }

    /// Sound is converted piece by piece without losing any of it, and loudness is measured.
    @Test func converting() throws {
        // What a microphone delivers.
        let from = try #require(AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1))
        // What a recognizer wants.
        let to = try #require(
            AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true))
        // The converter.
        let converter = AudioConverter(to: to)
        // How much came out.
        var frames = 0
        // One second.
        for _ in 0..<10 {
            // A tenth of it.
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: from, frameCapacity: 4_800))
            // Full.
            buffer.frameLength = 4_800
            // A loud tone.
            for index in 0..<4_800 { buffer.floatChannelData?[0][index] = 0.5 * sin(Float(index) * 0.05) }
            // A copy.
            let piece = try #require(AudioPiece(copying: buffer))
            // The original may be used again.
            buffer.floatChannelData?[0].update(repeating: 0, count: 4_800)
            // The copy is still loud; the original is silent.
            #expect(piece.level > 0.8 && AudioPiece(owning: buffer).level == 0)
            // Converted.
            frames += Int(converter.convert(piece)?.buffer.frameLength ?? 0)
        }
        // A third of the samples, give or take what the converter still holds.
        #expect(frames > 15_700 && frames <= 16_000)
    }

    /// Only fn on its own counts.
    @Test func functionKey() {
        // A watcher.
        let watcher = FnHoldWatcher()
        // fn down or up.
        let fn = { (isDown: Bool, others: CGEventFlags) in
            TapEvent(type: .flagsChanged, keyCode: 63, flags: isDown ? others.union(.maskSecondaryFn) : others)
        }
        // Typing.
        #expect(!watcher.record(TapEvent(type: .keyDown, keyCode: 0)))
        // Down and up.
        #expect(watcher.record(fn(true, [])) && watcher.record(fn(false, [])))
        // Both, in order.
        #expect(watcher.drain() == [.pressed, .released] && watcher.drain().isEmpty)
        // Used with an arrow key, which carries the fn flag itself.
        #expect(watcher.record(fn(true, [])))
        // The arrow.
        #expect(watcher.record(TapEvent(type: .keyDown, keyCode: 123, flags: .maskSecondaryFn)))
        // Its release doesn't matter any more.
        #expect(!watcher.record(fn(false, [])) && watcher.drain() == [.pressed, .interrupted])
        // With ⌃.
        #expect(!watcher.record(fn(true, .maskControl)) && watcher.drain().isEmpty)
    }

    /// A microphone a test speaks into.
    private final class FakeMicrophone: SoundSourcing {
        /// Whether it's on.
        var isOn: Bool { output != nil }
        /// How often it was turned on.
        private(set) var starts = 0
        /// Whether it works.
        var works = true
        /// The sound.
        private var output: AsyncStream<AudioPiece>.Continuation?

        /// Turns it on.
        /// - Parameter onLevel: Receives how loud it is.
        func start(onLevel: @escaping @Sendable (Double) -> Void) throws -> AsyncStream<AudioPiece> {
            // Broken.
            guard works else { throw DictationProblem.microphone }
            // Counted.
            starts += 1
            // Silence until it's stopped.
            let (sound, output) = AsyncStream<AudioPiece>.makeStream()
            // On.
            self.output = output
            // The sound.
            return sound
        }

        /// Turns it off.
        func stop() {
            // Over.
            output?.finish()
            // Off.
            output = nil
        }
    }

    /// A recognizer that always hears the same.
    private struct FakeEngine: SpeechTranscribing {
        /// What it hears.
        let text: String
        /// Whether it answers once the sound ends.
        var answers = true

        /// Reports the first word, then waits for the sound to end.
        /// - Parameters:
        ///   - audio: The sound.
        ///   - onText: Receives the first word.
        func transcribe(
            _ audio: AsyncStream<AudioPiece>, onText: @escaping @Sendable (String) -> Void
        ) async throws -> String {
            // A first guess.
            onText(String(text.prefix(5)))
            // Until it ends.
            for await _ in audio {}
            // Stuck, until it's given up on.
            if !answers { try await Task.sleep(for: .seconds(600)) }
            // Given up on.
            try Task.checkCancellation()
            // All of it.
            return text
        }
    }

    /// Everything a test needs.
    @MainActor
    private final class Setup {
        /// The microphone.
        let microphone = FakeMicrophone()
        /// Remembers instead of typing.
        let keys: MemoryKeyTyper
        /// The tap.
        let tap = EventTapCenter.detached()
        /// The permissions.
        let permissions: TestPermissions
        /// Popups shown.
        let popups = PopupRecorder()
        /// Text copied.
        var copied: [String] = []
        /// What the recognizer hears; nil when the language is missing.
        var hears: String? = "Hello there."
        /// Whether the recognizer answers once the sound ends.
        var answers = true
        /// How long a silence may last.
        var silence = Duration.seconds(60)

        /// Creates a setup.
        /// - Parameters:
        ///   - granted: What's allowed.
        ///   - canType: Whether typing is allowed.
        init(granted: Set<Permission> = [.microphone, .speechRecognition, .inputMonitoring], canType: Bool = true) {
            // The answers.
            permissions = TestPermissions(granted: granted)
            // The double.
            keys = MemoryKeyTyper(allowed: canType)
        }

        /// A started feature.
        func start() async throws -> (DictationFeature, FeatureContext) {
            // Settings of its own.
            let context = FeatureContext(
                featureID: DictationFeature.id,
                settings: SettingsStore(defaults: MemoryDefaults()),
                permissions: await permissions.center(knowing: [.microphone, .speechRecognition, .inputMonitoring]),
                tabs: TabRegistry(), activities: popups.center())
            // For the recognizer's thread.
            let engine = hears.map { FakeEngine(text: $0, answers: answers) }
            // The feature.
            let feature = DictationFeature(
                context: context,
                environment: DictationEnvironment(
                    sound: microphone, engine: { _ in engine }, keys: keys,
                    copy: { [unowned self] in copied.append($0) }, tapCenter: tap, holdDelay: .milliseconds(20),
                    tapLength: .milliseconds(400), silenceLimit: silence,
                    finishLimit: answers ? .seconds(60) : .milliseconds(20)))
            // Started.
            try await feature.start()
            // Ready.
            return (feature, context)
        }

        /// Waits for something to become true.
        /// - Parameter condition: What.
        func wait(for condition: () -> Bool) async throws {
            // Two seconds at most.
            for _ in 0..<1_000 where !condition() { try await Task.sleep(for: .milliseconds(2)) }
        }
    }

    /// Holding fn listens and shows the words; letting go types them.
    @Test func holdingFn() async throws {
        // All allowed.
        let setup = Setup()
        // Started.
        let (feature, context) = try await setup.start()
        // Listening for keys only, and never changing them; the microphone is off.
        #expect(setup.tap.wanted?.filters == false && !setup.microphone.isOn)
        // fn down.
        setup.tap.deliver(TapEvent(type: .flagsChanged, keyCode: 63, flags: .maskSecondaryFn))
        // The first word appears.
        try await setup.wait { feature.model.text == "Hello" }
        // On, and on the island.
        #expect(setup.microphone.isOn && context.isShowingActivity(id: DictationFeature.activityID))
        // Nothing typed yet.
        #expect(setup.keys.typed.isEmpty)
        // fn up.
        setup.tap.deliver(TapEvent(type: .flagsChanged, keyCode: 63))
        // Typed.
        try await setup.wait { feature.model.phase == .idle }
        // With a space for what comes next.
        #expect(setup.keys.typed == ["Hello there. "])
        // Off, and off the island.
        #expect(!setup.microphone.isOn && !context.isShowingActivity(id: DictationFeature.activityID))
        // Another key while it's held.
        setup.tap.deliver(TapEvent(type: .flagsChanged, keyCode: 63, flags: .maskSecondaryFn))
        // Listening again.
        try await setup.wait { feature.model.phase == .listening }
        // The key.
        setup.tap.deliver(TapEvent(type: .keyDown, keyCode: 123))
        // Cancelled.
        try await setup.wait { feature.model.phase == .idle }
        // Over.
        await feature.session?.value
        // Nothing more typed.
        #expect(setup.keys.typed.count == 1 && !setup.microphone.isOn)
        // Turned off in Settings.
        context.settings[DictationSettings.usesFunctionKey] = false
        // Not listening for keys.
        #expect(setup.tap.wanted == nil)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }

    /// A press of the shortcut keeps listening until the next one; stopping throws the text away.
    @Test func shortcut() async throws {
        // All allowed.
        let setup = Setup()
        // Started.
        let (feature, context) = try await setup.start()
        // Without the space.
        context.settings[DictationSettings.addsSpace] = false
        // Pressed.
        feature.shortcutPressed()
        // And let go.
        feature.shortcutReleased()
        // Still listening.
        try await setup.wait { feature.model.phase == .listening }
        // On.
        #expect(setup.microphone.isOn)
        // Pressed again.
        feature.shortcutPressed()
        // And let go.
        feature.shortcutReleased()
        // Over.
        await feature.session?.value
        // Typed once.
        #expect(setup.keys.typed == ["Hello there."] && feature.model.phase == .idle)
        // From the palette.
        #expect(await context.commands.run(id: "dictation.toggle"))
        // Listening.
        try await setup.wait { feature.model.phase == .listening }
        // The feature is turned off.
        await feature.stop()
        // The microphone is off, and nothing was typed.
        #expect(!setup.microphone.isOn && setup.keys.typed.count == 1 && context.resources.isEmpty)
    }

    /// Silence ends it; problems are reported, and text that can't be typed is copied.
    @Test func problems() async throws {
        // Nobody speaks for long.
        let quiet = Setup(canType: false)
        // Right away.
        quiet.silence = .milliseconds(30)
        // Started.
        let (first, _) = try await quiet.start()
        // Pressed, and forgotten.
        first.toggle()
        // It stops by itself.
        await first.session?.value
        // Not lost.
        #expect(quiet.copied == ["Hello there."] && quiet.popups.popups.count == 1 && !quiet.microphone.isOn)
        // Stopped.
        await first.stop()
        // Not allowed to listen.
        let denied = Setup(granted: [.speechRecognition])
        // Started.
        let (second, _) = try await denied.start()
        // Pressed.
        second.toggle()
        // Over.
        await second.session?.value
        // Never on, and said so.
        #expect(denied.microphone.starts == 0 && denied.popups.popups.count == 1 && second.model.phase == .idle)
        // Stopped.
        await second.stop()
        // A language that isn't downloaded, a broken microphone, silence, and a stuck recognizer.
        for problem in 0..<4 {
            // All allowed.
            let setup = Setup()
            // No model.
            if problem == 0 { setup.hears = nil }
            // No microphone.
            if problem == 1 { setup.microphone.works = false }
            // Nothing said.
            if problem == 2 { (setup.hears, setup.silence) = ("", .milliseconds(10)) }
            // Never answers.
            if problem == 3 { (setup.answers, setup.silence) = (false, .milliseconds(10)) }
            // Started.
            let (feature, _) = try await setup.start()
            // Pressed.
            feature.toggle()
            // Over.
            await feature.session?.value
            // The popup of a stuck one comes right after.
            try await setup.wait { !setup.popups.popups.isEmpty }
            // Said so; nothing typed, and the microphone is off.
            #expect(setup.popups.popups.count == 1 && setup.keys.typed.isEmpty && !setup.microphone.isOn)
            // Stopped.
            await feature.stop()
        }
    }
}
