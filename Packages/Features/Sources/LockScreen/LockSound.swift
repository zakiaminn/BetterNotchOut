// AppKit plays the sound.
import AppKit
// NotchKit provides setting values.
import NotchKit

/// The sounds for locking.
enum LockSound: String, SettingValue, CaseIterable {
    /// No sound.
    case none
    /// A bolt sliding home: two short knocks, the second one lower.
    case latch
    /// Two soft notes going down.
    case dusk
    /// One low, wooden note.
    case drum
}

/// The sounds for unlocking.
enum UnlockSound: String, SettingValue, CaseIterable {
    /// No sound.
    case none
    /// The bolt sliding back: two short knocks, the second one higher.
    case release
    /// Two soft notes going up.
    case dawn
    /// Three quick, glassy notes.
    case ripple
}

/// Our own sounds, computed when they're played: nothing is recorded or taken from anywhere, and the app
/// doesn't grow by a sound file.
enum LockSoundSynth {
    /// Samples per second.
    static let rate = 44_100.0

    /// One note.
    struct Note: Equatable {
        /// When it starts, in seconds.
        var start: Double
        /// Its pitch at the start.
        var frequency: Double
        /// Its pitch at the end, for notes that slide.
        var endFrequency: Double
        /// How long it rings, in seconds.
        var length: Double
        /// How loud it is, from 0 to 1.
        var level: Double
        /// The tones above the first: how many times its pitch, and how loud.
        var overtones: [(ratio: Double, level: Double)] = []
        /// How much of a knock it has at the start, from 0 to 1.
        var knock = 0.0

        /// Equal notes sound the same.
        static func == (lhs: Note, rhs: Note) -> Bool {
            // The parts that matter for telling sounds apart.
            lhs.start == rhs.start && lhs.frequency == rhs.frequency && lhs.length == rhs.length
        }
    }

    /// The notes of a lock sound.
    /// - Parameter sound: The sound.
    static func notes(for sound: LockSound) -> [Note] {
        // Each one is a few notes.
        switch sound {
        // Silence.
        case .none: []
        // Knock, knock.
        case .latch:
            [
                // The bolt meets the plate.
                Note(start: 0, frequency: 420, endFrequency: 300, length: 0.05, level: 0.35, knock: 0.9),
                // It's in.
                Note(start: 0.085, frequency: 210, endFrequency: 130, length: 0.11, level: 0.6, knock: 0.7),
            ]
        // Down.
        case .dusk:
            [
                // The upper one.
                Note(
                    start: 0, frequency: 587.33, endFrequency: 587.33, length: 0.4, level: 0.35,
                    overtones: [(2, 0.18), (3.01, 0.05)]),
                // The lower one.
                Note(
                    start: 0.13, frequency: 392, endFrequency: 392, length: 0.6, level: 0.4,
                    overtones: [(2, 0.15), (3.01, 0.04)]),
            ]
        // One.
        case .drum:
            [
                // Falls a little, as wood does.
                Note(
                    start: 0, frequency: 196, endFrequency: 146, length: 0.32, level: 0.75,
                    overtones: [(2.76, 0.2)], knock: 0.35)
            ]
        }
    }

    /// The notes of an unlock sound.
    /// - Parameter sound: The sound.
    static func notes(for sound: UnlockSound) -> [Note] {
        // Each one is a few notes.
        switch sound {
        // Silence.
        case .none: []
        // Knock, knock.
        case .release:
            [
                // The bolt lets go.
                Note(start: 0, frequency: 180, endFrequency: 240, length: 0.07, level: 0.5, knock: 0.7),
                // It's out.
                Note(start: 0.075, frequency: 420, endFrequency: 620, length: 0.09, level: 0.35, knock: 0.6),
            ]
        // Up.
        case .dawn:
            [
                // The lower one.
                Note(
                    start: 0, frequency: 392, endFrequency: 392, length: 0.35, level: 0.35,
                    overtones: [(2, 0.15), (3.01, 0.04)]),
                // The upper one.
                Note(
                    start: 0.12, frequency: 587.33, endFrequency: 587.33, length: 0.6, level: 0.4,
                    overtones: [(2, 0.18), (3.01, 0.05)]),
            ]
        // Up in three steps.
        case .ripple:
            [880, 1108.73, 1318.51].enumerated().map { index, pitch in
                // Each a little later.
                Note(
                    start: Double(index) * 0.065, frequency: pitch, endFrequency: pitch, length: 0.3, level: 0.26,
                    overtones: [(2.02, 0.12)])
            }
        }
    }

