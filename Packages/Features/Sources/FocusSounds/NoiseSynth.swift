// Foundation provides sin, cos and exp.
import Foundation
// NotchKit provides SettingValue.
import NotchKit

/// The ambient sounds Focus Sounds can play (TIME-05). All synthesized live; no recordings.
enum FocusSound: String, SettingValue, CaseIterable, Sendable {
    /// Steady rain with droplets.
    case rain
    /// Deep, smooth brown noise.
    case brownNoise
    /// Gusting wind.
    case wind
    /// Waves rolling in and out.
    case waves

    /// SF Symbol for the tile.
    var systemImage: String {
        // One symbol each.
        switch self {
        case .rain:
            // Rain cloud.
            return "cloud.rain"
        case .brownNoise:
            // Waveform.
            return "waveform"
        case .wind:
            // Wind lines.
            return "wind"
        case .waves:
            // Water waves.
            return "water.waves"
        }
    }
}

/// A fast, allocation-free random number generator for the audio thread (xorshift32).
struct FastRandom {
    /// The state; never zero.
    private var state: UInt32

    /// Seeds the generator.
    /// - Parameter seed: Any non-zero value (zero is replaced).
    init(seed: UInt32) {
        // Xorshift can't start at zero.
        state = seed == 0 ? 0x1234_5678 : seed
    }

    /// The next value in [-1, 1].
    mutating func bipolar() -> Float {
        // Xorshift32 step.
        state ^= state << 13
        // Second shift.
        state ^= state >> 17
        // Third shift.
        state ^= state << 5
        // Scale to [-1, 1].
        return Float(state) / Float(UInt32.max) * 2 - 1
    }

    /// The next value in [0, 1].
    mutating func unit() -> Float {
        // From the bipolar value.
        (bipolar() + 1) / 2
    }
}

/// Makes one ambient sound sample by sample. Runs on the audio thread: it never allocates, locks
/// or calls into Objective-C while rendering.
final class NoiseSynth {
    /// Which sound to make.
    let sound: FocusSound
    /// Samples per second.
    let sampleRate: Float
    /// Random numbers.
    private var random: FastRandom
    /// Brown noise integrator.
    private var brown: Float = 0
    /// Pink noise filter state (Paul Kellet's economy filter).
    private var pink: (Float, Float, Float) = (0, 0, 0)
    /// A one-pole low-pass state.
    private var lowPass: Float = 0
    /// A one-pole high-pass state (input and output memory).
    private var highPass: (input: Float, output: Float) = (0, 0)
    /// State-variable filter memory, for wind.
    private var svf: (low: Float, band: Float) = (0, 0)
    /// The current droplet's level, decaying.
    private var droplet: Float = 0
    /// The slowly wandering wind pitch and gust level.
    private var drift: (pitch: Float, gust: Float, pitchTarget: Float, gustTarget: Float) = (0.4, 0.5, 0.4, 0.5)
    /// Seconds into the current wave and its length.
    private var wave: (time: Float, length: Float) = (0, 9)
    /// Samples rendered so far, for the fade-in.
    private var rendered: Float = 0

    /// Creates a synth.
    /// - Parameters:
    ///   - sound: The sound.
    ///   - sampleRate: Samples per second.
    ///   - seed: The random seed (fixed in tests).
    init(sound: FocusSound, sampleRate: Double, seed: UInt32 = UInt32(truncatingIfNeeded: Date().hashValue)) {
        // Keep the sound.
        self.sound = sound
        // As a Float for the inner loop.
        self.sampleRate = Float(sampleRate)
        // Seed the generator.
        self.random = FastRandom(seed: seed)
    }

    /// Fills a buffer with the next samples.
    /// - Parameters:
    ///   - buffer: Where to write.
    ///   - count: How many samples.
    func render(into buffer: UnsafeMutablePointer<Float>, count: Int) {
        // One sample at a time.
        for index in 0..<count {
            // The next sample, faded in over the first second.
            buffer[index] = next() * min(1, rendered / sampleRate)
            // Count it.
            rendered += 1
        }
    }

    /// The next sample of the chosen sound, roughly in [-1, 1].
    func next() -> Float {
        // One recipe per sound.
        switch sound {
        case .brownNoise:
            // Brown noise.
            return nextBrown()
        case .rain:
            // Rain.
            return nextRain()
        case .wind:
            // Wind.
            return nextWind()
        case .waves:
            // Waves.
            return nextWaves()
        }
    }

