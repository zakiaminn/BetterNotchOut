// Foundation provides dictionaries bridged from Core Foundation.
import Foundation
// IOKit provides the registry and its notifications.
import IOKit

/// One thing plugged into USB.
public struct USBDevice: Equatable, Sendable, Identifiable {
    /// The registry's number for it, unique while it stays plugged in.
    public let id: UInt64
    /// Its name.
    public let name: String
    /// Who made it, or nil when it doesn't say.
    public let vendor: String?
    /// How fast it's connected, in megabits a second, or nil when unknown.
    public let megabits: Double?

    /// Describes a device.
    /// - Parameters:
    ///   - id: The registry's number for it.
    ///   - name: Its name.
    ///   - vendor: Who made it.
    ///   - megabits: How fast it's connected.
    public init(id: UInt64, name: String, vendor: String?, megabits: Double?) {
        // Kept.
        self.id = id
        // Kept.
        self.name = name
        // Kept.
        self.vendor = vendor
        // Kept.
        self.megabits = megabits
    }

    /// The speeds a device can be connected at, by the number the registry uses.
    static let speeds: [Int: Double] = [0: 1.5, 1: 12, 2: 480, 3: 5_000, 4: 10_000, 5: 20_000]

    /// Reads a device from its registry entry, or nil for hubs built into the Mac and the like.
    /// - Parameters:
    ///   - properties: The entry's properties.
    ///   - id: The entry's number.
    public static func parse(_ properties: [String: Any], id: UInt64) -> USBDevice? {
        /// One of the entry's texts, without the spaces some makers add.
        /// - Parameter keys: The names it may go by.
        func text(_ keys: String...) -> String? {
            // The first that says something.
            keys.lazy.compactMap { (properties[$0] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
        }
        // Wired into the Mac.
        if (properties["Built-In"] as? NSNumber)?.boolValue == true { return nil }
        // Its name; a device without one is shown by its maker.
        let vendor = text("USB Vendor Name", "kUSBVendorString")
        // The name, or "USB device" in plain words.
        guard let name = text("USB Product Name", "kUSBProductString") ?? vendor else { return nil }
        // Its speed: the link's own number where there is one, else the older code.
        let link = (properties["UsbLinkSpeed"] as? NSNumber).map { $0.doubleValue / 1_000_000 }
        // The code.
        let code = (properties["Device Speed"] as? NSNumber ?? properties["USBSpeed"] as? NSNumber)?.intValue
        // Together.
        return USBDevice(
            id: id, name: name, vendor: vendor, megabits: link ?? code.flatMap { speeds[$0] })
    }
}

/// Lists USB devices and says when one comes or goes.
public protocol USBDeviceReading: Sendable {
    /// Everything plugged in, by name.
    func devices() async -> [USBDevice]
    /// Something each time a device comes or goes, until the stream is dropped.
    func changes() -> AsyncStream<Void>
}

/// USB devices from the IOKit registry. Public API; no permission, no polling.
public actor USBDeviceBridge: USBDeviceReading {
    /// The registry class every device has.
    static let className = "IOUSBHostDevice"

    /// Creates a reader.
    public init() {}

    /// Everything plugged in, by name.
    public func devices() -> [USBDevice] {
        // Every entry.
        var iterator: io_iterator_t = 0
        // Found.
        guard
            IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(Self.className), &iterator)
                == KERN_SUCCESS
        else { return [] }
        // Released on return.
        defer { IOObjectRelease(iterator) }
        // The devices.
        var devices: [USBDevice] = []
        // Until none are left.
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            // Released before the next one.
            defer { IOObjectRelease(entry) }
            // Its properties.
            var properties: Unmanaged<CFMutableDictionary>?
            // Its number.
            var identifier: UInt64 = 0
            // Copied.
            guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                IORegistryEntryGetRegistryEntryID(entry, &identifier) == KERN_SUCCESS,
                let values = properties?.takeRetainedValue() as? [String: Any],
                let device = USBDevice.parse(values, id: identifier)
            else { continue }
            // Kept.
            devices.append(device)
        }
        // By name, the way Finder sorts.
        return devices.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    /// Something each time a device comes or goes.
    public nonisolated func changes() -> AsyncStream<Void> {
        // Only the latest matters.
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Watches until the stream is dropped.
        let watcher = RegistryWatcher(className: Self.className) { continuation.yield() }
        // Stopped with it.
        continuation.onTermination = { _ in watcher.stop() }
        // Ready.
        return stream
    }
}

/// Watches entries of one class come and go in the IOKit registry.
final class RegistryWatcher: @unchecked Sendable {
    /// Where the kernel sends news; everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "io.github.zakiaminn.betternotchout.registry")
    /// What to run on a change.
    private let onChange: @Sendable () -> Void
    /// The kernel's line to us, or nil once stopped.
    private var port: IONotificationPortRef?
    /// One subscription for coming and one for going.
    private var iterators: [io_iterator_t] = []

