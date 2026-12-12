// Foundation provides dictionaries bridged from Core Foundation.
import Foundation
// IOKit provides the registry.
import IOKit

/// One accessory's battery, as the IOKit registry reports it.
public struct DeviceBattery: Identifiable, Equatable, Sendable {
    /// What kind of accessory, for its icon.
    public enum Kind: String, Sendable {
        /// A keyboard.
        case keyboard
        /// A mouse.
        case mouse
        /// A trackpad.
        case trackpad
        /// Anything else.
        case other

        /// An SF Symbol for the kind.
        public var symbol: String {
            // Pick by kind.
            switch self {
            // A keyboard.
            case .keyboard: "keyboard"
            // A mouse.
            case .mouse: "magicmouse"
            // A trackpad.
            case .trackpad: "rectangle.and.hand.point.up.left"
            // Generic.
            case .other: "battery.75percent"
            }
        }
    }

    /// A stable key: the serial number or address, else the registry entry.
    public let id: String
    /// The accessory's name.
    public let name: String
    /// Charge, from 0 to 100.
    public let percent: Int
    /// What it is.
    public let kind: Kind

    /// Creates a battery reading.
    /// - Parameters:
    ///   - id: A stable key.
    ///   - name: The name.
    ///   - percent: Charge, 0 to 100.
    ///   - kind: What it is.
    public init(id: String, name: String, percent: Int, kind: Kind) {
        // The key.
        self.id = id
        // The name.
        self.name = name
        // Within range.
        self.percent = min(max(percent, 0), 100)
        // The kind.
        self.kind = kind
    }

    /// Reads a battery from one registry entry's properties, or nil when it reports none.
    /// - Parameters:
    ///   - properties: The entry's properties.
    ///   - registryID: The entry's ID, used when it has no serial number or address.
    public static func parse(_ properties: [String: Any], registryID: UInt64) -> DeviceBattery? {
        // Only entries with a battery level.
        guard let percent = (properties["BatteryPercent"] as? NSNumber)?.intValue else { return nil }
        // Its name.
        let name = (properties["Product"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Accessory"
        // A stable key.
        let id =
            (properties["SerialNumber"] as? String) ?? (properties["DeviceAddress"] as? String)
            ?? "registry-\(registryID)"
        // The name in lower case, to guess the kind.
        let lower = name.lowercased()
        // Guess the kind from the name.
        let kind: Kind =
            lower.contains("keyboard")
            ? .keyboard : lower.contains("trackpad") ? .trackpad : lower.contains("mouse") ? .mouse : .other
        // Done.
        return DeviceBattery(id: id, name: name, percent: percent, kind: kind)
    }
}

/// Reads accessory batteries.
public protocol DeviceBatteryReading: Sendable {
    /// Every accessory that reports a battery, sorted by name.
    func batteries() async -> [DeviceBattery]
}

/// Accessory batteries from the IOKit registry: Magic Keyboard, Mouse and Trackpad, and other
/// Bluetooth accessories that publish `BatteryPercent`. Public API; no permission needed.
public actor IOKitBatteryReader: DeviceBatteryReading {
    /// The registry classes that carry `BatteryPercent`.
    static let classes = [
        "AppleDeviceManagementHIDEventService", "AppleBluetoothHIDKeyboard", "BNBMouseDevice", "BNBTrackpadDevice",
    ]

    /// Creates a reader.
    public init() {}

    /// Every accessory that reports a battery, sorted by name.
    public func batteries() -> [DeviceBattery] {
        // Keyed by ID, so one accessory listed under two classes counts once.
        var found: [String: DeviceBattery] = [:]
        // Each class.
        for name in Self.classes {
            // Each entry of it.
            for battery in Self.entries(of: name) {
                // Keep it.
                found[battery.id] = battery
            }
        }
        // Sorted by name.
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Reads every registry entry of a class.
    /// - Parameter className: The class.
    private static func entries(of className: String) -> [DeviceBattery] {
        // The iterator.
        var iterator: io_iterator_t = 0
        // Find the entries (the matching dictionary is consumed by the call).
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(className), &iterator) == KERN_SUCCESS
        else { return [] }
        // Released on return.
        defer { IOObjectRelease(iterator) }
        // The batteries.
        var batteries: [DeviceBattery] = []
        // Walk the entries.
        var entry = IOIteratorNext(iterator)
        // Until none are left.
        while entry != 0 {
            // Read this one.
            if let battery = read(entry) { batteries.append(battery) }
            // Release it.
            IOObjectRelease(entry)
            // The next one.
            entry = IOIteratorNext(iterator)
        }
        // Done.
        return batteries
    }

    /// Reads one entry's battery.
    /// - Parameter entry: The registry entry.
    private static func read(_ entry: io_registry_entry_t) -> DeviceBattery? {
        // Its properties.
        var properties: Unmanaged<CFMutableDictionary>?
        // Copy them.
        guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
            let dictionary = properties?.takeRetainedValue() as? [String: Any]
        else { return nil }
        // Its registry ID.
        var registryID: UInt64 = 0
        // Read it (zero if it fails).
        IORegistryEntryGetRegistryEntryID(entry, &registryID)
        // Parse.
        return DeviceBattery.parse(dictionary, registryID: registryID)
    }
}

/// Batteries held in memory, for tests.
public actor MemoryBatteryReader: DeviceBatteryReading {
    /// What `batteries()` returns.
    public var current: [DeviceBattery]

    /// Creates a reader with batteries.
    /// - Parameter batteries: The batteries.
    public init(_ batteries: [DeviceBattery] = []) {
        // Store them.
        current = batteries
    }

    /// Replaces the batteries.
    /// - Parameter batteries: The new readings.
    public func set(_ batteries: [DeviceBattery]) {
        // Store them.
        current = batteries
    }

    /// The batteries, sorted by name.
    public func batteries() -> [DeviceBattery] {
        // Sorted like the real one.
        current.sorted { $0.name < $1.name }
    }
}