    /// Brown noise: integrated white noise with a slight leak so it doesn't wander off.
    private func nextBrown() -> Float {
        // Integrate a little white noise, leaking toward zero.
        brown = (brown + 0.02 * random.bipolar()) / 1.02
        // Bring it up to a usable level.
        return brown * 3.2
    }

    /// Pink noise (−3 dB per octave), Paul Kellet's three-pole approximation.
    private func nextPink() -> Float {
        // White input.
        let white = random.bipolar()
        // First pole.
        pink.0 = 0.99765 * pink.0 + white * 0.0990460
        // Second pole.
        pink.1 = 0.96300 * pink.1 + white * 0.2965164
        // Third pole.
        pink.2 = 0.57000 * pink.2 + white * 1.0526913
        // Sum with a little white.
        return (pink.0 + pink.1 + pink.2 + white * 0.1848) * 0.2
    }

    /// Rain: high-passed pink noise for the hiss, plus random droplets.
    private func nextRain() -> Float {
        // The hiss.
        let hiss = nextPink()
        // High-pass it (one pole at about 500 Hz) so it sounds like rain, not rumble.
        let coefficient: Float = 1 / (1 + 2 * .pi * 500 / sampleRate)
        // The high-passed output.
        let filtered = coefficient * (highPass.output + hiss - highPass.input)
        // Remember the input.
        highPass.input = hiss
        // Remember the output.
        highPass.output = filtered
        // About forty droplets a second on average.
        if random.unit() < 40 / sampleRate {
            // A new droplet of random strength.
            droplet = 0.3 + 0.7 * random.unit()
        }
        // Each droplet decays in a few milliseconds.
        droplet *= 0.9965
        // A droplet is a short burst of noise.
        let drop = droplet * random.bipolar() * 0.5
        // Mix and soften with a gentle low-pass.
        lowPass += 0.6 * (filtered * 0.8 + drop - lowPass)
        // The rain.
        return lowPass
    }

    /// Wind: white noise through a resonant band-pass whose pitch and level drift like gusts.
    private func nextWind() -> Float {
        // Pick new drift targets now and then (about twice a second).
        if random.unit() < 2 / sampleRate {
            // A new pitch to drift toward.
            drift.pitchTarget = 0.2 + 0.6 * random.unit()
            // A new gust level.
            drift.gustTarget = 0.25 + 0.75 * random.unit()
        }
        // Glide toward the targets over a second or two.
        drift.pitch += (drift.pitchTarget - drift.pitch) * (0.7 / sampleRate)
        // The gust glides too.
        drift.gust += (drift.gustTarget - drift.gust) * (0.9 / sampleRate)
        // Center frequency between 250 and 900 Hz.
        let frequency = 250 + 650 * drift.pitch
        // The state-variable filter's tuning coefficient.
        let tuning = 2 * sin(.pi * frequency / sampleRate)
        // Fairly resonant, for the whistle.
        let damping: Float = 0.35
        // White input.
        let input = random.bipolar()
        // Low-pass output.
        svf.low += tuning * svf.band
        // High-pass output.
        let high = input - svf.low - damping * svf.band
        // Band-pass output.
        svf.band += tuning * high
        // Band-pass, shaped by the gust level, plus a little rumble.
        return (svf.band * 0.9 + nextBrown() * 0.25) * drift.gust
    }

    /// Waves: brown noise that swells and recedes, brighter at each crest.
    private func nextWaves() -> Float {
        // Advance through the wave.
        wave.time += 1 / sampleRate
        // Start a new wave of random length (7 to 12 seconds) when this one ends.
        if wave.time >= wave.length {
            // From the start.
            wave.time = 0
            // A new length.
            wave.length = 7 + 5 * random.unit()
        }
        // The swell: a raised cosine, squared so the trough is long and the crest short.
        let phase = wave.time / wave.length
        // Raised cosine.
        let swell = 0.5 - 0.5 * cos(2 * .pi * phase)
        // Squared.
        let level = swell * swell
        // The water: brown rumble plus pink wash that grows at the crest.
        let water = nextBrown() * 0.6 + nextPink() * level * 1.4
        // Brighter at the crest: the low-pass opens with the level.
        lowPass += (0.05 + 0.5 * level) * (water - lowPass)
        // Never fully silent between waves.
        return lowPass * (0.25 + 0.75 * level)
    }
}
