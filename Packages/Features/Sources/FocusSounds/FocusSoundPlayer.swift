// AVFoundation provides the audio engine and source node.
import AVFoundation
// Foundation provides basic types.
import Foundation
// NotchKit provides Duration.timeInterval.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Plays one focus sound at a time through AVAudioEngine (TIME-05).
///
/// The engine exists only while a sound plays: it's built on play and torn down on stop, so a
/// silent Focus Sounds feature holds no audio device and costs nothing.
@MainActor
@Observable
final class FocusSoundPlayer {
    /// The sound playing, or nil.
    private(set) var playing: FocusSound?
    /// The volume, 0 to 1; applied live.
    var volume: Double = 0.5 {
        // Apply it to the running node.
        didSet { source?.volume = Float(min(1, max(0, volume))) }
    }

    /// The engine, while playing.
    @ObservationIgnored private var engine: AVAudioEngine?
    /// The node making the sound, while playing.
    @ObservationIgnored private var source: AVAudioSourceNode?
    /// A fade-out in progress.
    @ObservationIgnored private var fadeTask: Task<Void, Never>?

    /// Creates a silent player.
    init() {}

    /// Whether the engine is running (for tests).
    var isEngineRunning: Bool {
        // Running means it exists and runs.
        engine?.isRunning ?? false
    }

    /// Plays a sound, replacing the one playing.
    /// - Parameter sound: The sound.
    func play(_ sound: FocusSound) {
        // Already playing it: nothing to do.
        guard playing != sound || engine == nil else { return }
        // Stop the old one at once.
        tearDown()
        // A fresh engine.
        let engine = AVAudioEngine()
        // The output's sample rate, so no resampling is needed.
        let rate = engine.outputNode.outputFormat(forBus: 0).sampleRate
        // Mono float at that rate (fall back to 48 kHz when the device reports none).
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate > 0 ? rate : 48_000, channels: 1)
        else { return }
        // The synth, owned by the render block from here on.
        let synth = NoiseSynth(sound: sound, sampleRate: format.sampleRate)
        // The node that asks the synth for samples on the audio thread.
        let source = AVAudioSourceNode(format: format) { _, _, frameCount, bufferList in
            // The output buffers.
            let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
            // Fill the first (only) channel.
            if let data = buffers.first?.mData?.assumingMemoryBound(to: Float.self) {
                // Render the samples.
                synth.render(into: data, count: Int(frameCount))
            }
            // Success.
            return noErr
        }
        // Attach the node.
        engine.attach(source)
        // Into the main mixer.
        engine.connect(source, to: engine.mainMixerNode, format: format)
        // The current volume.
        source.volume = Float(min(1, max(0, volume)))
        // Start; a failure (no output device) leaves it silent.
        do {
            // Start rendering.
            try engine.start()
        } catch {
            // Nothing to play through.
            return
        }
        // Keep the engine.
        self.engine = engine
        // And the node.
        self.source = source
        // Remember what plays.
        playing = sound
    }

    /// Fades the sound out over half a second, then releases the engine.
    func stop() {
        // Nothing playing: make sure it's all torn down.
        guard let source, fadeTask == nil else {
            // Release whatever is left.
            if engine != nil && fadeTask == nil { tearDown() }
            // Done.
            return
        }
        // Report silence at once.
        playing = nil
        // The volume to fade from.
        let start = source.volume
        // Fade in ten steps.
        fadeTask = Task { @MainActor [weak self] in
            // Ten steps of 50 ms.
            for step in 1...10 {
                // Wait a step.
                try? await Task.sleep(for: .milliseconds(50))
                // Cancelled by a new play: stop fading.
                guard !Task.isCancelled else { return }
                // Lower the volume.
                source.volume = start * Float(10 - step) / 10
            }
            // Release the engine.
            self?.tearDown()
        }
    }

    /// Stops everything at once and releases the engine.
    func tearDown() {
        // No fade.
        fadeTask?.cancel()
        // Forget it.
        fadeTask = nil
        // Stop rendering and release the output device.
        engine?.stop()
        // Drop the node.
        source = nil
        // Drop the engine.
        engine = nil
        // Silent.
        playing = nil
    }
}
