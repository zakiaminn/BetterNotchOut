// Foundation provides UserDefaults.
import Foundation
// HelperInterface provides the controller.
import HelperInterface

/// One of the Mac's fans.
public struct FanReading: Equatable, Sendable, Identifiable {
    /// Which fan, from 0.
    public let id: Int
    /// Turns per minute now; 0 while it stands still.
    public let speed: Double
    /// The slowest it turns.
    public let minimum: Double
    /// The fastest it turns.
    public let maximum: Double
    /// Whether something other than the firmware sets its speed.
    public let isHeld: Bool

    /// Creates a reading.
    /// - Parameters:
    ///   - id: Which fan.
    ///   - speed: Turns per minute now.
    ///   - minimum: The slowest.
    ///   - maximum: The fastest.
    ///   - isHeld: Whether something other than the firmware sets its speed.
    public init(id: Int, speed: Double, minimum: Double, maximum: Double, isHeld: Bool = false) {
        // Kept.
        self.id = id
        // Kept.
        self.speed = speed
        // Kept.
        self.minimum = minimum
        // Kept.
        self.maximum = maximum
        // Kept.
        self.isHeld = isHeld
    }
}

/// Reads the fans.
public protocol FanReadingSource: Sendable {
    /// Every fan, or an empty list on Macs without any.
    func fans() async -> [FanReading]
}

/// The System Management Controller for the app: reading only, because writing needs root and is
/// the helper's job.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.SMC.disabled -bool YES`.
public actor SMCBridge: FanReadingSource {
    /// The shared instance.
    public static let shared = SMCBridge()
    /// The bridge's kill switch (`SystemBridge.SMC.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "SMC")

    /// The controller.
    private let controller: any SMCAccess
    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults

    /// Creates a bridge.
    /// - Parameters:
    ///   - controller: The controller; tests pass one in memory.
    ///   - defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(controller: any SMCAccess = AppleSMC(), defaultsSuiteName: String? = nil) {
        // Kept.
        self.controller = controller
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Whether the controller may be used and answers.
    public func availability() async -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Every controller can count its keys.
        return await controller.read("#KEY") != nil ? .available : .symbolMissing(name: "AppleSMC")
    }

    /// Every fan, or an empty list on Macs without any.
    public func fans() async -> [FanReading] {
        // Switched off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return [] }
        // How many.
        let count = Int(await controller.number("FNum") ?? 0)
        // The fans.
        var fans: [FanReading] = []
        // Each one.
        for index in 0..<min(max(count, 0), 8) {
            // Its range; without one there's nothing to show.
            guard let minimum = await controller.number(SMCKey("F\(index)Mn")),
                let maximum = await controller.number(SMCKey("F\(index)Mx")), maximum > minimum
            else { continue }
            // Its speed now.
            let speed = await controller.number(SMCKey("F\(index)Ac")) ?? 0
            // Who sets it; the newest Macs write the key's last letters small.
            let current = await controller.number(SMCKey("F\(index)Md"))
            // The newer name.
            let newer = await controller.number(SMCKey("F\(index)md"))
            // Together.
            fans.append(
                FanReading(
                    id: index, speed: max(speed, 0), minimum: minimum, maximum: maximum,
                    isHeld: (current ?? newer ?? 0) == 1))
        }
        // In order.
        return fans
    }
}

/// Temperatures from the controller, for Intel Macs, whose sensors aren't on the HID event system.
public actor SMCTemperatureSensors: TemperatureSensing {
    /// The processor's and battery's keys on Intel Macs, by the names the summary looks for.
    static let names: [(key: SMCKey, name: String)] = [
        ("TC0P", "CPU proximity"), ("TC0D", "CPU die"), ("TC0E", "CPU core"), ("TC0F", "CPU core"),
        ("TB0T", "Battery"), ("TH0a", "NAND"),
    ]
    /// The controller.
    private let controller: any SMCAccess

    /// Creates sensors.
    /// - Parameter controller: The controller; tests pass one in memory.
    public init(controller: any SMCAccess = AppleSMC()) {
        // Kept.
        self.controller = controller
    }

    /// Whether the controller answers and isn't switched off.
    public func availability() async -> BridgeAvailability {
        // The same switch as the fans.
        guard !SMCBridge.killSwitch.isEngaged() else { return .killed }
        // Every controller can count its keys.
        return await controller.read("#KEY") != nil ? .available : .symbolMissing(name: "AppleSMC")
    }

    /// Every sensor this Mac has.
    public func readings() async -> [TemperatureReading] {
        // Switched off.
        guard !SMCBridge.killSwitch.isEngaged() else { return [] }
        // The sensors.
        var readings: [TemperatureReading] = []
        // Each known key.
        for sensor in Self.names {
            // Only those that exist.
            guard let celsius = await controller.number(sensor.key) else { continue }
            // Named for the summary.
            readings.append(TemperatureReading(sensor: sensor.name, celsius: celsius))
        }
        // Done.
        return readings
    }
}

/// Picks the temperature sensors for this Mac's processor.
public enum TemperatureSensors {
    /// The right reader.
    public static var forThisMac: any TemperatureSensing {
        // Apple silicon publishes them as HID events; Intel through the controller.
        SMCValue.isLittleEndian ? TemperatureSensorBridge.shared : SMCTemperatureSensors()
    }
}

/// Fans held in memory, for tests.
public actor MemoryFans: FanReadingSource {
    /// The fans.
    public private(set) var current: [FanReading]

    /// Creates fans.
    /// - Parameter fans: The fans.
    public init(_ fans: [FanReading]) {
        // Kept.
        current = fans
    }

    /// The fans.
    public func fans() -> [FanReading] {
        // As given.
        current
    }
}
