// AVFoundation measures the microphone.
import AVFoundation

/// Measures how loud the microphone is.
@MainActor
protocol MicrophoneMetering: AnyObject {
    /// Starts measuring.
    /// - Parameter onLevel: Receives the level, 0…1, about ten times a second.
    func start(_ onLevel: @escaping @MainActor (Double) -> Void)
    /// Stops measuring.
    func stop()
}

/// Measures through a recorder that throws every sound away. Only used with Microphone access and
/// while a meeting is on the island.
@MainActor
final class RecorderMeter: MicrophoneMetering {
    /// How quiet still counts as silence, in decibels.
    private static let floor: Float = -50

    /// The recorder.
    private var recorder: AVAudioRecorder?
    /// Reads it.
    private var reading: Task<Void, Never>?

    /// Creates an idle meter.
    init() {}

    /// Starts measuring.
    func start(_ onLevel: @escaping @MainActor (Double) -> Void) {
        // Only one.
        stop()
        // Small and uncompressed; it goes nowhere.
        let format: [String: Any] = [
            // Plain samples.
            AVFormatIDKey: kAudioFormatLinearPCM,
            // Enough for a level.
            AVSampleRateKey: 16_000,
            // One channel.
            AVNumberOfChannelsKey: 1,
        ]
        // Into nothing.
        guard let recorder = try? AVAudioRecorder(url: URL(fileURLWithPath: "/dev/null"), settings: format) else {
            // No level then.
            return
        }
        // Levels wanted.
        recorder.isMeteringEnabled = true
        // No microphone, or refused.
        guard recorder.record() else { return }
        // Kept while it runs.
        self.recorder = recorder
        // Ten times a second.
        reading = Task {
            // Until stopped.
            while !Task.isCancelled {
                // Now.
                recorder.updateMeters()
                // Told.
                onLevel(Self.level(recorder.averagePower(forChannel: 0)))
                // A tenth later; macOS may shift it a little.
                try? await Task.sleep(for: .milliseconds(100), tolerance: .milliseconds(20))
            }
        }
    }

    /// Stops measuring.
    func stop() {
        // No more readings.
        reading?.cancel()
        // Forgotten.
        reading = nil
        // The microphone is free.
        recorder?.stop()
        // Let go.
        recorder = nil
    }

    /// A level for the bars.
    /// - Parameter decibels: From -160 (silence) to 0.
    static func level(_ decibels: Float) -> Double {
        // From the floor to full.
        Double(min(max((decibels - floor) / -floor, 0), 1))
    }
}
