// AVFoundation provides PCM buffers.
import AVFoundation
// Foundation provides sin, exp and random numbers.
import Foundation
// NotchKit provides SettingValue.
import NotchKit

/// The typing sound presets (TIME-12): eight synthesized ones and the user's own file.
enum KeySoundPreset: String, SettingValue, CaseIterable, Sendable {
    /// A sharp strike with a metal ring; Return rings a little bell.
    case typewriter
    /// A muted, bumpy mechanical key.
    case tactile
    /// A bright double click.
    case clicky
    /// A deep, smooth mechanical key.
    case linear
    /// A quiet laptop key.
    case softDome
    /// A hollow knock on wood.
    case wooden
    /// A small rising pop.
    case bubble
    /// An eight-bit blip.
    case retro
    /// The user's own sound file.
    case custom

    /// The synthesized presets (everything but the custom file).
    static var synthesized: [KeySoundPreset] {
        // All but custom.
        allCases.filter { $0 != .custom }
    }
}

/// Which kind of key was pressed; some presets sound different for big keys.
enum KeyKind: CaseIterable, Sendable {
    /// Letters, digits and the rest.
    case normal
    /// The space bar.
    case space
    /// Return or Enter.
    case returnKey
    /// Delete (backspace).
    case delete

    /// The kind of a virtual key code.
    /// - Parameter keyCode: The key's virtual key code.
    init(keyCode: Int64) {
        // A few well-known codes (kVK_Space, kVK_Return, kVK_ANSI_KeypadEnter, kVK_Delete).
        switch keyCode {
        case 49:
            // Space.
            self = .space
        case 36, 76:
            // Return and keypad Enter.
            self = .returnKey
        case 51:
            // Delete.
            self = .delete
        default:
            // Everything else.
            self = .normal
        }
    }
}

/// Synthesizes key sounds as short PCM buffers. Each preset is a small recipe of a noise "click"
/// and a tonal "body" with fast decays; everything is original and made at run time.
enum KeySoundSynth {
    /// The sample rate of the rendered sounds.
    static let sampleRate = 44_100.0
    /// Variants per key kind, so repeated keys don't sound identical.
    static let variants = 4

