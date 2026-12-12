// AudioToolbox provides the virtual main volume property.
import AudioToolbox
// CoreAudio provides the hardware object API.
import CoreAudio
// Foundation provides DispatchQueue and CFString bridging.
import Foundation

/// Whether a device plays sound or records it.
public enum AudioDirection: Sendable, Hashable {
    /// Speakers, headphones, displays.
    case output
    /// Microphones.
    case input

    /// The Core Audio scope for this direction.
    var scope: AudioObjectPropertyScope {
        // Output and input scopes.
        self == .output ? kAudioObjectPropertyScopeOutput : kAudioObjectPropertyScopeInput
    }
}

/// How a device is connected, for its icon.
public enum AudioTransport: Sendable, Hashable {
    /// Built into the Mac.
    case builtIn
    /// Bluetooth (AirPods, speakers).
    case bluetooth
    /// USB.
    case usb
    /// HDMI or DisplayPort (a display's speakers).
    case display
    /// AirPlay.
    case airPlay
    /// An aggregate or virtual device made by software.
    case virtual
    /// Anything else.
    case other

    /// Maps a Core Audio transport type.
    /// - Parameter code: `kAudioDevicePropertyTransportType`'s value.
    init(code: UInt32) {
        // Pick by the four-character code.
        switch code {
        // Built in.
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        // Both Bluetooth kinds.
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: self = .bluetooth
        // USB.
        case kAudioDeviceTransportTypeUSB: self = .usb
        // Display audio.
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: self = .display
        // AirPlay.
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        // Software devices.
        case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeVirtual: self = .virtual
        // The rest.
        default: self = .other
        }
    }

    /// An SF Symbol for an output device of this kind.
    public var outputSymbol: String {
        // Pick by transport.
        switch self {
        // The Mac's speakers.
        case .builtIn: "laptopcomputer"
        // Wireless headphones or speakers.
        case .bluetooth: "headphones"
        // A display.
        case .display: "display"
        // AirPlay.
        case .airPlay: "airplayaudio"
        // Everything else.
        case .usb, .virtual, .other: "hifispeaker"
        }
    }
}

/// One audio device, as Core Audio lists it.
public struct AudioDevice: Identifiable, Equatable, Sendable {
    /// Core Audio's object ID (changes across reboots; use `uid` to remember a device).
    public let id: AudioObjectID
    /// A stable identifier.
    public let uid: String
    /// The name shown to people.
    public let name: String
    /// Whether it has output channels.
    public let hasOutput: Bool
    /// Whether it has input channels.
    public let hasInput: Bool
    /// How it's connected.
    public let transport: AudioTransport

    /// Creates a device description.
    /// - Parameters:
    ///   - id: Core Audio's object ID.
    ///   - uid: The stable identifier.
    ///   - name: The display name.
    ///   - hasOutput: Has output channels.
    ///   - hasInput: Has input channels.
    ///   - transport: How it's connected.
    public init(
        id: AudioObjectID, uid: String, name: String, hasOutput: Bool, hasInput: Bool, transport: AudioTransport
    ) {
        // The object ID.
        self.id = id
        // The stable ID.
        self.uid = uid
        // The name.
        self.name = name
        // Output or not.
        self.hasOutput = hasOutput
        // Input or not.
        self.hasInput = hasInput
        // Transport.
        self.transport = transport
    }

    /// Whether the device works in a direction.
    /// - Parameter direction: Output or input.
    public func supports(_ direction: AudioDirection) -> Bool {
        // The matching flag.
        direction == .output ? hasOutput : hasInput
    }
}

/// Something about the audio hardware a feature can follow.
public enum AudioHardwareChange: Sendable, Hashable {
    /// A device was added or removed.
    case devices
    /// The default device for a direction changed.
    case defaultDevice(AudioDirection)
    /// A device's volume changed.
    case volume(AudioObjectID, AudioDirection)
    /// A device's mute changed.
    case mute(AudioObjectID, AudioDirection)
}

/// A subscription to an audio hardware change; cancel it to stop listening.
@MainActor
public final class AudioObservation {
    /// Removes the listener.
    private var cancelAction: (@MainActor () -> Void)?

    /// Creates a subscription.
    /// - Parameter cancel: Removes the listener.
    public init(cancel: @escaping @MainActor () -> Void) {
        // Keep the action.
        cancelAction = cancel
    }

    /// Stops listening; safe to call more than once.
    public func cancel() {
        // Run once.
        cancelAction?()
        // Forget it.
        cancelAction = nil
    }
}

