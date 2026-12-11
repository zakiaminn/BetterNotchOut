// CoreAudio provides process taps and aggregate devices.
import CoreAudio
// Foundation provides UUID and DispatchQueue.
import Foundation

/// Listens to everything the Mac plays, through a private Core Audio process tap (macOS 14.2+),
/// and hands mono blocks of samples to a callback on its own queue (MUS-07). The first start asks
/// the user for System Audio Recording; while it's denied the tap delivers silence.
final class SystemAudioTap: @unchecked Sendable {
    /// Why starting failed.
    enum Failure: Error, Equatable {
        /// Older than macOS 14.2.
        case unsupported
        /// A Core Audio call failed with this status.
        case coreAudio(OSStatus)
    }

    /// Samples per block handed to the callback.
    let blockSize: Int
    /// Gets each block of mono samples and the sample rate, on the tap's queue.
    private let onBlock: @Sendable ([Float], Double) -> Void
    /// The queue Core Audio calls back on; all state below is touched only on it or before start.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.audio-tap", qos: .userInitiated)
    /// The tap.
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    /// The aggregate device that reads it.
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    /// The device's I/O callback.
    private var procID: AudioDeviceIOProcID?
    /// Samples collected toward the next block.
    private var pending: [Float] = []
    /// The tap's sample rate.
    private var sampleRate: Double = 48_000

    /// Creates a stopped tap.
    /// - Parameters:
    ///   - blockSize: Samples per block.
    ///   - onBlock: Gets each block and the sample rate, on the tap's queue.
    init(blockSize: Int = 1024, onBlock: @escaping @Sendable ([Float], Double) -> Void) {
        // Store the size.
        self.blockSize = blockSize
        // Store the callback.
        self.onBlock = onBlock
    }

    /// Whether it's running.
    var isRunning: Bool {
        // A callback means running.
        procID != nil
    }

    /// Creates the tap and its device and starts listening.
    func start() throws {
        // Already running.
        guard procID == nil else { return }
        // Process taps arrived in macOS 14.2.
        guard #available(macOS 14.2, *) else { throw Failure.unsupported }
        // Everything playing, mixed to stereo, excluding nothing.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        // Only this app sees it.
        description.isPrivate = true
        // Playback stays audible.
        description.muteBehavior = .unmuted
        // Named for Audio MIDI Setup's lists.
        description.name = "BetterNotchOut visualizer"
        // Create it.
        var tap = AudioObjectID(kAudioObjectUnknown)
        // Ask Core Audio.
        try check(AudioHardwareCreateProcessTap(description, &tap))
        // Keep it.
        tapID = tap
        // Clean up if anything below fails.
        do {
            // The tap's sample rate.
            sampleRate = try Self.tapSampleRate(tap)
            // An aggregate device whose only input is the tap.
            deviceID = try Self.makeAggregateDevice(tapUID: description.uuid.uuidString)
            // The I/O callback.
            var proc: AudioDeviceIOProcID?
            // Called on our queue with each buffer.
            try check(
                AudioDeviceCreateIOProcIDWithBlock(&proc, deviceID, queue) { [weak self] _, input, _, _, _ in
                    // Collect the samples.
                    self?.receive(input)
                })
            // Keep it.
            procID = proc
            // Start the device.
            try check(AudioDeviceStart(deviceID, proc))
        } catch {
            // Undo what was made.
            stop()
            // Report it.
            throw error
        }
    }

