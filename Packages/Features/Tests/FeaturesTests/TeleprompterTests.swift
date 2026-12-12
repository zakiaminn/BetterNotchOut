import Foundation
import NotchKit
import Testing

@testable import Teleprompter

/// The teleprompter: parsing scripts, following a voice, scrolling, and the feature's flows.
@MainActor
@Suite("Teleprompter")
struct TeleprompterTests {
    /// Headings, bullets and paragraphs are split, and words are normalized without Markdown.
    @Test func parsesScripts() {
        // A small script.
        let script = TeleprompterScript(
            "# Intro\nHello **everyone**, and\nwelcome.\n\n- Follow my [voice](https://example.com)\n2. Café time")
        // Four blocks.
        #expect(script.paragraphs.map(\.kind) == [.heading, .text, .bullet, .bullet])
        // Lines of a paragraph are joined.
        #expect(script.paragraphs[1].markdown == "Hello **everyone**, and welcome.")
        // Words without markers, punctuation or accents.
        #expect(
            script.words == ["intro", "hello", "everyone", "and", "welcome", "follow", "my", "voice", "cafe", "time"])
        // Word ranges line up.
        #expect(script.paragraph(containing: 5)?.id == 2 && script.paragraphs[2].firstWord == 5)
    }

    /// The follower keeps up with speech, ignores fillers and skips ahead within reach.
    @Test func followsSpeech() {
        // The script's words.
        let script = TeleprompterScript(
            "Good morning everyone. Today we will talk about the notch and why it matters to all of us.")
        // At the start.
        var follower = ScriptFollower(words: script.words)
        // Two words in.
        #expect(follower.hear(["Good", "morning"]) == 1)
        // Partial results repeat earlier words; the place still moves on.
        #expect(follower.hear(["good", "morning", "everyone", "today"]) == 3)
        // Fillers alone don't move it.
        #expect(follower.hear(["um", "so"]) == nil && follower.position == 4)
        // The speaker skips a few words.
        #expect(follower.hear(["talk", "about", "the"]) == 8)
        // A word far behind isn't believed on its own.
        #expect(follower.hear(["morning"]) == nil)
    }

    /// Repeated words resolve to the nearest occurrence ahead.
    @Test func prefersTheNearestRepeat() {
        // "the" twice.
        let script = TeleprompterScript("the cat sat on the mat and the dog sat on the rug")
        // Partway.
        var follower = ScriptFollower(words: script.words)
        // "the cat sat".
        follower.hear(["the", "cat", "sat"])
        // "on the" matches the first "on the", not the second.
        #expect(follower.hear(["on", "the"]) == 4)
    }

    /// Playing scrolls at the speed and stops at the end; hand scrolls are clamped.
    @Test func scrolls() {
        // An engine with a tall script.
        let engine = TeleprompterEngine()
        // 1,000 points of script in a 100-point strip.
        engine.contentHeight = 1000
        // The strip.
        engine.viewportHeight = 100
        // 50 points a second.
        engine.speed = 50
        // Playing.
        engine.isPlaying = true
        // Two seconds.
        engine.tick(2)
        // A hundred points.
        #expect(engine.offset == 100)
        // A long time.
        engine.tick(100)
        // At the end, stopped.
        #expect(engine.offset == 900 && !engine.isPlaying)
        // Scrolled back past the top.
        engine.scroll(by: -5000)
        // Clamped.
        #expect(engine.offset == 0)
    }

    /// Following a word glides it to the reading line.
    @Test func glidesToWords() {
        // An engine.
        let engine = TeleprompterEngine()
        // Laid out.
        engine.contentHeight = 1000
        // The strip.
        engine.viewportHeight = 100
        // Two blocks.
        let script = TeleprompterScript("one two three four\n\nfive six seven eight")
        // Their frames.
        engine.paragraphFrames = [
            0: CGRect(x: 0, y: 30, width: 300, height: 40), 1: CGRect(x: 0, y: 100, width: 300, height: 40),
        ]
        // The second block's first word.
        engine.follow(word: 4, in: script)
        // Gliding.
        #expect(engine.isMoving)
        // Plenty of time.
        for _ in 0..<120 { engine.tick(1.0 / 60) }
        // Its top on the reading line (30% down a 100-point strip).
        #expect(abs(engine.offset - 70) < 0.6 && !engine.isMoving)
    }

    /// Showing, playing, following a voice and hiding, with the script saved on stop.
    @Test func featureFlow() async throws {
        // A stand-in voice.
        let voice = FakeVoice()
        // A file of its own.
        let file = FeatureDataFile<String>(
            feature: TeleprompterFeature.id, name: "script.json",
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        // Settings of their own.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // The context.
        let context = FeatureContext(
            featureID: TeleprompterFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry()
        )
        // The feature, without windows.
        let feature = TeleprompterFeature(
            context: context, environment: TeleprompterEnvironment(voice: voice, scriptFile: file, showsWindows: false))
        // Started.
        try await feature.start()
        // The example script.
        #expect(!feature.script.words.isEmpty)
        // Microphone and speech count as allowed.
        for permission in [Permission.microphone, .speechRecognition] {
            // Never prompts.
            context.permissions.register(
                PermissionDescriptor(
                    permission: permission, title: "Test", reason: "Test", settingsURL: URL(fileURLWithPath: "/"),
                    suggestsRestartAfterGrant: false, check: { .granted }, request: {}))
        }
        // Play shows the strip and starts scrolling.
        feature.playPause()
        // Showing and playing.
        #expect(feature.model.isShowing && feature.engine.isPlaying)
        // Follow the voice.
        feature.setFollowing(true)
        // Wait for listening.
        for _ in 0..<100 where !feature.model.isFollowing { try await Task.sleep(for: .milliseconds(5)) }
        // Listening, the steady scroll stopped.
        #expect(voice.isListening && feature.model.isFollowing && !feature.engine.isPlaying)
        // A new script typed.
        feature.model.scriptText = "Hello there friends"
        // Applied.
        feature.scriptEdited()
        // Hidden.
        feature.hide()
        // The microphone is off.
        #expect(!voice.isListening && !feature.model.isFollowing && !feature.model.isShowing)
        // Stopped.
        await feature.stop()
        // The script was saved.
        #expect(file.load() == "Hello there friends")
    }
}

extension TeleprompterTests {
    /// Starting and stopping without editing writes nothing (the example script isn't saved).
    @Test func leavesUntouchedScriptsUnsaved() async throws {
        // A file of its own.
        let file = FeatureDataFile<String>(
            feature: TeleprompterFeature.id, name: "script.json",
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        // Settings of their own.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // The context.
        let context = FeatureContext(
            featureID: TeleprompterFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry()
        )
        // The feature, without windows.
        let feature = TeleprompterFeature(
            context: context,
            environment: TeleprompterEnvironment(voice: FakeVoice(), scriptFile: file, showsWindows: false))
        // Started.
        try await feature.start()
        // Stopped.
        await feature.stop()
        // No file.
        #expect(file.load() == nil)
    }
}

/// A voice that records whether it's listening.
@MainActor
private final class FakeVoice: VoiceListening {
    /// Whether it's listening.
    var isListening = false

    /// Starts.
    /// - Parameter onWords: Unused.
    func start(onWords: @escaping @MainActor ([String]) -> Void) throws {
        // On.
        isListening = true
    }

    /// Stops.
    func stop() {
        // Off.
        isListening = false
    }
}
