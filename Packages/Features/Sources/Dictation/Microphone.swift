// AVFoundation records.
import AVFoundation
// The lock that guards where sound goes.
import os

/// Delivers sound while dictating.
@MainActor
protocol SoundSourcing: AnyObject {
    /// Starts recording.
    /// - Parameter onLevel: Receives how loud it is, from 0 to 1, on any thread.
    /// - Returns: The sound, until `stop`.
    func start(onLevel: @escaping @Sendable (Double) -> Void) throws -> AsyncStream<AudioPiece>
    /// Stops recording and ends the sound.
    func stop()
}

/// The Mac's microphone, on only while dictating. Nothing is written to disk.
@MainActor
final class Microphone: SoundSourcing {
    /// Records; made anew each time, so it always uses the current input device.
    private var engine: AVAudioEngine?
    /// Where the sound goes.
    private var output: AsyncStream<AudioPiece>.Continuation?
    /// Watches for the input device changing.
    private var observer: (any NSObjectProtocol)?

    /// Starts recording.
    /// - Parameter onLevel: Receives how loud it is.
    func start(onLevel: @escaping @Sendable (Double) -> Void) throws -> AsyncStream<AudioPiece> {
        // Not twice.
        stop()
        // A new engine.
        let engine = AVAudioEngine()
        // The microphone.
        let input = engine.inputNode
        // Its format; without a microphone there's none.
        let format = input.outputFormat(forBus: 0)
        // Recordable.
        guard format.sampleRate > 0, format.channelCount > 0 else { throw DictationProblem.microphone }
        // The sound, kept until the recognizer is ready for it.
        let (sound, output) = AsyncStream<AudioPiece>.makeStream()
        // Each piece, on the audio thread.
        Self.tap(input, format: format) { piece in
            // For the picture beside the notch.
            onLevel(piece.level)
            // For the recognizer.
            output.yield(piece)
        }
        // May fail, e.g. while another app has the device to itself.
        do {
            // Ready.
            engine.prepare()
            // Recording.
            try engine.start()
        } catch {
            // Undone.
            input.removeTap(onBus: 0)
            // Nothing comes.
            output.finish()
            // Said.
            throw DictationProblem.microphone
        }
        // Headphones were plugged in or taken away: the engine stops, so what was said so far counts.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } }
        // Kept.
        self.engine = engine
        // Kept.
        self.output = output
        // The sound.
        return sound
    }

    /// Stops recording and ends the sound.
    func stop() {
        // Not watching.
        if let observer { NotificationCenter.default.removeObserver(observer) }
        // Gone.
        observer = nil
        // No more pieces.
        engine?.inputNode.removeTap(onBus: 0)
        // The microphone's light goes out.
        engine?.stop()
        // Gone.
        engine = nil
        // That was all.
        output?.finish()
        // Gone.
        output = nil
    }

    /// Hands every piece the microphone records to a closure. Not on the main actor, because the
    /// closure runs on the audio thread.
    /// - Parameters:
    ///   - input: The microphone.
    ///   - format: Its format.
    ///   - onPiece: Receives each piece.
    private nonisolated static func tap(
        _ input: AVAudioInputNode, format: AVAudioFormat, onPiece: @escaping @Sendable (AudioPiece) -> Void
    ) {
        // About ten a second.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in
            // A copy, since the engine uses its buffers again.
            if let piece = AudioPiece(copying: buffer) { onPiece(piece) }
        }
    }
}
