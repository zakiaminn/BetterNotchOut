// CoreAudio provides process taps and aggregate devices.
import CoreAudio
// Foundation provides Data, UUID and DispatchQueue.
import Foundation

/// A short mono recording held in memory.
public struct AudioClip: Equatable, Sendable {
    /// Samples from -1 to 1.
    public let samples: [Float]
    /// Samples per second.
    public let sampleRate: Double

    /// Creates a clip.
    /// - Parameters:
    ///   - samples: The samples.
    ///   - sampleRate: The rate.
    public init(samples: [Float], sampleRate: Double) {
        // The samples.
        self.samples = samples
        // The rate.
        self.sampleRate = sampleRate
    }

    /// Its length in seconds.
    public var duration: Double {
        // Samples over rate.
        sampleRate > 0 ? Double(samples.count) / sampleRate : 0
    }

    /// Whether it's all (near) silence.
    public var isSilent: Bool {
        // No sample above -60 dB.
        !samples.contains { abs($0) > 0.001 }
    }

    /// The clip as a 16-bit mono WAV file.
    public func wavData() -> Data {
        // The rate as a whole number.
        let rate = UInt32(max(1, sampleRate.rounded()))
        // Bytes of samples.
        let dataSize = UInt32(samples.count * 2)
        // The file.
        var data = Data(capacity: 44 + Int(dataSize))
        // Appends a little-endian integer.
        func append<T: FixedWidthInteger>(_ value: T) {
            // Little-endian bytes.
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        // RIFF header.
        data.append(contentsOf: Array("RIFF".utf8))
        // File size after this field.
        append(UInt32(36) + dataSize)
        // Format.
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        // The format chunk's size.
        append(UInt32(16))
        // PCM.
        append(UInt16(1))
        // Mono.
        append(UInt16(1))
        // The rate.
        append(rate)
        // Bytes per second.
        append(rate * 2)
        // Bytes per frame.
        append(UInt16(2))
        // Bits per sample.
        append(UInt16(16))
        // The data chunk.
        data.append(contentsOf: Array("data".utf8))
        // Its size.
        append(dataSize)
        // Each sample, clamped and scaled.
        for sample in samples {
            // To 16 bits.
            append(Int16(max(-1, min(1, sample)) * Float(Int16.max)))
        }
        // Done.
        return data
    }
}

/// Records short clips of what the Mac plays.
public protocol AudioClipRecording: Sendable {
    /// Records a clip.
    /// - Parameter seconds: How long.
    func record(seconds: Double) async throws -> AudioClip
}

/// Records what the Mac plays through a private global process tap that leaves playback
/// audible (macOS 14.4+). Needs System Audio Recording; while it's denied the clip is silent.
public struct SystemAudioClipRecorder: AudioClipRecording {
    /// Creates a recorder.
    public init() {}

    /// Records a clip, then removes the tap.
    /// - Parameter seconds: How long (capped at 30).
    public func record(seconds: Double) async throws -> AudioClip {
        // Process taps settled in macOS 14.4.
        guard #available(macOS 14.4, *) else { throw ProcessTapError.unsupported }
        // The session.
        let session = ClipSession(seconds: min(max(seconds, 1), 30))
        // Wait for it to fill (or fail); cancelling the task stops it.
        return try await withTaskCancellationHandler {
            // Start and wait.
            try await session.run()
        } onCancel: {
            // Stop early.
            session.cancel()
        }
    }
}

/// One recording: tap, input-only aggregate device and callback. Its state is touched only on
/// its own queue.
@available(macOS 14.4, *)
private final class ClipSession: @unchecked Sendable {
    /// How long to record.
    let seconds: Double
    /// The queue Core Audio calls back on.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.clip", qos: .userInitiated)
    /// The tap.
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    /// The device.
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    /// The callback.
    private var procID: AudioDeviceIOProcID?
    /// Samples so far.
    private var samples: [Float] = []
    /// How many are wanted.
    private var wanted = 0
    /// The rate.
    private var sampleRate: Double = 48_000
    /// Who's waiting.
    private var continuation: CheckedContinuation<AudioClip, Error>?

    /// Creates a session.
    /// - Parameter seconds: How long to record.
    init(seconds: Double) {
        // Keep it.
        self.seconds = seconds
    }

    /// Starts recording and waits for the clip.
    func run() async throws -> AudioClip {
        // Wait for the callback to finish it.
        try await withCheckedThrowingContinuation { continuation in
            // Everything on the queue.
            queue.async {
                // Keep the waiter.
                self.continuation = continuation
                // Start.
                do {
                    // Tap, device and callback.
                    try self.start()
                } catch {
                    // Report.
                    self.finish(.failure(error))
                }
            }
        }
    }

