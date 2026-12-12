// CoreFoundation types cross the private calls.
import CoreFoundation
// Foundation provides UserDefaults.
import Foundation

/// One temperature sensor.
public struct TemperatureReading: Equatable, Sendable {
    /// The sensor's own name, like "PMU tdie4".
    public let sensor: String
    /// Degrees Celsius.
    public let celsius: Double

    /// Creates a reading.
    /// - Parameters:
    ///   - sensor: The sensor's own name.
    ///   - celsius: Degrees Celsius.
    public init(sensor: String, celsius: Double) {
        // Kept.
        self.sensor = sensor
        // Kept.
        self.celsius = celsius
    }
}

/// The temperatures worth showing, one per part of the Mac.
public struct TemperatureSummary: Equatable, Sendable {
    /// The hottest spot of the processor (which holds the graphics too on Apple silicon).
    public let chip: Double?
    /// The battery's hottest cell.
    public let battery: Double?
    /// The built-in storage.
    public let storage: Double?

    /// Creates a summary.
    /// - Parameters:
    ///   - chip: The processor.
    ///   - battery: The battery.
    ///   - storage: The storage.
    public init(chip: Double? = nil, battery: Double? = nil, storage: Double? = nil) {
        // Kept.
        self.chip = chip
        // Kept.
        self.battery = battery
        // Kept.
        self.storage = storage
    }

    /// Picks each part's hottest sensor by the names the sensors go by.
    /// - Parameter readings: Every sensor.
    public init(_ readings: [TemperatureReading]) {
        /// The hottest believable sensor whose name contains one of some words.
        /// - Parameter words: The words, in lower case.
        func hottest(_ words: [String]) -> Double? {
            // Sensors that are off read zero, and broken ones read nonsense.
            readings.filter { reading in
                // A temperature a running Mac can have.
                (5...125).contains(reading.celsius)
                    // And one of the words.
                    && words.contains { reading.sensor.lowercased().contains($0) }
            }
            // The highest.
            .map(\.celsius).max()
        }
        // The die, its performance and efficiency cores, and Intel's processor sensors.
        chip = hottest(["tdie", "pacc mtr", "eacc mtr", "soc mtr", "gpu mtr", "cpu"])
        // The battery's gauge.
        battery = hottest(["gas gauge battery", "battery"])
        // The flash chips.
        storage = hottest(["nand"])
    }
}

/// Reads temperature sensors.
public protocol TemperatureSensing: Sendable {
    /// Whether the sensors can be read, and if not, why.
    func availability() async -> BridgeAvailability
    /// Every sensor that answers.
    func readings() async -> [TemperatureReading]
}

