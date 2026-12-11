// Foundation provides sin.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Tests for the live visualizer's analysis (MUS-07).
@Suite struct SpectrumTests {
    /// A block of a sine wave.
    /// - Parameters:
    ///   - frequency: Hertz.
    ///   - amplitude: 0…1.
    ///   - count: Samples.
    ///   - rate: Samples per second.
    static func sine(_ frequency: Double, amplitude: Float = 0.8, count: Int = 1024, rate: Double = 48_000) -> [Float] {
        // Sample by sample.
        (0..<count).map { amplitude * Float(sin(2 * Double.pi * frequency * Double($0) / rate)) }
    }

    /// A low tone lights the first bar, a high one the last; silence lights none.
    @Test func bandsFollowPitch() throws {
        // Four bars at 48 kHz.
        var analyzer = try #require(SpectrumAnalyzer(bandCount: 4, sampleRate: 48_000))
        // A bass tone.
        let low = analyzer.analyze(Self.sine(100))
        // Loudest in the first band.
        #expect(low.firstIndex(of: low.max() ?? 0) == 0)
        // Strong.
        #expect(low[0] > 0.7)
        // A fresh analyzer, so no smoothing carries over.
        var high = try #require(SpectrumAnalyzer(bandCount: 4, sampleRate: 48_000))
        // A treble tone.
        let treble = high.analyze(Self.sine(6_000))
        // Loudest in the last band.
        #expect(treble.firstIndex(of: treble.max() ?? 0) == 3)
        // Silence.
        var quiet = try #require(SpectrumAnalyzer(bandCount: 4, sampleRate: 48_000))
        // All zero.
        #expect(quiet.analyze([Float](repeating: 0, count: 1024)).allSatisfy { $0 == 0 })
    }

    /// Bars rise at once and fall gently; bad sizes are refused.
    @Test func smoothingAndSizes() throws {
        // Four bars.
        var analyzer = try #require(SpectrumAnalyzer(bandCount: 4, sampleRate: 48_000))
        // Loud.
        let loud = analyzer.analyze(Self.sine(100))
        // Then silent.
        let after = analyzer.analyze([Float](repeating: 0, count: 1024))
        // Lower, but not gone.
        #expect(after[0] < loud[0] && after[0] > 0.3)
        // The wrong block size keeps the heights.
        #expect(analyzer.analyze([0, 0, 0]) == after)
        // Not a power of two.
        #expect(SpectrumAnalyzer(frameCount: 1000, sampleRate: 48_000) == nil)
    }
}
