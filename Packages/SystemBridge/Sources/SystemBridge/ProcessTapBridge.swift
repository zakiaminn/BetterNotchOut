// CoreAudio provides process taps and aggregate devices.
import CoreAudio
// Foundation provides UUID and DispatchQueue.
import Foundation
// os provides the unfair lock shared with the audio thread.
import os

/// An app that plays (or has played) audio, as Core Audio lists it.
public struct AudioProcess: Identifiable, Equatable, Sendable {
    /// Core Audio's object for the process.
    public let id: AudioObjectID
    /// Its process ID.
    public let pid: pid_t
    /// Its bundle ID, or empty for helpers without one.
    public let bundleID: String
    /// Whether it's sending audio out now.
    public let isPlaying: Bool

    /// Creates a process description.
    /// - Parameters:
    ///   - id: Core Audio's object.
    ///   - pid: The process ID.
    ///   - bundleID: The bundle ID.
    ///   - isPlaying: Whether it's playing.
    public init(id: AudioObjectID, pid: pid_t, bundleID: String, isPlaying: Bool) {
        // Each field.
        self.id = id
        // The PID.
        self.pid = pid
        // The bundle.
        self.bundleID = bundleID
        // Playing.
        self.isPlaying = isPlaying
    }
}

/// Lists the processes Core Audio knows and reports changes.
@MainActor
public protocol AudioProcessListing: AnyObject {
    /// Every audio process except this app.
    func processes() -> [AudioProcess]
    /// Calls `handler` when processes come, go, start or stop playing.
    /// - Parameter handler: Runs on the main actor.
    func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation
}

/// One app's audio, rerouted through the mixer.
@MainActor
public protocol AppAudioRoute: AnyObject {
    /// Changes the volume and EQ (takes effect within one buffer).
    /// - Parameter mix: The new mix.
    func update(_ mix: AudioMix)
    /// Removes the tap and device; the app plays normally again.
    func stop()
}

/// Starts routes.
@MainActor
public protocol AppAudioRouting: AnyObject {
    /// Taps an app (muting its normal output) and plays it through the mix to a device.
    /// - Parameters:
    ///   - process: The app.
    ///   - outputUID: The device to play to.
    ///   - mix: Its volume and EQ.
    func start(_ process: AudioProcess, outputUID: String, mix: AudioMix) throws -> any AppAudioRoute
}

/// Why a tap couldn't start.
public enum ProcessTapError: Error, Equatable, Sendable {
    /// Older than macOS 14.4.
    case unsupported
    /// A Core Audio call failed with this status.
    case coreAudio(OSStatus)
}

/// Audio processes from Core Audio (macOS 14.4+).
@MainActor
public final class CoreAudioProcessList: AudioProcessListing {
    /// Creates a list.
    public init() {}

    /// Every audio process except this app.
    public func processes() -> [AudioProcess] {
        // Process objects arrived with taps.
        guard #available(macOS 14.4, *) else { return [] }
        // The objects.
        let ids: [AudioObjectID] = CoreAudioHardware.array(
            AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyProcessObjectList)
        // This app's PID.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Each one described.
        return ids.compactMap { id in
            // Its PID.
            guard let pid: pid_t = CoreAudioHardware.value(id, selector: kAudioProcessPropertyPID), pid != ownPID else {
                // Unreadable, or this app.
                return nil
            }
            // Its bundle ID.
            let bundleID = CoreAudioHardware.string(id, selector: kAudioProcessPropertyBundleID) ?? ""
            // Whether it's playing.
            let running: UInt32 = CoreAudioHardware.value(id, selector: kAudioProcessPropertyIsRunningOutput) ?? 0
            // Describe it.
            return AudioProcess(id: id, pid: pid, bundleID: bundleID, isPlaying: running != 0)
        }
    }

