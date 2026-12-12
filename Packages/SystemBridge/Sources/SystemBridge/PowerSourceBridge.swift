// Foundation provides dictionaries bridged from Core Foundation.
import Foundation
// IOKit provides the battery's registry entry.
import IOKit
// The power source notifications.
import IOKit.ps

/// Everything the Mac's battery reports about itself.
public struct BatteryDetails: Equatable, Sendable {
    /// Charge, from 0 to 100, as the menu bar shows it.
    public var percent: Int
    /// Whether the charger is plugged in.
    public var isPluggedIn: Bool
    /// Whether the battery is taking charge.
    public var isCharging: Bool
    /// Whether it's full, or held at macOS's own limit.
    public var isFull: Bool
    /// Minutes until empty (on battery) or full (charging); nil while macOS is still working it out.
    public var minutesLeft: Int?
    /// How many times it has been charged.
    public var cycles: Int?
    /// What it can hold now, in milliamp hours.
    public var capacity: Int?
    /// What it could hold when new, in milliamp hours.
    public var designCapacity: Int?
    /// Degrees Celsius.
    public var celsius: Double?
    /// Watts flowing in (positive) or out (negative).
    public var watts: Double?
    /// The charger's watts, or nil when none is plugged in.
    public var chargerWatts: Int?

    /// Creates details.
    /// - Parameters:
    ///   - percent: Charge.
    ///   - isPluggedIn: Whether the charger is plugged in.
    ///   - isCharging: Whether it's taking charge.
    ///   - isFull: Whether it's full.
    ///   - minutesLeft: Minutes until empty or full.
    ///   - cycles: How many times it has been charged.
    ///   - capacity: What it can hold now.
    ///   - designCapacity: What it could hold when new.
    ///   - celsius: Its temperature.
    ///   - watts: Watts in or out.
    ///   - chargerWatts: The charger's watts.
    public init(
        percent: Int, isPluggedIn: Bool = false, isCharging: Bool = false, isFull: Bool = false,
        minutesLeft: Int? = nil, cycles: Int? = nil, capacity: Int? = nil, designCapacity: Int? = nil,
        celsius: Double? = nil, watts: Double? = nil, chargerWatts: Int? = nil
    ) {
        // Within range.
        self.percent = min(max(percent, 0), 100)
        // Kept.
        self.isPluggedIn = isPluggedIn
        // Kept.
        self.isCharging = isCharging
        // Kept.
        self.isFull = isFull
        // Kept.
        self.minutesLeft = minutesLeft
        // Kept.
        self.cycles = cycles
        // Kept.
        self.capacity = capacity
        // Kept.
        self.designCapacity = designCapacity
        // Kept.
        self.celsius = celsius
        // Kept.
        self.watts = watts
        // Kept.
        self.chargerWatts = chargerWatts
    }

    /// How much of its first capacity is left, in percent, or nil when unknown.
    public var health: Int? {
        // Both capacities.
        guard let capacity, let designCapacity, designCapacity > 0 else { return nil }
        // New batteries can hold a little more than planned.
        return min(Int((Double(capacity) / Double(designCapacity) * 100).rounded()), 100)
    }

    /// Reads the battery's registry entry, or nil when it doesn't describe a battery.
    /// - Parameter properties: The entry's properties.
    public static func parse(_ properties: [String: Any]) -> BatteryDetails? {
        /// One of the entry's numbers.
        /// - Parameter key: Its name.
        func number(_ key: String) -> Int? { (properties[key] as? NSNumber)?.intValue }
        /// One of the entry's yes/no values.
        /// - Parameter key: Its name.
        func flag(_ key: String) -> Bool { (properties[key] as? NSNumber)?.boolValue ?? false }
        // Its charge, and what that's a share of: 100 on Apple silicon, milliamp hours on Intel.
        guard let charge = number("CurrentCapacity"), let full = number("MaxCapacity"), full > 0 else { return nil }
        // Plugged in.
        let isPluggedIn = flag("ExternalConnected")
        // Taking charge.
        let isCharging = flag("IsCharging")
        // The time that matters now; 65535 means "still working it out".
        let minutes = number(isCharging ? "AvgTimeToFull" : "AvgTimeToEmpty").flatMap { $0 >= 65_535 ? nil : $0 }
        // Milliamps (a negative number when flowing out) and millivolts.
        let milliamps = (properties["Amperage"] as? NSNumber)?.int64Value
        // Its voltage.
        let millivolts = number("Voltage")
        // The charger.
        let charger = properties["AdapterDetails"] as? [String: Any]
        // Together.
        return BatteryDetails(
            percent: Int((Double(charge) / Double(full) * 100).rounded()), isPluggedIn: isPluggedIn,
            isCharging: isCharging, isFull: flag("FullyCharged"),
            // Nothing to count down while it neither fills nor empties.
            minutesLeft: isPluggedIn && !isCharging ? nil : minutes, cycles: number("CycleCount"),
            // Apple silicon's own measurement first, then Intel's.
            capacity: number("NominalChargeCapacity") ?? number("AppleRawMaxCapacity") ?? number("MaxCapacity"),
            designCapacity: number("DesignCapacity"),
            // Hundredths of a degree.
            celsius: number("Temperature").map { Double($0) / 100 },
            watts: milliamps.flatMap { current in millivolts.map { Double(current) * Double($0) / 1_000_000 } },
            chargerWatts: isPluggedIn ? (charger?["Watts"] as? NSNumber)?.intValue : nil)
    }
}

