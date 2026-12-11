// Foundation provides UserDefaults.
import Foundation

/// A type that can be stored in user defaults by the settings store.
///
/// Bool, Int, Double and String conform out of the box. A String-backed enum conforms by
/// declaring `extension MyEnum: SettingValue {}`; the default implementation below does the rest.
public protocol SettingValue: Sendable, Equatable {
    /// Reads a value of this type, or nil when the key is missing or holds another type.
    /// - Parameters:
    ///   - defaults: The defaults database.
    ///   - key: The key to read.
    static func read(from defaults: UserDefaults, key: String) -> Self?

    /// Writes this value.
    /// - Parameters:
    ///   - defaults: The defaults database.
    ///   - key: The key to write.
    func write(to defaults: UserDefaults, key: String)
}

/// Bool settings are stored as property-list booleans.
extension Bool: SettingValue {
    /// Reads a Bool, ignoring keys that hold another type.
    public static func read(from defaults: UserDefaults, key: String) -> Bool? {
        // `as? Bool` rejects strings and dates but accepts the NSNumber booleans defaults stores.
        defaults.object(forKey: key) as? Bool
    }

    /// Writes the Bool.
    public func write(to defaults: UserDefaults, key: String) {
        // Store as a property-list boolean.
        defaults.set(self, forKey: key)
    }
}

/// Int settings are stored as property-list integers.
extension Int: SettingValue {
    /// Reads an Int, ignoring keys that hold another type.
    public static func read(from defaults: UserDefaults, key: String) -> Int? {
        // Only exact integers pass; 0.25 stays nil.
        defaults.object(forKey: key) as? Int
    }

    /// Writes the Int.
    public func write(to defaults: UserDefaults, key: String) {
        // Store as a property-list integer.
        defaults.set(self, forKey: key)
    }
}

/// Double settings are stored as property-list reals.
extension Double: SettingValue {
    /// Reads a Double, ignoring keys that hold another type.
    public static func read(from defaults: UserDefaults, key: String) -> Double? {
        // Integers stored by hand (`defaults write … -int 1`) also read back as Double.
        (defaults.object(forKey: key) as? NSNumber)?.doubleValue
    }

    /// Writes the Double.
    public func write(to defaults: UserDefaults, key: String) {
        // Store as a property-list real.
        defaults.set(self, forKey: key)
    }
}

/// String settings are stored as property-list strings.
extension String: SettingValue {
    /// Reads a String, ignoring keys that hold another type.
    public static func read(from defaults: UserDefaults, key: String) -> String? {
        // Only real strings pass.
        defaults.object(forKey: key) as? String
    }

    /// Writes the String.
    public func write(to defaults: UserDefaults, key: String) {
        // Store as a property-list string.
        defaults.set(self, forKey: key)
    }
}

/// String lists (app bundle IDs, tab IDs, display IDs) are stored as property-list arrays.
extension Array: SettingValue where Element == String {
    /// Reads a list of strings, ignoring keys that hold another type.
    public static func read(from defaults: UserDefaults, key: String) -> [String]? {
        // `as? [String]` rejects arrays holding anything but strings.
        defaults.object(forKey: key) as? [String]
    }

    /// Writes the list.
    public func write(to defaults: UserDefaults, key: String) {
        // Store as a property-list array of strings.
        defaults.set(self, forKey: key)
    }
}

/// String-backed enums store their raw value, so renaming a Swift case never breaks old settings.
extension SettingValue where Self: RawRepresentable, RawValue == String {
    /// Reads the raw string and converts it, treating unknown raw values as missing.
    public static func read(from defaults: UserDefaults, key: String) -> Self? {
        // Read the stored raw value.
        guard let raw = defaults.string(forKey: key) else {
            // Nothing stored yet.
            return nil
        }
        // Convert it; an unknown value falls back to the key's default.
        return Self(rawValue: raw)
    }

    /// Writes the raw string.
    public func write(to defaults: UserDefaults, key: String) {
        // Store the stable raw value, not the Swift case name.
        defaults.set(rawValue, forKey: key)
    }
}

/// A typed settings key: a defaults name plus the value used when nothing is stored.
///
/// Declare keys as static constants in the file that owns them, so each feature keeps its
/// settings next to its code:
///
///     enum TimerSettings {
///         static let alarmRepeats = SettingKey<Int>("timer.alarmRepeats", default: 3)
///     }
public struct SettingKey<Value: SettingValue>: Sendable, Hashable {
    /// The user-defaults key. Use dotted, lowercase-camel names grouped by area: `island.hoverOpenDelay`.
    public let name: String
    /// The value read when nothing is stored.
    public let defaultValue: Value

    /// Creates a key.
    /// - Parameters:
    ///   - name: The user-defaults key.
    ///   - defaultValue: The value used when nothing is stored.
    public init(_ name: String, default defaultValue: Value) {
        // Remember the defaults key.
        self.name = name
        // Remember the fallback.
        self.defaultValue = defaultValue
    }

    /// Two keys are the same key when their names match.
    public static func == (lhs: SettingKey<Value>, rhs: SettingKey<Value>) -> Bool {
        // The name is the identity; defaults are an attribute.
        lhs.name == rhs.name
    }

    /// Hashes by name, matching `==`.
    public func hash(into hasher: inout Hasher) {
        // Only the name participates.
        hasher.combine(name)
    }
}