/// Temperature sensors through IOKit's HID event system, where Apple silicon Macs publish them.
/// The calls aren't in the public headers, so they're looked up at run time.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.HIDSensors.disabled -bool YES`.
public actor TemperatureSensorBridge: TemperatureSensing {
    /// The shared instance.
    public static let shared = TemperatureSensorBridge()
    /// The bridge's kill switch (`SystemBridge.HIDSensors.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "HIDSensors")
    /// Where the calls live.
    static let frameworkPath = "/System/Library/Frameworks/IOKit.framework/IOKit"
    /// Apple's own usage page for sensors, and the usage for temperatures on it.
    private static let matching = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5]
    /// The event kind for temperatures.
    private static let temperatureEvent: Int64 = 15
    /// The field in that event that holds the degrees.
    private static let temperatureField: Int32 = 15 << 16

    /// `IOHIDEventSystemClientCreate(allocator)`: a client, owned by the caller.
    private typealias CreateFunction = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    /// `IOHIDEventSystemClientSetMatching(client, dictionary)`.
    private typealias MatchFunction = @convention(c) (CFTypeRef, CFDictionary) -> Int32
    /// `IOHIDEventSystemClientCopyServices(client)`: the sensors, owned by the caller.
    private typealias ServicesFunction = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    /// `IOHIDServiceClientCopyProperty(sensor, key)`: a property, owned by the caller.
    private typealias PropertyFunction = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    /// `IOHIDServiceClientCopyEvent(sensor, type, options, timestamp)`: a reading, owned by the caller.
    private typealias EventFunction = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    /// `IOHIDEventGetFloatValue(event, field)`.
    private typealias ValueFunction = @convention(c) (CFTypeRef, Int32) -> Double

    /// Every call, once all are found.
    private struct Functions {
        /// Makes a client.
        let create: CreateFunction
        /// Chooses the sensors.
        let match: MatchFunction
        /// Lists them.
        let services: ServicesFunction
        /// Names one.
        let property: PropertyFunction
        /// Reads one.
        let event: EventFunction
        /// The reading's number.
        let value: ValueFunction
    }

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened framework.
    private var framework: PrivateFramework?
    /// The calls.
    private var functions: Functions?
    /// The client, kept because making one is the slow part.
    private var client: CFTypeRef?
    /// The sensors and their names.
    private var sensors: [(service: CFTypeRef, name: String)] = []

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the framework and each call.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Found before.
        guard functions == nil else { return .available }
        // Open the framework once.
        if framework == nil { framework = PrivateFramework(path: Self.frameworkPath) }
        // Missing framework.
        guard let framework else { return .frameworkMissing(path: Self.frameworkPath) }
        // Each call, or the name of the missing one.
        guard let create = framework.function(named: "IOHIDEventSystemClientCreate", as: CreateFunction.self)
        else { return .symbolMissing(name: "IOHIDEventSystemClientCreate") }
        // Choosing.
        guard let match = framework.function(named: "IOHIDEventSystemClientSetMatching", as: MatchFunction.self)
        else { return .symbolMissing(name: "IOHIDEventSystemClientSetMatching") }
        // Listing.
        guard let list = framework.function(named: "IOHIDEventSystemClientCopyServices", as: ServicesFunction.self)
        else { return .symbolMissing(name: "IOHIDEventSystemClientCopyServices") }
        // Naming.
        guard let property = framework.function(named: "IOHIDServiceClientCopyProperty", as: PropertyFunction.self)
        else { return .symbolMissing(name: "IOHIDServiceClientCopyProperty") }
        // Reading.
        guard let event = framework.function(named: "IOHIDServiceClientCopyEvent", as: EventFunction.self)
        else { return .symbolMissing(name: "IOHIDServiceClientCopyEvent") }
        // The number.
        guard let value = framework.function(named: "IOHIDEventGetFloatValue", as: ValueFunction.self)
        else { return .symbolMissing(name: "IOHIDEventGetFloatValue") }
        // All of them.
        functions = Functions(
            create: create, match: match, services: list, property: property, event: event, value: value)
        // Ready.
        return .available
    }

    /// Every sensor that answers.
    public func readings() -> [TemperatureReading] {
        // Unavailable bridges read nothing.
        guard availability().isAvailable, let functions else { return [] }
        // The sensors, found once.
        if client == nil { connect(functions) }
        // Each one.
        return sensors.compactMap { sensor in
            // Its reading; some never answer.
            guard let event = functions.event(sensor.service, Self.temperatureEvent, 0, 0)?.takeRetainedValue()
            else { return nil }
            // Named.
            return TemperatureReading(sensor: sensor.name, celsius: functions.value(event, Self.temperatureField))
        }
    }

    /// Makes the client and lists the sensors.
    /// - Parameter functions: The calls.
    private func connect(_ functions: Functions) {
        // The client.
        guard let client = functions.create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        // Kept, or the sensors go away with it.
        self.client = client
        // Only temperatures.
        _ = functions.match(client, Self.matching as CFDictionary)
        // The sensors.
        let services = functions.services(client)?.takeRetainedValue() as? [AnyObject] ?? []
        // With their names.
        sensors = services.map { service in
            // What it calls itself.
            let name = functions.property(service, "Product" as CFString)?.takeRetainedValue() as? String
            // Nameless ones are kept; they just match nothing.
            return (service, name ?? "")
        }
    }
}

/// Sensors held in memory, for tests.
public actor MemoryTemperatureSensors: TemperatureSensing {
    /// What they read.
    public private(set) var current: [TemperatureReading]

    /// Creates sensors.
    /// - Parameter readings: What they read.
    public init(_ readings: [TemperatureReading] = []) {
        // Kept.
        current = readings
    }

    /// Changes what they read.
    /// - Parameter readings: The new readings.
    public func set(_ readings: [TemperatureReading]) {
        // Kept.
        current = readings
    }

    /// Always there.
    public func availability() -> BridgeAvailability {
        // Nothing to look up.
        .available
    }

    /// What they read.
    public func readings() -> [TemperatureReading] {
        // As given.
        current
    }
}
