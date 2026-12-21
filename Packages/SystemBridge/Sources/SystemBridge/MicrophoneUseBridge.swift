// AppKit names the apps behind the processes.
import AppKit
// CoreAudio lists the processes that record.
import CoreAudio
// Foundation provides process IDs.
import Foundation

/// An app that records from a microphone right now.
public struct MicrophoneUser: Equatable, Hashable, Sendable {
    /// The app's process; for a helper (a browser's audio process), the app it works for.
    public let processID: pid_t
    /// The app's bundle ID, or empty.
    public let bundleID: String
    /// The app's name, or empty.
    public let name: String
    /// It plays sound at the same time, as calls do and dictation doesn't.
    public let isPlaying: Bool

    /// Creates a user.
    /// - Parameters:
    ///   - processID: The app's process.
    ///   - bundleID: Its bundle ID.
    ///   - name: Its name.
    ///   - isPlaying: Whether it plays too.
    public init(processID: pid_t, bundleID: String, name: String = "", isPlaying: Bool = false) {
        // Kept.
        self.processID = processID
        // Kept.
        self.bundleID = bundleID
        // Kept.
        self.name = name
        // Kept.
        self.isPlaying = isPlaying
    }
}

/// Says which apps record from a microphone. Never records anything itself and needs no permission.
@MainActor
public protocol MicrophoneUseWatching: AnyObject {
    /// The apps recording now, except this one.
    func users() -> [MicrophoneUser]
    /// Calls `handler` when an app starts or stops recording.
    /// - Parameter handler: Runs on the main actor.
    func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation
}

/// Microphone use from Core Audio's process list (macOS 14.4+; earlier versions list nobody).
@MainActor
public final class CoreAudioMicrophoneUse: MicrophoneUseWatching {
    /// Creates a watcher.
    public init() {}

    /// The apps recording now, except this one.
    public func users() -> [MicrophoneUser] {
        // Process objects arrived with taps.
        guard #available(macOS 14.4, *) else { return [] }
        // The objects.
        let ids: [AudioObjectID] = CoreAudioHardware.array(
            AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyProcessObjectList)
        // This app's own process.
        let ownProcess = ProcessInfo.processInfo.processIdentifier
        // Who plays: the app and its helpers can be different processes.
        var playing: Set<pid_t> = []
        // Who records, with Core Audio's name for each.
        var recording: [pid_t: String] = [:]
        // Each process.
        for id in ids {
            // What it does.
            let records: UInt32 = CoreAudioHardware.value(id, selector: kAudioProcessPropertyIsRunningInput) ?? 0
            // And the other way.
            let plays: UInt32 = CoreAudioHardware.value(id, selector: kAudioProcessPropertyIsRunningOutput) ?? 0
            // Most do neither.
            guard records != 0 || plays != 0,
                let process: pid_t = CoreAudioHardware.value(id, selector: kAudioProcessPropertyPID),
                process != ownProcess
            else { continue }
            // The app a helper works for.
            let owner = ProcessOwnerBridge.owner(of: process)
            // Our own helpers don't count.
            guard owner != ownProcess else { continue }
            // Plays.
            if plays != 0 { playing.insert(owner) }
            // Records.
            if records != 0 {
                // Its name in case it's no app.
                recording[owner] = CoreAudioHardware.string(id, selector: kAudioProcessPropertyBundleID) ?? ""
            }
        }
        // Each app once, in a steady order.
        return recording.sorted { $0.key < $1.key }.map { process, listedID in
            // The app, when it is one.
            let app = NSRunningApplication(processIdentifier: process)
            // Described.
            return MicrophoneUser(
                processID: process, bundleID: app?.bundleIdentifier ?? listedID, name: app?.localizedName ?? "",
                isPlaying: playing.contains(process))
        }
    }

