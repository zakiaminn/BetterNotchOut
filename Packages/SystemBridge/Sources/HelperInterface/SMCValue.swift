// Foundation provides Data helpers and unaligned loads.
import Foundation

/// A key of the System Management Controller: four ASCII characters, like "F0Ac" for the first
/// fan's speed.
public struct SMCKey: Hashable, Sendable, ExpressibleByStringLiteral, CustomStringConvertible {
    /// The four characters as one big-endian number, which is how the controller names keys.
    public let code: UInt32

    /// Creates a key from its number.
    /// - Parameter code: The four characters as one number.
    public init(code: UInt32) {
        // Kept.
        self.code = code
    }

    /// Creates a key from its characters; anything past the fourth is ignored.
    /// - Parameter name: Four ASCII characters.
    public init(_ name: String) {
        // Shift each character in, padding short names with spaces like the controller does.
        code = Array(name.utf8.prefix(4) + [32, 32, 32, 32]).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }

    /// Lets code write `let speed: SMCKey = "F0Ac"`.
    /// - Parameter value: Four ASCII characters.
    public init(stringLiteral value: String) {
        // The same as the plain initializer.
        self.init(value)
    }

    /// The four characters.
    public var description: String {
        // The bytes, most significant first.
        let bytes = [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> UInt32($0)) }
        // As text.
        return String(decoding: bytes, as: UTF8.self)
    }
}

/// What a key holds: its type and raw bytes.
public struct SMCValue: Equatable, Sendable {
    /// The controller's four-character type, like "flt " or "ui8 ".
    public let type: String
    /// The raw bytes, as the controller stores them.
    public let bytes: [UInt8]

    /// Creates a value.
    /// - Parameters:
    ///   - type: The four-character type.
    ///   - bytes: The raw bytes.
    public init(type: String, bytes: [UInt8]) {
        // Kept.
        self.type = type
        // Kept.
        self.bytes = bytes
    }

    /// Whether whole numbers are stored low byte first: they are on Apple silicon, not on Intel.
    public static var isLittleEndian: Bool {
        // Decided when the app is built for each processor.
        #if arch(arm64)
            // Apple silicon.
            return true
        #else
            // Intel.
            return false
        #endif
    }

    /// The value as a number, or nil when the type isn't one.
    public var number: Double? {
        // By type.
        switch type {
        // A 32-bit float, low byte first on every Mac that has it.
        case "flt ":
            // Four bytes, nothing else.
            guard bytes.count == 4 else { return nil }
            // As a float.
            let value = bytes.withUnsafeBytes { $0.loadUnaligned(as: Float.self) }
            // Never infinite or undefined.
            return value.isFinite ? Double(value) : nil
        // Fixed point with two binary places, high byte first (fans on Intel).
        case "fpe2": return bytes.count == 2 ? Double(UInt16(bytes[0]) << 8 | UInt16(bytes[1])) / 4 : nil
        // Signed fixed point with eight binary places, high byte first (temperatures on Intel).
        case "sp78":
            // Two bytes as a signed number, then scaled.
            return bytes.count == 2
                ? Double(Int16(bitPattern: UInt16(bytes[0]) << 8 | UInt16(bytes[1]))) / 256 : nil
        // Whole numbers and flags of any size.
        case "ui8 ", "ui16", "ui32", "flag", "hex_": return Double(integer)
        // Text, tables and everything else.
        default: return nil
        }
    }

    /// The bytes as one whole number, in this Mac's order.
    private var integer: UInt64 {
        // Most significant first.
        let ordered = Self.isLittleEndian ? bytes.reversed() : bytes
        // At most eight bytes fit.
        return ordered.suffix(8).reduce(0) { $0 << 8 | UInt64($1) }
    }

    /// This value with another number, in the same type and size; nil when the type can't hold it.
    /// - Parameter number: The number.
    public func replacing(with number: Double) -> SMCValue? {
        // Only real, positive numbers are ever written.
        guard number.isFinite, number >= 0 else { return nil }
        // By type.
        switch type {
        // A 32-bit float.
        case "flt ":
            // Its bytes.
            return SMCValue(type: type, bytes: withUnsafeBytes(of: Float(number)) { Array($0) })
        // Fixed point with two binary places.
        case "fpe2":
            // The most it holds.
            guard number * 4 <= Double(UInt16.max) else { return nil }
            // Scaled.
            let raw = UInt16(number * 4)
            // High byte first.
            return SMCValue(type: type, bytes: [UInt8(raw >> 8), UInt8(raw & 0xFF)])
        // Whole numbers.
        case "ui8 ", "ui16", "ui32", "flag", "hex_":
            // Must fit the key's size.
            guard (1...4).contains(bytes.count), number < pow(256, Double(bytes.count)) else { return nil }
            // As a whole number.
            let raw = UInt64(number)
            // Low byte first.
            let low = (0..<bytes.count).map { UInt8(truncatingIfNeeded: raw >> UInt64($0 * 8)) }
            // In this Mac's order.
            return SMCValue(type: type, bytes: Self.isLittleEndian ? low : low.reversed())
        // Nothing else is written.
        default: return nil
        }
    }
}