    /// Starts watching.
    /// - Parameters:
    ///   - className: The registry class.
    ///   - onChange: Runs on a background queue after each change.
    init(className: String, onChange: @escaping @Sendable () -> Void) {
        // Kept.
        self.onChange = onChange
        // On the queue, like everything else.
        queue.sync { start(className) }
    }

    /// Subscribes to both kinds of news.
    /// - Parameter className: The registry class.
    private func start(_ className: String) {
        // The line.
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        // Kept.
        self.port = port
        // Delivered on the queue.
        IONotificationPortSetDispatchQueue(port, queue)
        // The watcher behind the pointer; `stop` runs on the same queue, so it's always alive here.
        let context = Unmanaged.passUnretained(self).toOpaque()
        // Both kinds.
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            // The subscription.
            var iterator: io_iterator_t = 0
            // Subscribed.
            let status = IOServiceAddMatchingNotification(
                port, kind, IOServiceMatching(className),
                { context, iterator in
                    // News only comes again once the list has been read.
                    RegistryWatcher.drain(iterator)
                    // The watcher behind the pointer.
                    guard let context else { return }
                    // Told.
                    Unmanaged<RegistryWatcher>.fromOpaque(context).takeUnretainedValue().onChange()
                }, context, &iterator)
            // Refused.
            guard status == KERN_SUCCESS else { continue }
            // What's there already isn't news.
            Self.drain(iterator)
            // Kept.
            iterators.append(iterator)
        }
    }

    /// Stops watching.
    func stop() {
        // Where the news arrives, so none is being delivered.
        queue.async { [self] in
            // The subscriptions.
            for iterator in iterators {
                // Let go.
                IOObjectRelease(iterator)
            }
            // Gone.
            iterators = []
            // The line.
            if let port { IONotificationPortDestroy(port) }
            // Gone.
            port = nil
        }
    }

    /// Reads a list to its end, which asks for the next news.
    /// - Parameter iterator: The list.
    private static func drain(_ iterator: io_iterator_t) {
        // Each entry is ours to release.
        while case let entry = IOIteratorNext(iterator), entry != 0 { IOObjectRelease(entry) }
    }
}

/// USB devices held in memory, for tests.
public actor MemoryUSBDevices: USBDeviceReading {
    /// The devices.
    public private(set) var current: [USBDevice]
    /// Where changes are announced.
    private let announcements: AsyncStream<Void>.Continuation
    /// What listeners read.
    private nonisolated let stream: AsyncStream<Void>

    /// Creates devices.
    /// - Parameter devices: The devices.
    public init(_ devices: [USBDevice] = []) {
        // Kept.
        current = devices
        // One listener is enough for a test.
        (stream, announcements) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Changes the devices and announces it.
    /// - Parameter devices: What's plugged in now.
    public func set(_ devices: [USBDevice]) {
        // Kept.
        current = devices
        // Announced.
        announcements.yield()
    }

    /// The devices.
    public func devices() -> [USBDevice] {
        // As given.
        current
    }

    /// The announcements.
    public nonisolated func changes() -> AsyncStream<Void> {
        // The one stream.
        stream
    }
}