    /// The samples of some notes, from -1 to 1. The same notes always give the same samples.
    /// - Parameter notes: The notes.
    static func samples(of notes: [Note]) -> [Float] {
        // Until the last one is over.
        let end = notes.map { $0.start + $0.length }.max() ?? 0
        // Silence at first.
        var samples = [Double](repeating: 0, count: Int(end * rate))
        // A simple generator for the knocks, always starting the same.
        var random: UInt32 = 0x2545_F491
        // Each note.
        for note in notes {
            // Where it starts.
            let first = Int(note.start * rate)
            // How many samples it has.
            let count = min(Int(note.length * rate), samples.count - first)
            // How far the wave is, in turns.
            var phase = 0.0
            // Each sample.
            for index in 0..<max(count, 0) {
                // How far into the note, from 0 to 1.
                let progress = Double(index) / Double(count)
                // The pitch slides.
                phase += (note.frequency + (note.endFrequency - note.frequency) * progress) / rate
                // Two milliseconds to come in, so it doesn't click.
                let attack = min(Double(index) / (0.002 * rate), 1)
                // Fading, and gone at the end.
                let decay = exp(-5 * progress) * (1 - progress)
                // The first tone.
                var value = sin(2 * .pi * phase)
                // The ones above, which fade sooner.
                for overtone in note.overtones {
                    // Added.
                    value += sin(2 * .pi * phase * overtone.ratio) * overtone.level * exp(-4 * progress)
                }
                // The next random number.
                random ^= random << 13
                // Mixed.
                random ^= random >> 17
                // Mixed.
                random ^= random << 5
                // The knock: noise that's gone after a few milliseconds.
                let noise = (Double(random) / Double(UInt32.max) * 2 - 1) * note.knock * exp(-progress * 30)
                // Into the sound.
                samples[first + index] += (value + noise) * note.level * attack * decay
            }
        }
        // Never beyond full scale.
        return samples.map { Float(min(max($0, -1), 1)) }
    }

    /// The samples as a WAV file, which NSSound plays from memory.
    /// - Parameter samples: The samples.
    static func wave(_ samples: [Float]) -> Data {
        // The file so far.
        var data = Data()
        // Adds a number, smallest byte first.
        func append(_ value: some FixedWidthInteger) {
            // Its bytes.
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        // Two bytes per sample.
        let size = UInt32(samples.count * 2)
        // The kind of file.
        data.append(contentsOf: Array("RIFF".utf8))
        // Everything after this number.
        append(36 + size)
        // Sound, and its format.
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        // The format's length.
        append(UInt32(16))
        // Plain samples.
        append(UInt16(1))
        // One channel.
        append(UInt16(1))
        // Samples per second.
        append(UInt32(rate))
        // Bytes per second.
        append(UInt32(rate) * 2)
        // Bytes per moment.
        append(UInt16(2))
        // Bits per sample.
        append(UInt16(16))
        // The samples.
        data.append(contentsOf: Array("data".utf8))
        // Their length.
        append(size)
        // Each one.
        for sample in samples { append(Int16(sample * Float(Int16.max))) }
        // Done.
        return data
    }
}

/// Plays the lock sounds.
@MainActor
protocol LockSoundPlaying: AnyObject {
    /// Plays some notes; whatever played before stops.
    /// - Parameters:
    ///   - notes: The notes.
    ///   - volume: From 0 to 1.
    func play(_ notes: [LockSoundSynth.Note], volume: Double)
    /// Stops.
    func stop()
}

/// Plays them through the Mac's output.
@MainActor
final class SystemLockSoundPlayer: LockSoundPlaying {
    /// The sound that plays; NSSound stops when nobody keeps it.
    private var playing: NSSound?

    /// Creates a player.
    init() {}

    /// Plays some notes; whatever played before stops.
    /// - Parameters:
    ///   - notes: The notes.
    ///   - volume: From 0 to 1.
    func play(_ notes: [LockSoundSynth.Note], volume: Double) {
        // Only one at a time.
        stop()
        // Silence.
        guard !notes.isEmpty, volume > 0 else { return }
        // From memory.
        guard let sound = NSSound(data: LockSoundSynth.wave(LockSoundSynth.samples(of: notes))) else { return }
        // As loud as asked.
        sound.volume = Float(min(volume, 1))
        // Kept while it plays.
        playing = sound
        // Now.
        sound.play()
    }

    /// Stops.
    func stop() {
        // At once.
        playing?.stop()
        // Forgotten.
        playing = nil
    }
}