    /// Renders one variant of a preset for a kind of key.
    /// - Parameters:
    ///   - preset: The preset (not `.custom`).
    ///   - kind: The kind of key.
    ///   - variant: Which variant (changes pitch slightly).
    ///   - format: Mono float at `sampleRate`.
    static func render(_ preset: KeySoundPreset, kind: KeyKind, variant: Int, format: AVAudioFormat)
        -> AVAudioPCMBuffer?
    {
        // Big keys are lower and a little longer.
        let pitch = (kind == .normal ? 1.0 : 0.8) * (1 + 0.035 * Double(variant - variants / 2))
        // 90 ms is enough for every preset (the typewriter bell gets longer).
        let seconds = preset == .typewriter && kind == .returnKey ? 0.6 : 0.09
        // Frames to render.
        let frames = AVAudioFrameCount(seconds * format.sampleRate)
        // Allocate.
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
            let samples = buffer.floatChannelData?[0]
        else { return nil }
        // Fill it all.
        buffer.frameLength = frames
        // The preset's place in the list, a seed that's the same on every launch (hashValue isn't).
        let presetIndex = UInt64(KeySoundPreset.allCases.firstIndex(of: preset) ?? 0)
        // A seeded generator per preset and variant so sounds are repeatable.
        var random = SeededRandom(seed: UInt64(variant + 1) &* 0x9E37_79B9 &+ presetIndex &* 0x1_0000)
        // Filter memory for the noise click.
        var low = 0.0
        // Second filter stage.
        var band = 0.0
        // Each frame.
        for index in 0..<Int(frames) {
            // Seconds into the sound.
            let t = Double(index) / format.sampleRate
            // White noise.
            let noise = random.bipolar()
            // The sample for this preset.
            var value = 0.0
            // One recipe each.
            switch preset {
            case .typewriter:
                // A very short, bright strike.
                let strike = noise * exp(-t / 0.0015)
                // A metallic ring.
                let ring = sin(2 * .pi * 1850 * pitch * t) * exp(-t / 0.03) * 0.35
                // Return rings the bell.
                let bell = kind == .returnKey ? sin(2 * .pi * 2400 * t) * exp(-t / 0.18) * 0.5 : 0
                // Mix.
                value = strike * 0.8 + ring + bell
            case .tactile:
                // A muted body thump.
                let body = sin(2 * .pi * 240 * pitch * t) * exp(-t / 0.018)
                // A soft bump of noise, low-passed.
                low += 0.25 * (noise * exp(-t / 0.004) - low)
                // Mix.
                value = body * 0.6 + low * 1.6
            case .clicky:
                // Two clicks 7 ms apart.
                let first = noise * exp(-t / 0.0012)
                // The second one.
                let second = t > 0.007 ? noise * exp(-(t - 0.007) / 0.0012) * 0.8 : 0
                // A thin resonance.
                let tone = sin(2 * .pi * 3900 * pitch * t) * exp(-t / 0.006) * 0.3
                // Mix.
                value = (first + second) * 0.7 + tone
            case .linear:
                // A deep body.
                let body = sin(2 * .pi * 170 * pitch * t) * exp(-t / 0.025)
                // A dull bottom-out, low-passed.
                low += 0.12 * (noise * exp(-t / 0.006) - low)
                // Mix.
                value = body * 0.7 + low * 2.2
            case .softDome:
                // A quiet, dark tick.
                low += 0.08 * (noise * exp(-t / 0.005) - low)
                // Mostly that, quietly.
                value = low * 1.8
            case .wooden:
                // Two wooden modes.
                let modes = sin(2 * .pi * 620 * pitch * t) + 0.5 * sin(2 * .pi * 1340 * pitch * t)
                // A knock envelope.
                value = modes * exp(-t / 0.022) * 0.55 + noise * exp(-t / 0.0015) * 0.3
            case .bubble:
                // A chirp rising from 380 to 950 Hz over 30 ms.
                let frequency = (380 + 570 * min(1, t / 0.03)) * pitch
                // Integrate the phase of the chirp by hand: instantaneous frequency times time.
                band += 2 * .pi * frequency / format.sampleRate
                // A round envelope.
                value = sin(band) * sin(.pi * min(1, t / 0.04)) * 0.6
            case .retro:
                // A square-ish blip from odd harmonics.
                let base = 880 * pitch * (kind == .normal ? 1 : 0.75)
                // Three odd harmonics.
                let square = sin(2 * .pi * base * t) + sin(6 * .pi * base * t) / 3 + sin(10 * .pi * base * t) / 5
                // A gated envelope with a short tail.
                value = square * (t < 0.025 ? 0.35 : 0.35 * exp(-(t - 0.025) / 0.004))
            case .custom:
                // Not synthesized.
                value = 0
            }
            // Fade the last 3 ms so the buffer never ends with a click.
            let tail = min(1, (seconds - t) / 0.003)
            // Store it, kept well under full scale.
            samples[index] = Float(max(-0.95, min(0.95, value * tail)))
        }
        // The finished buffer.
        return buffer
    }
}

/// A small seeded generator so rendered key sounds are repeatable (SplitMix64).
struct SeededRandom {
    /// The state.
    private var state: UInt64

    /// Seeds it.
    /// - Parameter seed: Any value.
    init(seed: UInt64) {
        // Start from the seed.
        state = seed
    }

    /// The next value in [-1, 1].
    mutating func bipolar() -> Double {
        // Advance by the golden-ratio increment.
        state &+= 0x9E37_79B9_7F4A_7C15
        // Mix.
        var z = state
        // First mix step.
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        // Second mix step.
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        // Final mix.
        z ^= z >> 31
        // Scale the top 53 bits to [-1, 1].
        return Double(z >> 11) / Double(1 << 53) * 2 - 1
    }
}