    /// Stops listening and destroys the device and the tap.
    func stop() {
        // The device and its callback.
        if deviceID != kAudioObjectUnknown {
            // Stop the callback.
            if let procID {
                // Stop.
                AudioDeviceStop(deviceID, procID)
                // Remove it.
                AudioDeviceDestroyIOProcID(deviceID, procID)
            }
            // Remove the device.
            AudioHardwareDestroyAggregateDevice(deviceID)
        }
        // The tap.
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) {
            // Remove it.
            AudioHardwareDestroyProcessTap(tapID)
        }
        // Forget the callback.
        procID = nil
        // Forget the device.
        deviceID = AudioObjectID(kAudioObjectUnknown)
        // Forget the tap.
        tapID = AudioObjectID(kAudioObjectUnknown)
        // Drop half a block, on the queue that uses it.
        queue.async { [weak self] in self?.pending.removeAll() }
    }

    /// Mixes a buffer list down to mono and hands out full blocks.
    /// - Parameter input: The tap's buffers (32-bit float, interleaved or not).
    private func receive(_ input: UnsafePointer<AudioBufferList>) {
        // Read the buffer list.
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // Nothing to read.
        guard let first = buffers.first, first.mData != nil else { return }
        // Interleaved channels in one buffer, or one buffer per channel.
        let channelsPerBuffer = Int(max(1, first.mNumberChannels))
        // Frames in the buffer.
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / channelsPerBuffer
        // Nothing to read.
        guard frames > 0 else { return }
        // Every channel, from every buffer.
        let totalChannels = Float(buffers.count * channelsPerBuffer)
        // Frame by frame.
        for frame in 0..<frames {
            // The sum of every channel.
            var sum: Float = 0
            // Each buffer.
            for buffer in buffers {
                // Its samples, if any.
                guard let data = buffer.mData else { continue }
                // As floats.
                let samples = data.assumingMemoryBound(to: Float.self)
                // Each channel in it.
                for channel in 0..<channelsPerBuffer { sum += samples[frame * channelsPerBuffer + channel] }
            }
            // The average.
            pending.append(sum / totalChannels)
        }
        // Hand out full blocks.
        while pending.count >= blockSize {
            // One block.
            let block = Array(pending.prefix(blockSize))
            // Keep the rest.
            pending.removeFirst(blockSize)
            // Hand it over.
            onBlock(block, sampleRate)
        }
    }

    /// Throws for a failed Core Audio status.
    /// - Parameter status: The status.
    private func check(_ status: OSStatus) throws {
        // Anything but success.
        if status != noErr { throw Failure.coreAudio(status) }
    }

    /// Reads a tap's sample rate.
    /// - Parameter tap: The tap.
    private static func tapSampleRate(_ tap: AudioObjectID) throws -> Double {
        // The format property.
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat, mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain)
        // The format.
        var format = AudioStreamBasicDescription()
        // Its size.
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        // Read it.
        let status = AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &format)
        // Failed.
        if status != noErr { throw Failure.coreAudio(status) }
        // The rate, or a common default.
        return format.mSampleRate > 0 ? format.mSampleRate : 48_000
    }

    /// Creates a private aggregate device that reads a tap.
    /// - Parameter tapUID: The tap's UUID string.
    private static func makeAggregateDevice(tapUID: String) throws -> AudioObjectID {
        // The device's description.
        let description: [String: Any] = [
            // Its name.
            kAudioAggregateDeviceNameKey: "BetterNotchOut visualizer",
            // A fresh UID each time.
            kAudioAggregateDeviceUIDKey: "io.github.zakiaminn.betternotchout.visualizer.\(UUID().uuidString)",
            // Only this app sees it.
            kAudioAggregateDeviceIsPrivateKey: true,
            // The tap starts with the device.
            kAudioAggregateDeviceTapAutoStartKey: true,
            // The tap is its input.
            kAudioAggregateDeviceTapListKey: [
                [
                    // Which tap.
                    kAudioSubTapUIDKey: tapUID,
                    // Keep it in step with the device's clock.
                    kAudioSubTapDriftCompensationKey: true,
                ]
            ],
        ]
        // The new device.
        var device = AudioObjectID(kAudioObjectUnknown)
        // Ask Core Audio.
        let status = AudioHardwareCreateAggregateDevice(description as CFDictionary, &device)
        // Failed.
        if status != noErr { throw Failure.coreAudio(status) }
        // Made.
        return device
    }
}
