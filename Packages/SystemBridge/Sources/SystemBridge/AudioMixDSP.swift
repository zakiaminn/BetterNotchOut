// Foundation provides sin, cos and pow.
import Foundation

/// One app's mix: its volume and three EQ bands. Values outside their ranges are clamped.
public struct AudioMix: Equatable, Codable, Sendable {
    /// Volume, from 0 (silent) to 1 (as the app plays it).
    public var volume: Float
    /// Bass shelf gain in dB, from -12 to 12.
    public var bass: Float
    /// Midrange peak gain in dB, from -12 to 12.
    public var mid: Float
    /// Treble shelf gain in dB, from -12 to 12.
    public var treble: Float

    /// The mix that changes nothing.
    public static let neutral = AudioMix(volume: 1, bass: 0, mid: 0, treble: 0)
    /// The EQ's range in dB.
    public static let gainRange: ClosedRange<Float> = -12...12

    /// Creates a mix.
    /// - Parameters:
    ///   - volume: From 0 to 1.
    ///   - bass: dB, -12 to 12.
    ///   - mid: dB, -12 to 12.
    ///   - treble: dB, -12 to 12.
    public init(volume: Float = 1, bass: Float = 0, mid: Float = 0, treble: Float = 0) {
        // Each value within its range.
        self.volume = min(max(volume, 0), 1)
        // Bass.
        self.bass = min(max(bass, Self.gainRange.lowerBound), Self.gainRange.upperBound)
        // Mid.
        self.mid = min(max(mid, Self.gainRange.lowerBound), Self.gainRange.upperBound)
        // Treble.
        self.treble = min(max(treble, Self.gainRange.lowerBound), Self.gainRange.upperBound)
    }

    /// Whether the EQ is flat.
    public var isFlat: Bool {
        // Every band at 0 dB.
        bass == 0 && mid == 0 && treble == 0
    }
}

/// A second-order filter from the Audio EQ Cookbook (Robert Bristow-Johnson's public formulas).
struct Biquad: Equatable, Sendable {
    /// Feed-forward coefficients, normalized by a0.
    var b0: Float = 1
    /// Second feed-forward coefficient.
    var b1: Float = 0
    /// Third feed-forward coefficient.
    var b2: Float = 0
    /// Feedback coefficients, normalized by a0.
    var a1: Float = 0
    /// Second feedback coefficient.
    var a2: Float = 0

    /// The filter that passes everything unchanged.
    static let identity = Biquad()

    /// The kinds this mixer uses.
    enum Kind {
        /// Boosts or cuts below the frequency.
        case lowShelf
        /// Boosts or cuts around the frequency.
        case peak
        /// Boosts or cuts above the frequency.
        case highShelf
    }

    /// Designs a filter.
    /// - Parameters:
    ///   - kind: Shelf or peak.
    ///   - frequency: Its corner or center, in Hz.
    ///   - gain: Boost or cut in dB.
    ///   - q: Its width (0.707 is gentle).
    ///   - sampleRate: The stream's rate.
    init(_ kind: Kind, frequency: Double, gain: Double, q: Double = 0.707, sampleRate: Double) {
        // Flat is the identity (exactly, so a flat EQ changes no samples).
        guard gain != 0, sampleRate > 0 else {
            // Pass through.
            self = .identity
            // Done.
            return
        }
        // Amplitude from dB (square root of the power ratio).
        let a = pow(10, gain / 40)
        // The angular frequency.
        let w0 = 2 * Double.pi * min(frequency, sampleRate * 0.45) / sampleRate
        // Its cosine.
        let cosW = cos(w0)
        // The width term.
        let alpha = sin(w0) / (2 * q)
        // The shelves' extra term.
        let shelf = 2 * sqrt(a) * alpha
        // The raw coefficients.
        let (rb0, rb1, rb2, ra0, ra1, ra2): (Double, Double, Double, Double, Double, Double)
        // By kind.
        switch kind {
        // Low shelf.
        case .lowShelf:
            // Cookbook formulas.
            (rb0, rb1, rb2, ra0, ra1, ra2) = (
                a * ((a + 1) - (a - 1) * cosW + shelf), 2 * a * ((a - 1) - (a + 1) * cosW),
                a * ((a + 1) - (a - 1) * cosW - shelf), (a + 1) + (a - 1) * cosW + shelf,
                -2 * ((a - 1) + (a + 1) * cosW), (a + 1) + (a - 1) * cosW - shelf
            )
        // Peak.
        case .peak:
            // Cookbook formulas.
            (rb0, rb1, rb2, ra0, ra1, ra2) = (
                1 + alpha * a, -2 * cosW, 1 - alpha * a, 1 + alpha / a, -2 * cosW, 1 - alpha / a
            )
        // High shelf.
        case .highShelf:
            // Cookbook formulas.
            (rb0, rb1, rb2, ra0, ra1, ra2) = (
                a * ((a + 1) + (a - 1) * cosW + shelf), -2 * a * ((a - 1) + (a + 1) * cosW),
                a * ((a + 1) + (a - 1) * cosW - shelf), (a + 1) - (a - 1) * cosW + shelf,
                2 * ((a - 1) - (a + 1) * cosW), (a + 1) - (a - 1) * cosW - shelf
            )
        }
        // Normalized.
        b0 = Float(rb0 / ra0)
        // Normalized.
        b1 = Float(rb1 / ra0)
        // Normalized.
        b2 = Float(rb2 / ra0)
        // Normalized.
        a1 = Float(ra1 / ra0)
        // Normalized.
        a2 = Float(ra2 / ra0)
    }

