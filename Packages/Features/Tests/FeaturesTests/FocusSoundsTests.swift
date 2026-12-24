// Foundation provides sqrt.
import Foundation
// NotchKit provides the context, registries and focus session.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import FocusSounds

/// Tests for the synthesized focus sounds (TIME-05). Off the main actor, so rendering doesn't
/// delay the timing tests that run alongside.
@Suite("Focus sounds")
struct FocusSoundsTests {
    /// Renders some seconds of a sound.
    /// - Parameters:
    ///   - sound: The sound.
    ///   - seconds: How long.
    static func render(_ sound: FocusSound, seconds: Double) -> [Float] {
        // A fixed seed so the test is repeatable.
        let synth = NoiseSynth(sound: sound, sampleRate: 48_000, seed: 99)
        // The sample count.
        let count = Int(48_000 * seconds)
        // A buffer.
        var samples = [Float](repeating: 0, count: count)
        // Render into it.
        samples.withUnsafeMutableBufferPointer { buffer in
            // The base address always exists for a non-empty array.
            if let base = buffer.baseAddress { synth.render(into: base, count: count) }
        }
        // The samples.
        return samples
    }

    /// Root mean square of a slice.
    /// - Parameter samples: The samples.
    static func rms(_ samples: ArraySlice<Float>) -> Float {
        // Mean of squares, square-rooted.
        sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(1, samples.count)))
    }

    /// Every sound is audible, finite and never clips.
    @Test(arguments: FocusSound.allCases)
    func soundsAreAudibleAndBounded(_ sound: FocusSound) {
        // Three seconds, skipping the one-second fade-in.
        let samples = Self.render(sound, seconds: 3)[48_000...]
        // No NaNs or infinities.
        #expect(samples.allSatisfy { $0.isFinite })
        // Never near full scale.
        #expect(samples.allSatisfy { abs($0) < 1 })
        // Clearly audible.
        #expect(Self.rms(samples) > 0.01)
    }

    /// Brown noise is dominated by low frequencies: sample-to-sample changes are small compared
    /// with the signal, unlike white noise.
    @Test func brownNoiseIsLowHeavy() {
        // Two seconds after the fade-in.
        let samples = Array(Self.render(.brownNoise, seconds: 3)[48_000...])
        // The first difference (a crude high-pass).
        let differences = zip(samples.dropFirst(), samples).map { $0 - $1 }
        // Much smaller than the signal itself.
        #expect(Self.rms(differences[...]) < Self.rms(samples[...]) * 0.2)
    }

    /// Waves swell and recede: loud and quiet stretches differ a lot.
    @Test func wavesSwell() {
        // Twenty seconds: at least one full wave.
        let samples = Self.render(.waves, seconds: 20)
        // Loudness per half second.
        let windows = stride(from: 48_000, to: samples.count - 24_000, by: 24_000).map {
            // That window's loudness.
            Self.rms(samples[$0..<($0 + 24_000)])
        }
        // The loudest window is several times the quietest.
        #expect((windows.max() ?? 0) > (windows.min() ?? 1) * 2.5)
    }

    /// The sound fades in over the first second instead of starting with a click.
    @Test func fadesIn() {
        // The first second of rain.
        let samples = Self.render(.rain, seconds: 1.2)
        // The first 10 ms are far quieter than the last 100 ms.
        #expect(Self.rms(samples[0..<480]) < Self.rms(samples[52_000..<57_000]) * 0.1)
    }
}

/// The feature's lifecycle, on the main actor.
@MainActor
@Suite("Focus sounds feature")
struct FocusSoundsFeatureTests {
    /// The Home card is offered but hidden until added, and goes away when the feature stops.
    @Test func homeCardIsOptional() async throws {
        // Where cards go.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: FocusSoundsFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), homeCards: cards)
        // The feature with a private focus signal.
        let feature = FocusSoundsFeature(context: context, focusSession: FocusSession())
        // Start.
        try await feature.start()
        // Offered, not shown by default.
        #expect(cards.card(id: "focusSounds.card")?.showsByDefault == false)
        // Stop.
        await feature.stop()
        // Gone, nothing held.
        #expect(cards.card(id: "focusSounds.card") == nil && context.resources.isEmpty)
    }
}