/// Reads and changes the Mac's audio devices: the list, the defaults, volume and mute.
///
/// Features use this protocol so their tests run against `MemoryAudioHardware` and never touch
/// the real speakers or microphones.
@MainActor
public protocol AudioHardware: AnyObject {
    /// Every device, sorted by name.
    func devices() -> [AudioDevice]
    /// The default device for a direction.
    /// - Parameter direction: Output or input.
    func defaultDevice(_ direction: AudioDirection) -> AudioObjectID?
    /// Makes a device the default.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether Core Audio accepted it.
    @discardableResult func setDefaultDevice(_ id: AudioObjectID, for direction: AudioDirection) -> Bool
    /// A device's volume from 0 to 1, or nil when it has none.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    func volume(of id: AudioObjectID, _ direction: AudioDirection) -> Float?
    /// Whether a device's volume can be changed.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    func canSetVolume(of id: AudioObjectID, _ direction: AudioDirection) -> Bool
    /// Sets a device's volume.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether Core Audio accepted it.
    @discardableResult func setVolume(_ value: Float, of id: AudioObjectID, _ direction: AudioDirection) -> Bool
    /// Whether a device is muted, or nil when it has no mute.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    func isMuted(_ id: AudioObjectID, _ direction: AudioDirection) -> Bool?
    /// Mutes or unmutes a device.
    /// - Parameters:
    ///   - muted: True to mute.
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether Core Audio accepted it.
    @discardableResult func setMuted(_ muted: Bool, _ id: AudioObjectID, _ direction: AudioDirection) -> Bool
    /// Calls `handler` on the main actor whenever the change happens, until cancelled.
    /// - Parameters:
    ///   - change: What to follow.
    ///   - handler: Runs after each change.
    func observe(_ change: AudioHardwareChange, handler: @escaping @MainActor () -> Void) -> AudioObservation
}

/// The real audio hardware, through Core Audio's object API.
@MainActor
public final class CoreAudioHardware: AudioHardware {
    /// Creates the bridge.
    public init() {}

    /// Every device, sorted by name.
    public func devices() -> [AudioDevice] {
        // The system object's device list.
        let ids: [AudioObjectID] = Self.array(
            AudioObjectID(kAudioObjectSystemObject), selector: kAudioHardwarePropertyDevices)
        // Describe each one.
        return ids.compactMap(Self.describe).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The default device for a direction.
    /// - Parameter direction: Output or input.
    public func defaultDevice(_ direction: AudioDirection) -> AudioObjectID? {
        // The system's default device property for that direction.
        let id: AudioObjectID? = Self.value(
            AudioObjectID(kAudioObjectSystemObject), selector: Self.defaultSelector(direction))
        // Zero means none.
        return id == kAudioObjectUnknown ? nil : id
    }

    /// Makes a device the default.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether Core Audio accepted it.
    @discardableResult
    public func setDefaultDevice(_ id: AudioObjectID, for direction: AudioDirection) -> Bool {
        // Write the system's default device property.
        Self.set(id, on: AudioObjectID(kAudioObjectSystemObject), selector: Self.defaultSelector(direction))
    }

    /// A device's volume from 0 to 1, or nil when it has none.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    public func volume(of id: AudioObjectID, _ direction: AudioDirection) -> Float? {
        // The virtual main volume covers every channel, like the menu bar slider.
        let value: Float32? = Self.value(
            id, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: direction.scope)
        // Fall back to the main element's own volume.
        return value ?? Self.value(id, selector: kAudioDevicePropertyVolumeScalar, scope: direction.scope)
    }