    /// Stops early; the waiter gets a cancellation error and the samples are dropped.
    func cancel() {
        // On the queue.
        queue.async {
            // Remove everything and report the cancellation.
            self.finish(.failure(CancellationError()))
        }
    }

    /// Creates the tap, device and callback (on the queue).
    private func start() throws {
        // Everything playing, excluding nothing.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        // Only this app sees it.
        description.isPrivate = true
        // Playback stays audible.
        description.muteBehavior = .unmuted
        // Named for Audio MIDI Setup's lists.
        description.name = "BetterNotchOut song ID"
        // Create it.
        var tap = AudioObjectID(kAudioObjectUnknown)
        // Ask Core Audio.
        try Self.check(AudioHardwareCreateProcessTap(description, &tap))
        // Keep it.
        tapID = tap
        // The device.
        let properties: [String: Any] = [
            // Its name.
            kAudioAggregateDeviceNameKey: "BetterNotchOut song ID",
            // A fresh UID.
            kAudioAggregateDeviceUIDKey: "io.github.zakiaminn.betternotchout.songid.\(UUID().uuidString)",
            // Only this app sees it.
            kAudioAggregateDeviceIsPrivateKey: true,
            // The tap starts with the device.
            kAudioAggregateDeviceTapAutoStartKey: true,
            // The tap as input.
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        // Create it.
        var device = AudioObjectID(kAudioObjectUnknown)
        // Ask Core Audio.
        try Self.check(AudioHardwareCreateAggregateDevice(properties as CFDictionary, &device))
        // Keep it.
        deviceID = device
        // Its rate.
        sampleRate = CoreAudioHardware.value(device, selector: kAudioDevicePropertyNominalSampleRate) ?? 48_000
        // How many samples.
        wanted = Int(seconds * sampleRate)
        // Room for them.
        samples.reserveCapacity(wanted)
        // The callback.
        var proc: AudioDeviceIOProcID?
        // Called on the queue.
        try Self.check(
            AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [weak self] _, input, _, _, _ in
                // Collect.
                self?.receive(input)
            })
        // Keep it.
        procID = proc
        // Start.
        try Self.check(AudioDeviceStart(device, proc))
    }

    /// Mixes the buffers to mono and stops when full (on the queue).
    /// - Parameter input: The tap's buffers.
    private func receive(_ input: UnsafePointer<AudioBufferList>) {
        // Already done.
        guard continuation != nil else { return }
        // The buffers.
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // Their layout.
        let layout = SampleLayout(buffers)
        // Nothing.
        guard layout.channels > 0 else { return }
        // Each frame.
        for frame in 0..<layout.frames where samples.count < wanted {
            // The sum of every channel.
            var sum: Float = 0
            // Each channel.
            for channel in 0..<layout.channels { sum += layout.sample(buffers, frame: frame, channel: channel) }
            // The average.
            samples.append(sum / Float(layout.channels))
        }
        // Full.
        if samples.count >= wanted { finish(.success(AudioClip(samples: samples, sampleRate: sampleRate))) }
    }

    /// Removes everything and hands back the result (on the queue).
    /// - Parameter result: The clip or the error.
    private func finish(_ result: Result<AudioClip, Error>) {
        // The callback and device.
        if deviceID != kAudioObjectUnknown {
            // The callback.
            if let procID {
                // Stop.
                AudioDeviceStop(deviceID, procID)
                // Remove.
                AudioDeviceDestroyIOProcID(deviceID, procID)
            }
            // The device.
            AudioHardwareDestroyAggregateDevice(deviceID)
        }
        // The tap.
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        // Forget them.
        procID = nil
        // Forget.
        deviceID = AudioObjectID(kAudioObjectUnknown)
        // Forget.
        tapID = AudioObjectID(kAudioObjectUnknown)
        // Hand it back once.
        continuation?.resume(with: result)
        // Done.
        continuation = nil
        // Drop the samples.
        samples = []
    }

    /// Throws for a failed Core Audio status.
    /// - Parameter status: The status.
    private static func check(_ status: OSStatus) throws {
        // Anything but success.
        if status != noErr { throw ProcessTapError.coreAudio(status) }
    }
}

/// Clips held in memory, for tests: nothing is recorded.
public struct MemoryClipRecorder: AudioClipRecording {
    /// What every recording returns.
    public let clip: AudioClip

    /// Creates a recorder.
    /// - Parameter clip: The clip to hand back.
    public init(_ clip: AudioClip) {
        // Store it.
        self.clip = clip
    }

    /// Hands back the clip.
    /// - Parameter seconds: Ignored.
    public func record(seconds: Double) async throws -> AudioClip {
        // As set.
        clip
    }
}