/// Reads the battery and says when it changes.
public protocol PowerSourceReading: Sendable {
    /// The battery now, or nil on Macs without one.
    func battery() async -> BatteryDetails?
    /// Something for every change macOS announces (plugged in, a percent less…), until the stream
    /// is dropped.
    func changes() -> AsyncStream<Void>
}

/// The battery through IOKit. Public API; no permission, no polling.
public actor PowerSourceBridge: PowerSourceReading {
    /// The shared instance.
    public static let shared = PowerSourceBridge()

    /// Creates a reader.
    public init() {}

    /// The battery now, or nil on Macs without one.
    public func battery() -> BatteryDetails? {
        // The battery's driver.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        // A desktop Mac.
        guard service != 0 else { return nil }
        // Released on return.
        defer { IOObjectRelease(service) }
        // Its properties.
        var properties: Unmanaged<CFMutableDictionary>?
        // Copied.
        guard IORegistryEntryCreateCFProperties(service, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS
        else { return nil }
        // Read.
        return (properties?.takeRetainedValue() as? [String: Any]).flatMap(BatteryDetails.parse)
    }

    /// Something for every change macOS announces.
    public nonisolated func changes() -> AsyncStream<Void> {
        // Only the latest matters.
        let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Watches until the stream is dropped.
        let watcher = PowerSourceWatcher { continuation.yield() }
        // Stopped with it.
        continuation.onTermination = { _ in watcher.stop() }
        // Ready.
        return stream
    }
}

/// Holds one power source notification on the main run loop.
final class PowerSourceWatcher: Sendable {
    /// The notification, until it's stopped. Only the main thread touches it.
    private struct Source: @unchecked Sendable {
        /// The run loop source.
        let source: CFRunLoopSource
    }
    /// What to run on a change; the notification keeps a pointer to it.
    private final class Handler: Sendable {
        /// Runs it.
        let run: @Sendable () -> Void

        /// Keeps it.
        /// - Parameter run: What to run.
        init(run: @escaping @Sendable () -> Void) {
            // Kept.
            self.run = run
        }
    }
    /// What to run, kept alive as long as the watcher.
    private let handler: Handler
    /// The notification, or nil when macOS refused.
    private let source: Source?

    /// Starts watching.
    /// - Parameter onChange: Runs on the main thread after each change.
    init(onChange: @escaping @Sendable () -> Void) {
        // Kept.
        let handler = Handler(run: onChange)
        // Kept for as long as the notification.
        self.handler = handler
        // The notification, pointing at the handler.
        let source = IOPSNotificationCreateRunLoopSource(
            { context in
                // The handler behind the pointer.
                guard let context else { return }
                // Run it.
                Unmanaged<Handler>.fromOpaque(context).takeUnretainedValue().run()
            }, Unmanaged.passUnretained(handler).toOpaque())?.takeRetainedValue()
        // Kept.
        self.source = source.map(Source.init)
        // On the main run loop, which always turns.
        if let source { CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode) }
    }

    /// Stops watching.
    func stop() {
        // Invalidated first, so it can't fire again.
        if let source { CFRunLoopSourceInvalidate(source.source) }
        // A change being delivered right now still needs the handler, so it lives until the main
        // thread is done with it.
        DispatchQueue.main.async { withExtendedLifetime(self) {} }
    }
}

/// A battery held in memory, for tests.
public actor MemoryPowerSource: PowerSourceReading {
    /// The battery.
    public private(set) var current: BatteryDetails?
    /// Where changes are announced.
    private let announcements: AsyncStream<Void>.Continuation
    /// What listeners read.
    private nonisolated let stream: AsyncStream<Void>

    /// Creates a battery.
    /// - Parameter battery: How it is.
    public init(_ battery: BatteryDetails?) {
        // Kept.
        current = battery
        // One listener is enough for a test.
        (stream, announcements) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    }

    /// Changes the battery and announces it.
    /// - Parameter battery: How it is now.
    public func set(_ battery: BatteryDetails?) {
        // Kept.
        current = battery
        // Announced.
        announcements.yield()
    }

    /// The battery.
    public func battery() -> BatteryDetails? {
        // As given.
        current
    }

    /// The announcements.
    public nonisolated func changes() -> AsyncStream<Void> {
        // The one stream.
        stream
    }
}
