// CoreFoundation provides the device list.
import CoreFoundation
// Foundation provides OperatingSystemVersion and UserDefaults.
import Foundation
// os provides the lock shared with the touch thread.
import os

/// One finger on a trackpad, in the pad's normalized coordinates.
public struct TouchPoint: Sendable, Equatable {
    /// The finger's identity for as long as it stays down.
    public let id: Int32
    /// Across the pad: 0 at the left edge, 1 at the right.
    public let x: Float
    /// Along the pad: 0 at the edge nearest you, 1 at the far edge.
    public let y: Float

    /// Creates a touch.
    /// - Parameters:
    ///   - id: The finger's identity.
    ///   - x: Across, 0 to 1.
    ///   - y: Along, 0 to 1.
    public init(id: Int32, x: Float, y: Float) {
        // Identity.
        self.id = id
        // Across.
        self.x = x
        // Along.
        self.y = y
    }
}

/// Fingers on the built-in trackpad, frame by frame.
public protocol TouchSourcing: Sendable {
    /// Whether touches can be read on this Mac right now.
    func availability() async -> BridgeAvailability
    /// Starts delivering frames.
    /// - Parameter handler: Called on a private thread with the fingers down in each frame (empty when all lift).
    /// - Returns: Whether a trackpad was found and started.
    @discardableResult func start(_ handler: @escaping @Sendable ([TouchPoint]) -> Void) async -> Bool
    /// Stops delivering frames.
    func stop() async
}

/// The C callback can't capture anything, so it reaches the handler through this.
private let touchHandler = OSAllocatedUnfairLock<(@Sendable ([TouchPoint]) -> Void)?>(initialState: nil)

/// The size of one touch record in MultitouchSupport's frames.
private let touchStride = 96
/// Where the finger's state sits in a record.
private let stateOffset = 20
/// Where its identity sits.
private let identityOffset = 24
/// Where its normalized position sits (x, then y).
private let positionOffset = 32

/// Reads one frame of touch records and hands the fingers that are down to the handler.
private let contactCallback:
    @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32 = {
        _, touches, count, _, _ in
        // Who wants them.
        guard let handler = touchHandler.withLock({ $0 }) else { return 0 }
        // The fingers down.
        var points: [TouchPoint] = []
        // Each record.
        if let touches, count > 0 {
            // Room for all.
            points.reserveCapacity(Int(count))
            // One by one.
            for index in 0..<Int(count) {
                // The record.
                let record = touches.advanced(by: index * touchStride)
                // Its state: 3 making contact, 4 touching, 5 lifting.
                let state = record.loadUnaligned(fromByteOffset: stateOffset, as: Int32.self)
                // Hovering and lingering fingers aren't down.
                guard (3...5).contains(state) else { continue }
                // Kept.
                points.append(
                    TouchPoint(
                        id: record.loadUnaligned(fromByteOffset: identityOffset, as: Int32.self),
                        x: record.loadUnaligned(fromByteOffset: positionOffset, as: Float.self),
                        y: record.loadUnaligned(fromByteOffset: positionOffset + 4, as: Float.self)))
            }
        }
        // Delivered on this (MultitouchSupport's) thread.
        handler(points)
        // Handled.
        return 0
    }