/// Why the controller couldn't be changed.
public enum SMCError: Error, Equatable, Sendable {
    /// The controller isn't there or won't open.
    case unavailable
    /// This Mac has no such key.
    case missingKey(String)
    /// The bytes don't match the key's size.
    case wrongSize(String)
    /// The controller said no, usually because the caller isn't root.
    case refused(String)
}

/// Reads and writes the System Management Controller.
///
/// Reading works for everyone; writing needs root, so only the helper does it.
public protocol SMCAccess: Sendable {
    /// What a key holds, or nil when this Mac doesn't have it.
    /// - Parameter key: The key.
    func read(_ key: SMCKey) async -> SMCValue?
    /// Changes a key.
    /// - Parameters:
    ///   - value: The new value, the same size as the old one.
    ///   - key: The key.
    func write(_ value: SMCValue, to key: SMCKey) async throws
    /// Every key whose name starts with some text, in the controller's order.
    /// - Parameter prefixes: The beginnings.
    func keys(startingWith prefixes: [String]) async -> [SMCKey]
}

extension SMCAccess {
    /// A key's number, or nil.
    /// - Parameter key: The key.
    public func number(_ key: SMCKey) async -> Double? {
        // Read, then decoded.
        await read(key)?.number
    }

    /// Writes a number in the key's own type.
    /// - Parameters:
    ///   - number: The number.
    ///   - key: The key.
    public func set(_ number: Double, for key: SMCKey) async throws {
        // Its type and size come from what's there now.
        guard let current = await read(key) else { throw SMCError.missingKey(key.description) }
        // As the key's type.
        guard let value = current.replacing(with: number) else { throw SMCError.wrongSize(key.description) }
        // Written.
        try await write(value, to: key)
    }
}

/// A controller held in memory, for tests.
public actor MemorySMC: SMCAccess {
    /// Every key and its value.
    public private(set) var values: [SMCKey: SMCValue]
    /// Every write, oldest first.
    public private(set) var writes: [Write] = []
    /// Keys that refuse to be written.
    private var locked: Set<SMCKey> = []

    /// One write.
    public struct Write: Equatable, Sendable {
        /// The key.
        public let key: SMCKey
        /// What was written.
        public let value: SMCValue
    }

    /// Creates a controller.
    /// - Parameter values: Its keys.
    public init(_ values: [SMCKey: SMCValue]) {
        // Kept.
        self.values = values
    }

    /// Changes a key from outside, as the hardware would.
    /// - Parameters:
    ///   - number: The new number.
    ///   - key: The key.
    public func simulate(_ number: Double, for key: SMCKey) {
        // In the key's own type.
        values[key] = values[key]?.replacing(with: number)
    }

    /// Makes keys refuse writes, or accept them again.
    /// - Parameter keys: The keys that refuse.
    public func lock(_ keys: Set<SMCKey>) {
        // Kept.
        locked = keys
    }

    /// Forgets the writes so far.
    public func forgetWrites() {
        // Empty.
        writes = []
    }

    /// What a key holds.
    /// - Parameter key: The key.
    public func read(_ key: SMCKey) -> SMCValue? {
        // As stored.
        values[key]
    }

    /// Changes a key and remembers it.
    /// - Parameters:
    ///   - value: The new value.
    ///   - key: The key.
    public func write(_ value: SMCValue, to key: SMCKey) throws {
        // Only keys that exist.
        guard let current = values[key] else { throw SMCError.missingKey(key.description) }
        // Of the same size.
        guard current.bytes.count == value.bytes.count else { throw SMCError.wrongSize(key.description) }
        // Not the locked ones.
        guard !locked.contains(key) else { throw SMCError.refused(key.description) }
        // Changed.
        values[key] = value
        // Remembered.
        writes.append(Write(key: key, value: value))
    }

    /// The keys with one of the beginnings, sorted.
    /// - Parameter prefixes: The beginnings.
    public func keys(startingWith prefixes: [String]) -> [SMCKey] {
        // Each key that starts with one of them.
        values.keys.filter { key in prefixes.contains { key.description.hasPrefix($0) } }
            // In a stable order.
            .sorted { $0.code < $1.code }
    }
}