    /// Reports the list changing and each process starting or stopping.
    /// - Parameter handler: Runs on the main actor.
    public func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation {
        // Nothing to watch before 14.4.
        guard #available(macOS 14.4, *) else { return AudioObservation {} }
        // Per-process watches, rebuilt when the list changes.
        let watch = ProcessWatch(handler: handler)
        // The list.
        let list = CoreAudioHardware.listen(
            AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyProcessObjectList,
            scope: kAudioObjectPropertyScopeGlobal
        ) { [weak watch] in
            // Rewatch, then tell.
            watch?.rebuild()
            // Tell.
            handler()
        }
        // The first set.
        watch.rebuild()
        // Cancelling stops both.
        return AudioObservation {
            // The list.
            list.cancel()
            // The processes.
            watch.cancel()
        }
    }
}

/// Watches each process's "playing" flag.
@MainActor
private final class ProcessWatch {
    /// Called on each change.
    let handler: @MainActor () -> Void
    /// The current watches.
    var observations: [AudioObservation] = []

    /// Creates a watch.
    /// - Parameter handler: Called on each change.
    init(handler: @escaping @MainActor () -> Void) {
        // Keep it.
        self.handler = handler
    }

    /// Watches the current processes.
    func rebuild() {
        // Drop the old ones.
        cancel()
        // The objects.
        let ids: [AudioObjectID] = CoreAudioHardware.array(
            AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyProcessObjectList)
        // Each one's flag.
        observations = ids.map { id in
            // Its playing flag.
            CoreAudioHardware.listen(
                id, selector: kAudioProcessPropertyIsRunningOutput, scope: kAudioObjectPropertyScopeGlobal
            ) {
                [weak self] in self?.handler()
            }
        }
    }

    /// Stops watching.
    func cancel() {
        // Each one.
        for observation in observations {
            // Stop it.
            observation.cancel()
        }
        // Forget them.
        observations = []
    }
}

/// Routes apps through private process taps and private aggregate devices (macOS 14.4+).
///
/// Each route taps one app with "muted when tapped", so the app is heard only through the mix,
/// and plays the mixed audio to one output device. Both the tap and the device are private to
/// this app, and Core Audio removes them when the app quits, so nothing outlives it.
@MainActor
public final class ProcessTapRouter: AppAudioRouting {
    /// Creates a router.
    public init() {}

    /// Starts a route.
    /// - Parameters:
    ///   - process: The app.
    ///   - outputUID: The device to play to.
    ///   - mix: Its volume and EQ.
    public func start(_ process: AudioProcess, outputUID: String, mix: AudioMix) throws -> any AppAudioRoute {
        // Process taps arrived in macOS 14.2 and settled in 14.4.
        guard #available(macOS 14.4, *) else { throw ProcessTapError.unsupported }
        // The engine.
        let engine = ProcessTapEngine(process: process.id, outputUID: outputUID, mix: mix)
        // Start it (it cleans up after itself on failure).
        try engine.start()
        // Running.
        return ProcessTapRoute(engine: engine)
    }
}

/// The main-actor face of a running engine.
@available(macOS 14.4, *)
private final class ProcessTapRoute: AppAudioRoute {
    /// The engine.
    private let engine: ProcessTapEngine

    /// Wraps a started engine.
    /// - Parameter engine: The engine.
    init(engine: ProcessTapEngine) {
        // Keep it.
        self.engine = engine
    }

    /// Changes the mix.
    /// - Parameter mix: The new mix.
    func update(_ mix: AudioMix) {
        // Forward.
        engine.update(mix)
    }

    /// Stops the engine.
    func stop() {
        // Forward.
        engine.stop()
    }
}

/// One route's tap, aggregate device and I/O callback. Not tied to an actor: Core Audio calls
/// its callback on the engine's own queue, and only that queue touches the processor.
@available(macOS 14.4, *)
private final class ProcessTapEngine: @unchecked Sendable {
    /// Most frames one callback handles (larger buffers are cut to this).
    static let maximumFrames = 8_192
    /// Most channels handled.
    static let maximumChannels = 8

