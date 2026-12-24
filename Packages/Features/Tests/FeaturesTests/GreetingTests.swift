// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Greeting

/// Always the same chance.
private struct FixedChance: RandomNumberGenerator {
    /// The last number.
    var state: UInt64 = 1

    /// The next number.
    mutating func next() -> UInt64 {
        // A simple generator with a known sequence.
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        // The number.
        return state
    }
}

/// Tests for the greeting (CORE-13).
@MainActor
@Suite("Greeting")
struct GreetingTests {
    /// The user's own language comes first, and no word comes twice.
    @Test func startsWithTheUsersLanguage() {
        // Chance.
        var chance = FixedChance()
        // Austrian German.
        let words = GreetingWords.sequence(for: ["de-AT", "en"], count: 5, using: &chance)
        // As many as asked for.
        #expect(words.count == 5)
        // Theirs.
        #expect(words.first?.text == "hallo")
        // Each once.
        #expect(Set(words.map(\.text)).count == 5)
        // A language without a greeting, then one with.
        #expect(GreetingWords.sequence(for: ["tlh", "ja-JP"], count: 1, using: &chance).map(\.text) == ["こんにちは"])
        // None at all.
        #expect(GreetingWords.sequence(for: [], count: 1, using: &chance).map(\.language) == ["en"])
    }

    /// One popup per start, long enough for all its words.
    @Test func greetsOnce() async throws {
        // The services.
        let harness = FeatureHarness(GreetingFeature.id)
        // The feature.
        let feature = GreetingFeature(context: harness.context)
        // The app starts.
        try await feature.start()
        // One popup.
        #expect(harness.popups.popups.count == 1)
        // For all five words.
        #expect((harness.popups.popups.first?.duration ?? 0) >= Double(GreetingFeature.count) * GreetingView.pace)
        // Off.
        await feature.stop()
        // Nothing left behind.
        #expect(harness.context.resources.isEmpty)
    }
}
