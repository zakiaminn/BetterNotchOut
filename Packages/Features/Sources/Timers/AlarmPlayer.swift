// AVFoundation provides the audio engine, player node and PCM buffers.
import AVFoundation
// Foundation provides basic types.
import Foundation

/// Synthesizes the alarm sounds as PCM samples. Every sound is made from sine partials with
/// simple envelopes at run time: original, and nothing to ship or credit.
enum AlarmSynth {
    /// The sample rate of the rendered sounds.
    static let sampleRate = 44_100.0

    /// One note: when it starts, its pitch, its overtones and how fast it fades.
    struct Note {
        /// Start time in seconds from the beginning of the sound.
        let start: Double
        /// Fundamental frequency in hertz.
        let frequency: Double
        /// Overtones as (frequency ratio, amplitude) pairs; the fundamental is (1, 1).
        let partials: [(ratio: Double, amplitude: Double)]
        /// Seconds for the note to fade to about a third (exponential decay constant).
        let decay: Double
        /// Seconds of fade-in, so notes don't click.
        let attack: Double
        /// Seconds the note lasts before it's cut (with a short fade).
        let length: Double
    }

    /// The notes that make up a sound, and its total length.
    /// - Parameter sound: The sound.
    static func score(for sound: AlarmSound) -> (notes: [Note], length: Double) {
        // A bell-like spectrum: a few inharmonic overtones.
        let bellPartials: [(ratio: Double, amplitude: Double)] = [(1, 1), (2.0, 0.45), (2.76, 0.3), (5.4, 0.12)]
        // A clean spectrum with a little second harmonic.
        let sinePartials: [(ratio: Double, amplitude: Double)] = [(1, 1), (2, 0.15)]
        // Each sound is a short score.
        switch sound {
        case .chime:
            // E6 then C6, a quarter second apart.
            return (
                [
                    Note(start: 0, frequency: 1318.5, partials: bellPartials, decay: 0.55, attack: 0.004, length: 1.4),
                    Note(
                        start: 0.28, frequency: 1046.5, partials: bellPartials, decay: 0.7, attack: 0.004, length: 1.4),
                ], 1.7
            )
        case .bell:
            // One A5 stroke that rings out.
            return (
                [Note(start: 0, frequency: 880, partials: bellPartials, decay: 0.9, attack: 0.003, length: 2.2)], 2.3
            )
        case .digital:
            // Four 2 kHz beeps of 80 ms with 70 ms gaps.
            return (
                (0..<4).map { index in
                    // Each beep starts 150 ms after the last.
                    Note(
                        start: Double(index) * 0.15, frequency: 2000, partials: [(1, 1), (3, 0.12)], decay: 10,
                        attack: 0.004, length: 0.08)
                }, 0.7
            )
        case .marimba:
            // C5, E5, G5: short wooden notes with a strong fourth partial.
            return (
                [523.25, 659.25, 783.99].enumerated().map { index, frequency in
                    // A note every 130 ms.
                    Note(
                        start: Double(index) * 0.13, frequency: frequency, partials: [(1, 1), (4, 0.35), (9.9, 0.05)],
                        decay: 0.18, attack: 0.002, length: 0.7)
                }, 1.0
            )
        case .soft:
            // Two slow E5 swells.
            return (
                [
                    Note(start: 0, frequency: 659.25, partials: sinePartials, decay: 0.6, attack: 0.12, length: 1.0),
                    Note(start: 0.6, frequency: 659.25, partials: sinePartials, decay: 0.6, attack: 0.12, length: 1.0),
                ], 1.7
            )
        case .silent:
            // Nothing.
            return ([], 0)
        }
    }