    /// Whether a device's volume can be changed.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    public func canSetVolume(of id: AudioObjectID, _ direction: AudioDirection) -> Bool {
        // Either property, if settable.
        Self.isSettable(id, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: direction.scope)
            || Self.isSettable(id, selector: kAudioDevicePropertyVolumeScalar, scope: direction.scope)
    }

    /// Sets a device's volume.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether Core Audio accepted it.
    @discardableResult
    public func setVolume(_ value: Float, of id: AudioObjectID, _ direction: AudioDirection) -> Bool {
        // Keep it within range.
        let clamped = Float32(min(max(value, 0), 1))
        // The virtual main volume, when the device has it.
        if Self.isSettable(id, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: direction.scope)
        {
            // Write it.
            return Self.set(
                clamped, on: id, selector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: direction.scope
            )
        }
        // Else the main element's volume.
        return Self.set(clamped, on: id, selector: kAudioDevicePropertyVolumeScalar, scope: direction.scope)
    }

    /// Whether a device is muted, or nil when it has no mute.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    public func isMuted(_ id: AudioObjectID, _ direction: AudioDirection) -> Bool? {
        // The mute property is a 32-bit flag.
        let flag: UInt32? = Self.value(id, selector: kAudioDevicePropertyMute, scope: direction.scope)
        // Nonzero means muted.
        return flag.map { $0 != 0 }
    }

    /// Mutes or unmutes a device.
    /// - Parameters:
    ///   - muted: True to mute.
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether Core Audio accepted it.
    @discardableResult
    public func setMuted(_ muted: Bool, _ id: AudioObjectID, _ direction: AudioDirection) -> Bool {
        // Write the flag.
        Self.set(UInt32(muted ? 1 : 0), on: id, selector: kAudioDevicePropertyMute, scope: direction.scope)
    }

    /// Calls `handler` on the main actor whenever the change happens, until cancelled.
    /// - Parameters:
    ///   - change: What to follow.
    ///   - handler: Runs after each change.
    public func observe(_ change: AudioHardwareChange, handler: @escaping @MainActor () -> Void) -> AudioObservation {
        // The object and property to watch.
        let (object, selector, scope): (AudioObjectID, AudioObjectPropertySelector, AudioObjectPropertyScope) =
            switch change {
            // The system's device list.
            case .devices:
                (
                    AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices,
                    kAudioObjectPropertyScopeGlobal
                )
            // The system's default device.
            case .defaultDevice(let direction):
                (
                    AudioObjectID(kAudioObjectSystemObject), Self.defaultSelector(direction),
                    kAudioObjectPropertyScopeGlobal
                )
            // A device's volume (the virtual main volume follows every channel).
            case .volume(let id, let direction):
                (id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, direction.scope)
            // A device's mute.
            case .mute(let id, let direction): (id, kAudioDevicePropertyMute, direction.scope)
            }
        // Listen on the main queue.
        return Self.listen(object, selector: selector, scope: scope, handler: handler)
    }

    /// Calls `handler` on the main actor whenever a property changes, until the observation is
    /// cancelled.
    /// - Parameters:
    ///   - object: The object.
    ///   - selector: The property.
    ///   - scope: Its scope.
    ///   - handler: Runs on the main actor.
    static func listen(
        _ object: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope,
        handler: @escaping @MainActor () -> Void
    ) -> AudioObservation {
        // The address.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        // The block Core Audio calls, on the main queue.
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            // The main queue is the main actor.
            MainActor.assumeIsolated {
                // Tell the feature.
                handler()
            }
        }
        // Register it.
        let status = AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block)
        // A failed registration has nothing to remove.
        guard status == noErr else { return AudioObservation {} }
        // Removing needs the same object, address and block.
        return AudioObservation {
            // A copy to pass by pointer.
            var removal = address
            // Unregister.
            AudioObjectRemovePropertyListenerBlock(object, &removal, DispatchQueue.main, block)
        }
    }

    // MARK: Core Audio helpers

    /// The system property holding the default device for a direction.
    /// - Parameter direction: Output or input.
    private static func defaultSelector(_ direction: AudioDirection) -> AudioObjectPropertySelector {
        // Output and input defaults.
        direction == .output ? kAudioHardwarePropertyDefaultOutputDevice : kAudioHardwarePropertyDefaultInputDevice
    }

    /// Describes one device, or nil when it can't be read.
    /// - Parameter id: The device.
    private static func describe(_ id: AudioObjectID) -> AudioDevice? {
        // The stable ID; a device without one is skipped.
        guard let uid = string(id, selector: kAudioDevicePropertyDeviceUID) else { return nil }
        // The name, or the UID when unnamed.
        let name = string(id, selector: kAudioObjectPropertyName) ?? uid
        // The transport type.
        let transport: UInt32 = value(id, selector: kAudioDevicePropertyTransportType) ?? 0
        // Describe it.
        return AudioDevice(
            id: id, uid: uid, name: name, hasOutput: channelCount(id, scope: kAudioObjectPropertyScopeOutput) > 0,
            hasInput: channelCount(id, scope: kAudioObjectPropertyScopeInput) > 0,
            transport: AudioTransport(code: transport))
    }

    /// How many channels a device has in a scope, from its stream configuration.
    /// - Parameters:
    ///   - id: The device.
    ///   - scope: Output or input.
    private static func channelCount(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
        // The property.
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration, mScope: scope, mElement: kAudioObjectPropertyElementMain
        )
        // Its size.
        var size: UInt32 = 0
        // Ask for the size first.
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return 0 }
        // Room for the buffer list.
        let raw = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        // Freed on return.
        defer { raw.deallocate() }
        // Read it.
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, raw) == noErr else { return 0 }
        // View it as a buffer list.
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        // Add up the channels.
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// Reads a fixed-size property.
    /// - Parameters:
    ///   - id: The object.
    ///   - selector: The property.
    ///   - scope: Its scope.
    nonisolated static func value<Value: BitwiseCopyable>(
        _ id: AudioObjectID, selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> Value? {
        // The property.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        // Missing on this object.
        guard AudioObjectHasProperty(id, &address) else { return nil }
        // Its size.
        var size = UInt32(MemoryLayout<Value>.size)
        // Room for one value.
        let pointer = UnsafeMutablePointer<Value>.allocate(capacity: 1)
        // Freed on return.
        defer { pointer.deallocate() }
        // Read it.
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, pointer) == noErr else { return nil }
        // Copy it out.
        return pointer.pointee
    }

    /// Reads an array property.
    /// - Parameters:
    ///   - id: The object.
    ///   - selector: The property.
    nonisolated static func array<Element: BitwiseCopyable>(_ id: AudioObjectID, selector: AudioObjectPropertySelector)
        -> [Element]
    {
        // The property.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        // Its size.
        var size: UInt32 = 0
        // Ask for the size first.
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr else { return [] }
        // How many elements fit.
        let count = Int(size) / MemoryLayout<Element>.stride
        // None.
        guard count > 0 else { return [] }
        // Read into a buffer.
        return [Element](unsafeUninitializedCapacity: count) { buffer, initialized in
            // No storage means nothing read.
            guard let base = buffer.baseAddress else {
                // Nothing initialized.
                initialized = 0
                // Done.
                return
            }
            // Read them.
            let status = AudioObjectGetPropertyData(id, &address, 0, nil, &size, base)
            // Keep them only on success.
            initialized = status == noErr ? Int(size) / MemoryLayout<Element>.stride : 0
        }
    }

    /// Reads a string property.
    /// - Parameters:
    ///   - id: The object.
    ///   - selector: The property.
    nonisolated static func string(_ id: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        // The property.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        // Room for one CFString reference.
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        // The reference, retained by the call.
        var name: Unmanaged<CFString>?
        // Read it.
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &name) == noErr, let name else { return nil }
        // Take ownership and bridge.
        return name.takeRetainedValue() as String
    }

    /// Whether a property can be written.
    /// - Parameters:
    ///   - id: The object.
    ///   - selector: The property.
    ///   - scope: Its scope.
    private static func isSettable(
        _ id: AudioObjectID, selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope
    ) -> Bool {
        // The property.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        // Missing means not settable.
        guard AudioObjectHasProperty(id, &address) else { return false }
        // Ask.
        var settable: DarwinBoolean = false
        // Read the flag.
        guard AudioObjectIsPropertySettable(id, &address, &settable) == noErr else { return false }
        // The answer.
        return settable.boolValue
    }

    /// Writes a fixed-size property.
    /// - Parameters:
    ///   - value: The value.
    ///   - id: The object.
    ///   - selector: The property.
    ///   - scope: Its scope.
    /// - Returns: Whether it was written.
    @discardableResult
    private static func set<Value: BitwiseCopyable>(
        _ value: Value, on id: AudioObjectID, selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> Bool {
        // The property.
        var address = AudioObjectPropertyAddress(
            mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
        // A copy to pass by pointer.
        var copy = value
        // Write it.
        return AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<Value>.size), &copy) == noErr
    }
}