    /// The app's Core Audio object.
    private let process: AudioObjectID
    /// The output device's UID.
    private let outputUID: String
    /// The mix, shared with the audio queue.
    private let mix: OSAllocatedUnfairLock<AudioMix>
    /// The queue Core Audio calls back on; the processor and scratch are touched only there.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.mixer", qos: .userInteractive)
    /// The tap.
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    /// The aggregate device.
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    /// The I/O callback.
    private var procID: AudioDeviceIOProcID?
    /// The filters and volume (audio queue only).
    private var processor = MixProcessor()
    /// Processed samples, per channel (audio queue only).
    private var scratch: [[Float]] = []
    /// The device's sample rate.
    private var sampleRate: Double = 48_000

    /// Creates a stopped route.
    /// - Parameters:
    ///   - process: The app's Core Audio object.
    ///   - outputUID: The device to play to.
    ///   - mix: The starting mix.
    init(process: AudioObjectID, outputUID: String, mix: AudioMix) {
        // Keep each.
        self.process = process
        // The device.
        self.outputUID = outputUID
        // Shared with the audio queue.
        self.mix = OSAllocatedUnfairLock(initialState: mix)
    }

    /// Creates the tap and device and starts playing.
    func start() throws {
        // The app's audio, mixed to stereo.
        let description = CATapDescription(stereoMixdownOfProcesses: [process])
        // Only this app sees it.
        description.isPrivate = true
        // The app is heard only through the mix.
        description.muteBehavior = .mutedWhenTapped
        // Named for Audio MIDI Setup's lists.
        description.name = "BetterNotchOut mixer"
        // Create it.
        var tap = AudioObjectID(kAudioObjectUnknown)
        // Ask Core Audio.
        try Self.check(AudioHardwareCreateProcessTap(description, &tap))
        // Keep it.
        tapID = tap
        // Clean up if anything below fails.
        do {
            // The device: the output plus the tap.
            deviceID = try Self.makeDevice(outputUID: outputUID, tapUID: description.uuid.uuidString)
            // Its rate.
            sampleRate = CoreAudioHardware.value(deviceID, selector: kAudioDevicePropertyNominalSampleRate) ?? 48_000
            // Room for the work (before the callback can run).
            prepare()
            // The callback.
            var proc: AudioDeviceIOProcID?
            // Called on our queue with the tap's input and the device's output.
            try Self.check(
                AudioDeviceCreateIOProcIDWithBlock(&proc, deviceID, queue) { [weak self] _, input, _, output, _ in
                    // Mix.
                    self?.render(input, into: output)
                })
            // Keep it.
            procID = proc
            // Start.
            try Self.check(AudioDeviceStart(deviceID, proc))
        } catch {
            // Undo.
            stop()
            // Report.
            throw error
        }
    }

    /// Changes the mix.
    /// - Parameter mix: The new mix.
    func update(_ mix: AudioMix) {
        // Shared with the audio queue.
        self.mix.withLock { $0 = mix }
    }

    /// Removes the callback, device and tap.
    func stop() {
        // The device and its callback.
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
        // The tap (the app is heard normally again).
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        // Forget the callback.
        procID = nil
        // Forget the device.
        deviceID = AudioObjectID(kAudioObjectUnknown)
        // Forget the tap.
        tapID = AudioObjectID(kAudioObjectUnknown)
    }

    /// Allocates the processor's state and scratch space.
    private func prepare() {
        // Stereo taps; room for more.
        processor.prepare(channels: 2)
        // Per channel.
        scratch = Array(repeating: Array(repeating: 0, count: Self.maximumFrames), count: 2)
    }