    /// Renders a sound followed by `gap` seconds of silence into a mono float buffer.
    /// - Parameters:
    ///   - sound: The sound.
    ///   - gap: Silence after it, so repeats breathe.
    ///   - format: The buffer's format (mono, float).
    static func render(_ sound: AlarmSound, gap: Double, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // The notes and length.
        let (notes, length) = score(for: sound)
        // Total frames, at least one so the buffer is valid.
        let frames = AVAudioFrameCount(max(1, ((length + gap) * format.sampleRate).rounded()))
        // Allocate it.
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
            let samples = buffer.floatChannelData?[0]
        else { return nil }
        // Fill the whole buffer.
        buffer.frameLength = frames
        // Start from silence.
        samples.update(repeating: 0, count: Int(frames))
        // Mix each note in.
        for note in notes {
            // Its first frame.
            let first = Int(note.start * format.sampleRate)
            // Its frame count.
            let count = Int(note.length * format.sampleRate)
            // The total of its partial amplitudes, to keep it under full scale.
            let norm = note.partials.reduce(0) { $0 + $1.amplitude }
            // Each frame of the note.
            for offset in 0..<count where first + offset < Int(frames) {
                // Seconds into the note.
                let time = Double(offset) / format.sampleRate
                // Fade in over the attack, decay exponentially, and fade the last 20 ms out.
                let envelope =
                    min(1, time / note.attack) * exp(-time / note.decay)
                    * min(1, (note.length - time) / 0.02)
                // Sum the partials; higher partials fade faster, like a struck bar.
                var value = 0.0
                // Each partial.
                for partial in note.partials {
                    // Higher partials decay in proportion to their ratio.
                    let partialDecay = exp(-time * (partial.ratio - 1) / (note.decay * 4))
                    // The partial's sine.
                    value += partial.amplitude * partialDecay * sin(2 * .pi * note.frequency * partial.ratio * time)
                }
                // Add it in at a comfortable level (notes overlap, so stay well under 1).
                samples[first + offset] += Float(0.35 * envelope * value / norm)
            }
        }
        // The finished buffer.
        return buffer
    }
}

/// Plays the alarm for a finished timer or Pomodoro phase (TIME-01).
///
/// The audio engine exists only while the alarm sounds: it's built when the alarm starts and torn
/// down when it ends or is dismissed, so it costs nothing the rest of the time.
@MainActor
final class AlarmPlayer {
    /// The longest an "until dismissed" alarm keeps playing.
    static let longestRinging: Duration = .seconds(60)
    /// The engine, while playing.
    private var engine: AVAudioEngine?
    /// The player node, while playing.
    private var player: AVAudioPlayerNode?
    /// Stops the alarm when its rounds are done or the minute is up.
    private var stopTask: Task<Void, Never>?

    /// Creates an idle player.
    init() {}

    /// Whether a sound is playing.
    var isPlaying: Bool {
        // The engine exists only while playing.
        engine != nil
    }

    /// Plays a sound under a repeat policy, replacing any alarm already playing.
    /// - Parameters:
    ///   - sound: The sound.
    ///   - repeatPolicy: How many times.
    ///   - volume: 0 to 1.
    func play(_ sound: AlarmSound, repeat repeatPolicy: AlarmRepeat, volume: Double) {
        // One alarm at a time.
        stop()
        // Silent alarms only show in the island.
        guard sound != .silent, volume > 0 else { return }
        // A fresh engine.
        let engine = AVAudioEngine()
        // A node to play buffers.
        let player = AVAudioPlayerNode()
        // Mono float at the synth's rate.
        guard let format = AVAudioFormat(standardFormatWithSampleRate: AlarmSynth.sampleRate, channels: 1),
            let buffer = AlarmSynth.render(sound, gap: 0.6, format: format)
        else { return }
        // Attach the player.
        engine.attach(player)
        // Connect it to the output mixer.
        engine.connect(player, to: engine.mainMixerNode, format: format)
        // Apply the volume.
        player.volume = Float(min(1, max(0, volume)))
        // The rounds to play, or nil to loop.
        let rounds = repeatPolicy.rounds
        // Schedule the rounds, or one looping buffer.
        if let rounds {
            // One schedule per round, played back to back.
            for _ in 0..<rounds { player.scheduleBuffer(buffer) }
        } else {
            // Loop until stopped.
            player.scheduleBuffer(buffer, at: nil, options: .loops)
        }
        // Start the engine; a failure (no output device) just means no sound.
        do {
            // Start rendering.
            try engine.start()
        } catch {
            // Nothing to play through.
            return
        }
        // Start playing.
        player.play()
        // Keep both alive while playing.
        self.engine = engine
        // The node too.
        self.player = player
        // How long the alarm lasts in total.
        let total: Duration =
            rounds.map { .milliseconds(Int64(Double($0) * Double(buffer.frameLength) / AlarmSynth.sampleRate * 1000)) }
            ?? Self.longestRinging
        // Stop and tear down once it's done.
        stopTask = Task { @MainActor [weak self] in
            // Wait for the rounds (or the minute) to play out.
            try? await Task.sleep(for: total, tolerance: .milliseconds(200))
            // Not cancelled: tear down.
            if !Task.isCancelled { self?.stop() }
        }
    }

    /// Stops the alarm and releases the engine.
    func stop() {
        // No pending stop.
        stopTask?.cancel()
        // Forget it.
        stopTask = nil
        // Stop the node.
        player?.stop()
        // Stop the engine, releasing the output device.
        engine?.stop()
        // Drop the node.
        player = nil
        // Drop the engine.
        engine = nil
    }
}