/// Audio hardware held in memory, for tests: devices, defaults, volumes and mutes that change
/// only when told to, and observers that fire on those changes.
@MainActor
public final class MemoryAudioHardware: AudioHardware {
    /// The devices.
    public var deviceList: [AudioDevice] {
        // Tell device observers.
        didSet { notify(.devices) }
    }
    /// The default device for each direction.
    public var defaults: [AudioDirection: AudioObjectID]
    /// Volumes by device and direction.
    public var volumes: [Key: Float] = [:]
    /// Mutes by device and direction.
    public var mutes: [Key: Bool] = [:]
    /// Devices whose volume can't be changed.
    public var fixedVolume: Set<AudioObjectID> = []
    /// Every write, in order, so tests can check nothing else was touched.
    public private(set) var writes: [String] = []
    /// Observers by change.
    private var observers: [AudioHardwareChange: [UUID: @MainActor () -> Void]] = [:]

    /// A device and direction.
    public struct Key: Hashable, Sendable {
        /// The device.
        public let id: AudioObjectID
        /// The direction.
        public let direction: AudioDirection

        /// Creates a key.
        /// - Parameters:
        ///   - id: The device.
        ///   - direction: The direction.
        public init(_ id: AudioObjectID, _ direction: AudioDirection) {
            // The device.
            self.id = id
            // The direction.
            self.direction = direction
        }
    }