    /// Mixes the tap's samples into the output buffers.
    /// - Parameters:
    ///   - input: The tap's buffers.
    ///   - output: The device's buffers.
    private func render(_ input: UnsafePointer<AudioBufferList>, into output: UnsafeMutablePointer<AudioBufferList>) {
        // The output buffers.
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        // Silence first, so anything not written is quiet.
        for buffer in outputs {
            // Zero it.
            if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) }
        }
        // The input buffers.
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        // The tap's layout.
        let inLayout = SampleLayout(inputs)
        // The output's layout.
        let outLayout = SampleLayout(outputs)
        // Nothing to do.
        guard inLayout.channels > 0, outLayout.channels > 0 else { return }
        // Frames to handle.
        let frames = min(inLayout.frames, outLayout.frames, Self.maximumFrames)
        // The latest mix (keep the last one if the main thread holds the lock right now).
        if let current = mix.withLockIfAvailable({ $0 }) { processor.update(current, sampleRate: sampleRate) }
        // Channels to process.
        let channels = min(inLayout.channels, scratch.count)
        // Filter each tap channel into scratch.
        for channel in 0..<channels {
            // Each frame.
            for frame in 0..<frames {
                // Through the mix.
                scratch[channel][frame] = processor.process(
                    inLayout.sample(inputs, frame: frame, channel: channel), channel: channel)
            }
        }
        // Each output channel takes a tap channel (left, right, left, right…).
        for channel in 0..<min(outLayout.channels, Self.maximumChannels) {
            // Its source.
            let source = channel % channels
            // Each frame.
            for frame in 0..<frames {
                // Write it.
                outLayout.write(scratch[source][frame], to: outputs, frame: frame, channel: channel)
            }
        }
    }

    /// Throws for a failed Core Audio status.
    /// - Parameter status: The status.
    private static func check(_ status: OSStatus) throws {
        // Anything but success.
        if status != noErr { throw ProcessTapError.coreAudio(status) }
    }

    /// Creates a private aggregate device: the output device, with the tap as its input.
    /// - Parameters:
    ///   - outputUID: The output device's UID.
    ///   - tapUID: The tap's UUID string.
    private static func makeDevice(outputUID: String, tapUID: String) throws -> AudioObjectID {
        // The description.
        let description: [String: Any] = [
            // Its name.
            kAudioAggregateDeviceNameKey: "BetterNotchOut mixer",
            // A fresh UID each time.
            kAudioAggregateDeviceUIDKey: "io.github.zakiaminn.betternotchout.mixer.\(UUID().uuidString)",
            // The output device sets the clock.
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            // Only this app sees it (and Core Audio removes it when the app quits).
            kAudioAggregateDeviceIsPrivateKey: true,
            // Side by side, not stacked.
            kAudioAggregateDeviceIsStackedKey: false,
            // The tap starts with the device.
            kAudioAggregateDeviceTapAutoStartKey: true,
            // The output device.
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            // The tap as input.
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: tapUID, kAudioSubTapDriftCompensationKey: true]],
        ]
        // The new device.
        var device = AudioObjectID(kAudioObjectUnknown)
        // Ask Core Audio.
        try check(AudioHardwareCreateAggregateDevice(description as CFDictionary, &device))
        // Made.
        return device
    }
}

/// Where each channel's samples sit in a buffer list of 32-bit floats: one interleaved buffer,
/// or one buffer per channel (or a mix of both).
struct SampleLayout {
    /// Total channels.
    let channels: Int
    /// Frames (the smallest across buffers).
    let frames: Int
    /// For each channel: its buffer and its place within a frame.
    private let places: [(buffer: Int, offset: Int, stride: Int)]