    /// Reports apps starting and stopping to record.
    /// - Parameter handler: Runs on the main actor.
    public func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation {
        // Nothing to watch before 14.4.
        guard #available(macOS 14.4, *) else { return AudioObservation {} }
        // Per-process watches, rebuilt when the list changes.
        let watch = RecordingWatch(handler: handler)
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

/// Watches each process's "recording" flag.
@MainActor
private final class RecordingWatch {
    /// Called on each change.
    let handler: @MainActor () -> Void
    /// The current watches, by process object.
    var observations: [AudioObjectID: AudioObservation] = [:]

    /// Creates a watch.
    /// - Parameter handler: Called on each change.
    init(handler: @escaping @MainActor () -> Void) {
        // Kept.
        self.handler = handler
    }

    /// Watches the processes there are now, leaving known ones alone.
    func rebuild() {
        // The objects.
        let ids: [AudioObjectID] = CoreAudioHardware.array(
            AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyProcessObjectList)
        // Gone ones.
        for (id, observation) in observations where !ids.contains(id) {
            // Stopped.
            observation.cancel()
            // Forgotten.
            observations[id] = nil
        }
        // New ones.
        for id in ids where observations[id] == nil {
            // Their recording flag; playing alone is no news here.
            observations[id] = CoreAudioHardware.listen(
                id, selector: kAudioProcessPropertyIsRunningInput, scope: kAudioObjectPropertyScopeGlobal
            ) { [weak self] in self?.handler() }
        }
    }

    /// Stops watching.
    func cancel() {
        // Each one.
        for observation in observations.values { observation.cancel() }
        // Forget them.
        observations = [:]
    }
}

/// Finds the app a helper process works for: a browser records through a helper of its own, and
/// Safari through a process of macOS's that belongs to no one app by name.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.ProcessOwner.disabled -bool YES`;
/// helpers then count as themselves.
public enum ProcessOwnerBridge {
    /// The bridge's kill switch (`SystemBridge.ProcessOwner.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "ProcessOwner")
    /// `responsibility_get_pid_responsible_for_pid`, part of every macOS process but not of the SDK.
    private typealias OwnerFunction = @convention(c) (pid_t) -> pid_t
    /// The call, looked up once; nil when macOS no longer has it.
    private static let ownerOf: OwnerFunction? = {
        // Among everything that's loaded (RTLD_DEFAULT).
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid")
        else { return nil }
        // Its signature hasn't changed since macOS 10.14.
        return unsafeBitCast(symbol, to: OwnerFunction.self)
    }()

    /// The app a process works for; itself when unknown.
    /// - Parameters:
    ///   - process: The process.
    ///   - defaults: Where the kill switch is.
    public static func owner(of process: pid_t, defaults: UserDefaults = .standard) -> pid_t {
        // Switched off, or missing.
        guard !killSwitch.isEngaged(in: defaults), let ownerOf else { return process }
        // Ask.
        let owner = ownerOf(process)
        // Failures are negative.
        return owner > 0 ? owner : process
    }
}

/// Microphone use a test makes up.
@MainActor
public final class MemoryMicrophoneUse: MicrophoneUseWatching {
    /// Who records.
    public var list: [MicrophoneUser] {
        // Tell the watchers.
        didSet { for handler in handlers.values { handler() } }
    }
    /// The watchers.
    private var handlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates the double.
    /// - Parameter list: Who records.
    public init(_ list: [MicrophoneUser] = []) {
        // Kept.
        self.list = list
    }

    /// How many watch.
    public var observerCount: Int {
        // Counted.
        handlers.count
    }

    /// As set.
    public func users() -> [MicrophoneUser] {
        // The list.
        list
    }

    /// Remembers a watcher.
    /// - Parameter handler: Called on each change.
    public func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation {
        // Its key.
        let key = UUID()
        // Kept.
        handlers[key] = handler
        // Cancelling removes it.
        return AudioObservation { [weak self] in self?.handlers[key] = nil }
    }
}