    /// Creates hardware with devices and defaults.
    /// - Parameters:
    ///   - devices: The devices.
    ///   - defaults: The default device per direction.
    public init(devices: [AudioDevice] = [], defaults: [AudioDirection: AudioObjectID] = [:]) {
        // The devices.
        self.deviceList = devices
        // The defaults.
        self.defaults = defaults
    }

    /// Every device, sorted by name.
    public func devices() -> [AudioDevice] {
        // Sorted like the real one.
        deviceList.sorted { $0.name < $1.name }
    }

    /// The default device for a direction.
    /// - Parameter direction: Output or input.
    public func defaultDevice(_ direction: AudioDirection) -> AudioObjectID? {
        // The stored default.
        defaults[direction]
    }

    /// Makes a device the default.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether the device exists.
    @discardableResult
    public func setDefaultDevice(_ id: AudioObjectID, for direction: AudioDirection) -> Bool {
        // Only known devices.
        guard deviceList.contains(where: { $0.id == id && $0.supports(direction) }) else { return false }
        // Record the write.
        writes.append("default \(direction) \(id)")
        // Store it.
        defaults[direction] = id
        // Tell observers.
        notify(.defaultDevice(direction))
        // Done.
        return true
    }

    /// A device's volume.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    public func volume(of id: AudioObjectID, _ direction: AudioDirection) -> Float? {
        // The stored volume.
        volumes[Key(id, direction)]
    }

    /// Whether a device's volume can be changed.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    public func canSetVolume(of id: AudioObjectID, _ direction: AudioDirection) -> Bool {
        // Has a volume and isn't fixed.
        volumes[Key(id, direction)] != nil && !fixedVolume.contains(id)
    }

    /// Sets a device's volume.
    /// - Parameters:
    ///   - value: From 0 to 1.
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether it could be changed.
    @discardableResult
    public func setVolume(_ value: Float, of id: AudioObjectID, _ direction: AudioDirection) -> Bool {
        // Only adjustable devices.
        guard canSetVolume(of: id, direction) else { return false }
        // Within range.
        let clamped = min(max(value, 0), 1)
        // Record the write.
        writes.append("volume \(direction) \(id) \(clamped)")
        // Store it.
        volumes[Key(id, direction)] = clamped
        // Tell observers.
        notify(.volume(id, direction))
        // Done.
        return true
    }

    /// Whether a device is muted.
    /// - Parameters:
    ///   - id: The device.
    ///   - direction: Output or input.
    public func isMuted(_ id: AudioObjectID, _ direction: AudioDirection) -> Bool? {
        // The stored flag.
        mutes[Key(id, direction)]
    }

    /// Mutes or unmutes a device.
    /// - Parameters:
    ///   - muted: True to mute.
    ///   - id: The device.
    ///   - direction: Output or input.
    /// - Returns: Whether the device has a mute.
    @discardableResult
    public func setMuted(_ muted: Bool, _ id: AudioObjectID, _ direction: AudioDirection) -> Bool {
        // Only devices with a mute.
        guard mutes[Key(id, direction)] != nil else { return false }
        // Record the write.
        writes.append("mute \(direction) \(id) \(muted)")
        // Store it.
        mutes[Key(id, direction)] = muted
        // Tell observers.
        notify(.mute(id, direction))
        // Done.
        return true
    }

    /// Calls `handler` after each matching change, until cancelled.
    /// - Parameters:
    ///   - change: What to follow.
    ///   - handler: Runs after each change.
    public func observe(_ change: AudioHardwareChange, handler: @escaping @MainActor () -> Void) -> AudioObservation {
        // A key for this observer.
        let id = UUID()
        // Add it.
        observers[change, default: [:]][id] = handler
        // Cancelling removes it.
        return AudioObservation { [weak self] in
            // Remove it.
            self?.observers[change]?[id] = nil
        }
    }

    /// How many observers are listening, for tests that check nothing is left behind.
    public var observerCount: Int {
        // Every observer of every change.
        observers.values.reduce(0) { $0 + $1.count }
    }

    /// Calls the observers of a change.
    /// - Parameter change: What changed.
    public func notify(_ change: AudioHardwareChange) {
        // Each observer.
        for handler in observers[change, default: [:]].values {
            // Tell it.
            handler()
        }
    }
}