    /// Reads a buffer list's layout.
    /// - Parameter list: The buffers.
    init(_ list: UnsafeMutableAudioBufferListPointer) {
        // Each channel's place.
        var places: [(Int, Int, Int)] = []
        // The fewest frames in any buffer.
        var frames = Int.max
        // Each buffer.
        for (index, buffer) in list.enumerated() {
            // Its channels.
            let count = Int(buffer.mNumberChannels)
            // Empty buffers are skipped.
            guard count > 0, buffer.mData != nil else { continue }
            // Its frames.
            frames = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / count)
            // Each channel in it.
            for offset in 0..<count { places.append((index, offset, count)) }
        }
        // Store.
        self.places = places
        // Count.
        channels = places.count
        // No buffers means no frames.
        self.frames = places.isEmpty ? 0 : frames
    }

    /// Reads one sample.
    /// - Parameters:
    ///   - list: The buffers.
    ///   - frame: The frame.
    ///   - channel: The channel.
    @inline(__always)
    func sample(_ list: UnsafeMutableAudioBufferListPointer, frame: Int, channel: Int) -> Float {
        // Its place.
        let place = places[channel]
        // The data (checked non-nil when the layout was read).
        guard let data = list[place.buffer].mData else { return 0 }
        // The sample.
        return data.assumingMemoryBound(to: Float.self)[frame * place.stride + place.offset]
    }

    /// Writes one sample.
    /// - Parameters:
    ///   - value: The sample.
    ///   - list: The buffers.
    ///   - frame: The frame.
    ///   - channel: The channel.
    @inline(__always)
    func write(_ value: Float, to list: UnsafeMutableAudioBufferListPointer, frame: Int, channel: Int) {
        // Its place.
        let place = places[channel]
        // The data.
        guard let data = list[place.buffer].mData else { return }
        // Write it.
        data.assumingMemoryBound(to: Float.self)[frame * place.stride + place.offset] = value
    }
}

/// Routes held in memory, for tests: nothing is tapped.
@MainActor
public final class MemoryAudioRouter: AppAudioRouting {
    /// A recorded route.
    public final class Route: AppAudioRoute {
        /// The app.
        public let process: AudioProcess
        /// The device.
        public let outputUID: String
        /// The latest mix.
        public private(set) var mix: AudioMix
        /// Whether it was stopped.
        public private(set) var isStopped = false

        /// Records a route.
        /// - Parameters:
        ///   - process: The app.
        ///   - outputUID: The device.
        ///   - mix: The mix.
        init(process: AudioProcess, outputUID: String, mix: AudioMix) {
            // Each field.
            self.process = process
            // The device.
            self.outputUID = outputUID
            // The mix.
            self.mix = mix
        }

        /// Records a mix change.
        /// - Parameter mix: The new mix.
        public func update(_ mix: AudioMix) {
            // Store it.
            self.mix = mix
        }

        /// Records the stop.
        public func stop() {
            // Stopped.
            isStopped = true
        }
    }

    /// Every route started, in order.
    public private(set) var started: [Route] = []
    /// When set, starting fails with this error.
    public var failure: ProcessTapError?

    /// Creates a router.
    public init() {}

    /// The routes still running.
    public var running: [Route] {
        // Not stopped.
        started.filter { !$0.isStopped }
    }

    /// Records a route.
    /// - Parameters:
    ///   - process: The app.
    ///   - outputUID: The device.
    ///   - mix: The mix.
    public func start(_ process: AudioProcess, outputUID: String, mix: AudioMix) throws -> any AppAudioRoute {
        // A set failure.
        if let failure { throw failure }
        // Record it.
        let route = Route(process: process, outputUID: outputUID, mix: mix)
        // Keep it.
        started.append(route)
        // Running.
        return route
    }
}

/// Processes held in memory, for tests.
@MainActor
public final class MemoryProcessList: AudioProcessListing {
    /// The processes.
    public var list: [AudioProcess] {
        // Tell watchers.
        didSet { for handler in handlers.values { handler() } }
    }
    /// Watchers by key.
    private var handlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates a list.
    /// - Parameter list: The processes.
    public init(_ list: [AudioProcess] = []) {
        // Store them.
        self.list = list
    }

    /// The processes.
    public func processes() -> [AudioProcess] {
        // As set.
        list
    }

    /// Watches the list.
    /// - Parameter handler: Called on each change.
    public func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation {
        // A key.
        let key = UUID()
        // Keep it.
        handlers[key] = handler
        // Cancelling removes it.
        return AudioObservation { [weak self] in self?.handlers[key] = nil }
    }

    /// How many watchers there are.
    public var observerCount: Int {
        // Counted.
        handlers.count
    }
}