    /// Creates the identity.
    init() {}
}

/// A filter's memory for one channel (transposed direct form II).
struct BiquadState: Sendable {
    /// First delay.
    var z1: Float = 0
    /// Second delay.
    var z2: Float = 0

    /// Filters one sample.
    /// - Parameters:
    ///   - x: The input.
    ///   - f: The filter.
    @inline(__always)
    mutating func process(_ x: Float, _ f: Biquad) -> Float {
        // The output.
        let y = f.b0 * x + z1
        // Update the first delay.
        z1 = f.b1 * x - f.a1 * y + z2
        // Update the second delay.
        z2 = f.b2 * x - f.a2 * y
        // Done.
        return y
    }
}

/// Applies a mix to stereo (or any channel count) blocks: three filters then volume, with state
/// per channel. Used on the audio thread, so it never allocates after `prepare`.
struct MixProcessor: Sendable {
    /// Bass shelf corner, Hz.
    static let bassFrequency = 120.0
    /// Mid peak center, Hz.
    static let midFrequency = 1_000.0
    /// Treble shelf corner, Hz.
    static let trebleFrequency = 8_000.0

    /// The filters in use.
    private(set) var filters: [Biquad] = [.identity, .identity, .identity]
    /// Each channel's three filter states.
    private var states: [[BiquadState]] = []
    /// The volume in use.
    private(set) var volume: Float = 1
    /// The mix the filters were designed for.
    private var designed: AudioMix?
    /// The rate the filters were designed for.
    private var designedRate: Double = 0

    /// Makes room for a channel count (call before the audio thread uses it).
    /// - Parameter channels: How many.
    mutating func prepare(channels: Int) {
        // One state per filter per channel.
        states = Array(repeating: Array(repeating: BiquadState(), count: 3), count: max(1, channels))
    }

    /// Redesigns the filters when the mix or rate changed.
    /// - Parameters:
    ///   - mix: The mix.
    ///   - sampleRate: The rate.
    mutating func update(_ mix: AudioMix, sampleRate: Double) {
        // The volume follows at once.
        volume = mix.volume
        // Unchanged filters.
        guard designed != mix || designedRate != sampleRate else { return }
        // Bass.
        filters[0] = Biquad(.lowShelf, frequency: Self.bassFrequency, gain: Double(mix.bass), sampleRate: sampleRate)
        // Mid.
        filters[1] = Biquad(.peak, frequency: Self.midFrequency, gain: Double(mix.mid), q: 0.9, sampleRate: sampleRate)
        // Treble.
        filters[2] = Biquad(
            .highShelf, frequency: Self.trebleFrequency, gain: Double(mix.treble), sampleRate: sampleRate)
        // Remember.
        designed = mix
        // Remember.
        designedRate = sampleRate
    }

    /// Processes one sample of one channel.
    /// - Parameters:
    ///   - sample: The input.
    ///   - channel: Its channel.
    @inline(__always)
    mutating func process(_ sample: Float, channel: Int) -> Float {
        // Channels beyond the prepared count share the last state.
        let index = min(channel, states.count - 1)
        // No state: volume only.
        guard index >= 0 else { return sample * volume }
        // Through each filter.
        var value = states[index][0].process(sample, filters[0])
        // Mid.
        value = states[index][1].process(value, filters[1])
        // Treble.
        value = states[index][2].process(value, filters[2])
        // Then volume.
        return value * volume
    }
}
