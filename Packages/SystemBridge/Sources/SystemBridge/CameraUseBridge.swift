// CoreMediaIO knows which cameras are on.
import CoreMediaIO
// Foundation provides UUID.
import Foundation

/// Says whether any app uses a camera. Never opens one and needs no permission.
@MainActor
public protocol CameraUseWatching: AnyObject {
    /// The names of the cameras that are on.
    func camerasInUse() -> [String]
    /// Calls `handler` when a camera turns on or off, or comes or goes.
    /// - Parameter handler: Runs on the main actor.
    func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation
}

/// Camera use from CoreMediaIO: the same flag that lights the green dot. macOS calls when it
/// changes, so watching costs nothing.
@MainActor
public final class CoreMediaCameraUse: CameraUseWatching {
    /// Creates a watcher.
    public init() {}

    /// The names of the cameras that are on.
    public func camerasInUse() -> [String] {
        // Each camera whose flag is set.
        Self.cameras().filter(Self.isRunning).map(Self.name)
    }

    /// Reports cameras turning on and off.
    /// - Parameter handler: Runs on the main actor.
    public func observe(_ handler: @escaping @MainActor () -> Void) -> AudioObservation {
        // Per-camera watches, rebuilt when cameras come and go.
        let watch = CameraWatch(handler: handler)
        // The list.
        let list = Self.listen(
            CMIOObjectID(kCMIOObjectSystemObject), CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices)
        ) {
            [weak watch] in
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
            // The cameras.
            watch.cancel()
        }
    }

    /// Every camera.
    fileprivate static func cameras() -> [CMIOObjectID] {
        // The list's address.
        var address = address(CMIOObjectPropertySelector(kCMIOHardwarePropertyDevices))
        // Its size.
        var size: UInt32 = 0
        // Ask how much there is.
        guard
            CMIOObjectGetPropertyDataSize(CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, &size) == noErr,
            size > 0
        else { return [] }
        // Room for them.
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.stride)
        // How much was filled.
        var used: UInt32 = 0
        // Ask.
        guard
            CMIOObjectGetPropertyData(
                CMIOObjectID(kCMIOObjectSystemObject), &address, 0, nil, size, &used, &ids) == noErr
        else { return [] }
        // Only what was filled.
        return Array(ids.prefix(Int(used) / MemoryLayout<CMIOObjectID>.stride))
    }

    /// Whether any app uses a camera.
    /// - Parameter camera: The camera.
    private static func isRunning(_ camera: CMIOObjectID) -> Bool {
        // The flag's address.
        var address = address(CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere))
        // The flag.
        var running: UInt32 = 0
        // How much was filled.
        var used: UInt32 = 0
        // Ask.
        let status = CMIOObjectGetPropertyData(
            camera, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &used, &running)
        // Set.
        return status == noErr && running != 0
    }

    /// A camera's name.
    /// - Parameter camera: The camera.
    private static func name(_ camera: CMIOObjectID) -> String {
        // The name's address.
        var address = address(CMIOObjectPropertySelector(kCMIOObjectPropertyName))
        // The name, owned by us once filled.
        var name: Unmanaged<CFString>?
        // How much was filled.
        var used: UInt32 = 0
        // Ask.
        let status = CMIOObjectGetPropertyData(
            camera, &address, 0, nil, UInt32(MemoryLayout<Unmanaged<CFString>?>.size), &used, &name)
        // As text.
        return status == noErr ? (name?.takeRetainedValue() as String?) ?? "" : ""
    }

    /// The address of a property.
    /// - Parameter selector: The property.
    private static func address(_ selector: CMIOObjectPropertySelector) -> CMIOObjectPropertyAddress {
        // The same scope and element for all of them.
        CMIOObjectPropertyAddress(
            mSelector: selector, mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    /// Listens to a property.
    /// - Parameters:
    ///   - object: Whose property.
    ///   - selector: The property.
    ///   - handler: Runs on the main actor.
    fileprivate static func listen(
        _ object: CMIOObjectID, _ selector: CMIOObjectPropertySelector, handler: @escaping @MainActor () -> Void
    ) -> AudioObservation {
        // The address.
        var address = address(selector)
        // The same block starts and stops it.
        let block: CMIOObjectPropertyListenerBlock = { _, _ in
            // Called on the main queue, which is the main actor's.
            MainActor.assumeIsolated { handler() }
        }
        // Started.
        CMIOObjectAddPropertyListenerBlock(object, &address, .main, block)
        // Cancelling stops it.
        return AudioObservation {
            // Its own copy of the address.
            var address = address
            // Stopped.
            CMIOObjectRemovePropertyListenerBlock(object, &address, .main, block)
        }
    }
}

/// Watches each camera's flag.
@MainActor
private final class CameraWatch {
    /// Called on each change.
    let handler: @MainActor () -> Void
    /// The current watches.
    var observations: [AudioObservation] = []

    /// Creates a watch.
    /// - Parameter handler: Called on each change.
    init(handler: @escaping @MainActor () -> Void) {
        // Kept.
        self.handler = handler
    }

    /// Watches the cameras there are now.
    func rebuild() {
        // Drop the old ones.
        cancel()
        // Each one's flag.
        observations = CoreMediaCameraUse.cameras().map { camera in
            // On or off.
            CoreMediaCameraUse.listen(
                camera, CMIOObjectPropertySelector(kCMIODevicePropertyDeviceIsRunningSomewhere)
            ) { [weak self] in self?.handler() }
        }
    }

    /// Stops watching.
    func cancel() {
        // Each one.
        for observation in observations { observation.cancel() }
        // Forget them.
        observations = []
    }
}

/// Camera use a test makes up.
@MainActor
public final class MemoryCameraUse: CameraUseWatching {
    /// The cameras that are on.
    public var list: [String] {
        // Tell the watchers.
        didSet { for handler in handlers.values { handler() } }
    }
    /// The watchers.
    private var handlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates the double.
    /// - Parameter list: The cameras that are on.
    public init(_ list: [String] = []) {
        // Kept.
        self.list = list
    }

    /// How many watch.
    public var observerCount: Int {
        // Counted.
        handlers.count
    }

    /// As set.
    public func camerasInUse() -> [String] {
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