/// The built-in trackpad's touches through MultitouchSupport, a private framework.
///
/// Follows the bridge template: an actor, a kill switch, a minimum macOS, and checked symbols.
/// Only built-in trackpads are used, so a Magic Mouse's surface never counts.
public actor MultitouchBridge: TouchSourcing {
    /// The shared instance.
    public static let shared = MultitouchBridge()

    /// The bridge's kill switch (`SystemBridge.Multitouch.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "Multitouch")

    /// The oldest macOS this bridge has been checked on.
    public static let minimumSystem = OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)

    /// Where the framework lives.
    static let frameworkPath = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

    /// `MTDeviceCreateList`: every multitouch device (a new array).
    private typealias CreateListFunction = @convention(c) () -> Unmanaged<CFArray>?
    /// `MTRegisterContactFrameCallback` and `MTUnregisterContactFrameCallback`.
    private typealias CallbackFunction =
        @convention(c) (
            UnsafeMutableRawPointer,
            @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?, Int32, Double, Int32) -> Int32
        ) -> Void
    /// `MTDeviceStart`: starts a device's frames.
    private typealias StartFunction = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    /// `MTDeviceStop`: stops them.
    private typealias StopFunction = @convention(c) (UnsafeMutableRawPointer) -> Int32
    /// `MTDeviceIsBuiltIn`: whether a device is the built-in trackpad.
    private typealias BuiltInFunction = @convention(c) (UnsafeMutableRawPointer) -> Bool

    /// The defaults the kill switch reads; tests inject a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?
    /// The resolved functions.
    private var createList: CreateListFunction?
    /// Registers the callback.
    private var register: CallbackFunction?
    /// Unregisters it.
    private var unregister: CallbackFunction?
    /// Starts a device.
    private var startDevice: StartFunction?
    /// Stops a device.
    private var stopDevice: StopFunction?
    /// Checks for the built-in trackpad.
    private var isBuiltIn: BuiltInFunction?
    /// The device list, kept while started (it owns the devices).
    private var deviceList: CFArray?
    /// The devices started.
    private var started: [UnsafeMutableRawPointer] = []

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite, or the app's defaults.
        self.defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the macOS version, the framework and each symbol.
    public func availability() -> BridgeAvailability {
        // Turned off on purpose.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Too old.
        guard SystemVersion.isAtLeast(Self.minimumSystem) else {
            // Say which.
            return .unsupportedSystem(minimum: SystemVersion.describe(Self.minimumSystem))
        }
        // Opened once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing.
        guard let framework else { return .frameworkMissing(path: Self.frameworkPath) }
        // Each symbol, resolved once.
        if createList == nil {
            // The list.
            createList = framework.function(named: "MTDeviceCreateList", as: CreateListFunction.self)
            // Registering.
            register = framework.function(named: "MTRegisterContactFrameCallback", as: CallbackFunction.self)
            // Unregistering.
            unregister = framework.function(named: "MTUnregisterContactFrameCallback", as: CallbackFunction.self)
            // Starting.
            startDevice = framework.function(named: "MTDeviceStart", as: StartFunction.self)
            // Stopping.
            stopDevice = framework.function(named: "MTDeviceStop", as: StopFunction.self)
            // Built in or not.
            isBuiltIn = framework.function(named: "MTDeviceIsBuiltIn", as: BuiltInFunction.self)
        }
        // Report the first missing one.
        for (name, present) in [
            ("MTDeviceCreateList", createList != nil), ("MTRegisterContactFrameCallback", register != nil),
            ("MTUnregisterContactFrameCallback", unregister != nil), ("MTDeviceStart", startDevice != nil),
            ("MTDeviceStop", stopDevice != nil), ("MTDeviceIsBuiltIn", isBuiltIn != nil),
        ] where !present {
            // Gone.
            return .symbolMissing(name: name)
        }
        // Ready.
        return .available
    }

    /// Starts the built-in trackpad's frames.
    /// - Parameter handler: Receives each frame's fingers on MultitouchSupport's thread.
    /// - Returns: Whether a built-in trackpad was started.
    @discardableResult
    public func start(_ handler: @escaping @Sendable ([TouchPoint]) -> Void) -> Bool {
        // Not twice.
        guard started.isEmpty else { return true }
        // Checked and resolved.
        guard availability().isAvailable, let createList, let register, let startDevice, let isBuiltIn else {
            return false
        }
        // Every device.
        guard let list = createList()?.takeRetainedValue() else { return false }
        // The handler, for the callback.
        touchHandler.withLock { $0 = handler }
        // Each built-in trackpad.
        for index in 0..<CFArrayGetCount(list) {
            // The device.
            guard let raw = CFArrayGetValueAtIndex(list, index) else { continue }
            // As the functions take it.
            let device = UnsafeMutableRawPointer(mutating: raw)
            // Built-in only.
            guard isBuiltIn(device) else { continue }
            // Frames to the callback.
            register(device, contactCallback)
            // Running.
            _ = startDevice(device, 0)
            // Remembered.
            started.append(device)
        }
        // Kept while started.
        deviceList = started.isEmpty ? nil : list
        // No trackpad: nothing to deliver.
        if started.isEmpty { touchHandler.withLock { $0 = nil } }
        // Started if any.
        return !started.isEmpty
    }

    /// Stops the frames and forgets the handler.
    public func stop() {
        // Each started device.
        for device in started {
            // No more frames to us.
            unregister?(device, contactCallback)
            // Stopped.
            _ = stopDevice?(device)
        }
        // None.
        started = []
        // Released.
        deviceList = nil
        // Forgotten.
        touchHandler.withLock { $0 = nil }
    }
}

/// Touches fed by a test.
public final class MemoryTouchSource: TouchSourcing {
    /// The handler while started.
    private let handler = OSAllocatedUnfairLock<(@Sendable ([TouchPoint]) -> Void)?>(initialState: nil)
    /// What availability reports.
    private let available: BridgeAvailability

    /// Creates the fake.
    /// - Parameter availability: What availability reports.
    public init(availability: BridgeAvailability = .available) {
        // The answer.
        self.available = availability
    }

    /// The fixed answer.
    public func availability() async -> BridgeAvailability {
        // As given.
        available
    }

    /// Keeps the handler.
    /// - Parameter handler: The handler.
    @discardableResult
    public func start(_ handler: @escaping @Sendable ([TouchPoint]) -> Void) async -> Bool {
        // Only when available.
        guard available.isAvailable else { return false }
        // Kept.
        self.handler.withLock { $0 = handler }
        // Started.
        return true
    }

    /// Drops the handler.
    public func stop() async {
        // Dropped.
        handler.withLock { $0 = nil }
    }

    /// Whether started.
    public var isStarted: Bool {
        // A handler is kept.
        handler.withLock { $0 != nil }
    }

    /// Sends one frame.
    /// - Parameter touches: The fingers down.
    public func send(_ touches: [TouchPoint]) {
        // To the handler, if started.
        handler.withLock { $0 }?(touches)
    }
}
