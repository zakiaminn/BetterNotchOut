// Foundation provides byte buffers.
import Foundation
// IOKit provides the controller's driver.
import IOKit

/// The System Management Controller through its driver, `AppleSMC`.
///
/// The driver's interface isn't documented: it takes and returns one 80-byte record. The places of
/// the fields used here are the same on Intel and Apple silicon.
public actor AppleSMC: SMCAccess {
    /// The record's size in bytes.
    static let recordSize = 80
    /// The driver's one method for single keys.
    private static let selector: UInt32 = 2
    /// What to do with a key.
    private enum Command: UInt8 {
        /// Read its bytes.
        case read = 5
        /// Write its bytes.
        case write = 6
        /// Name the key at a position.
        case keyAtIndex = 8
        /// Read its type and size.
        case info = 9
    }
    /// Where each field sits in the record.
    private enum Offset {
        /// The key.
        static let key = 0
        /// The size of the key's bytes.
        static let size = 28
        /// The key's type.
        static let type = 32
        /// The controller's answer: 0 is fine.
        static let result = 40
        /// The command.
        static let command = 42
        /// The position, for `keyAtIndex`.
        static let index = 44
        /// The key's bytes.
        static let bytes = 48
    }

    /// The connection to the driver, or 0 before it's opened.
    private var connection: io_connect_t = 0
    /// Every key's type and size, kept because they never change.
    private var known: [SMCKey: (size: Int, type: String)] = [:]
    /// Every key's name, listed once.
    private var listed: [SMCKey]?

    /// Creates the connection; the driver is opened on first use.
    public init() {}

    /// Closes the connection.
    deinit {
        // Only if it was opened.
        if connection != 0 { IOServiceClose(connection) }
    }

    /// Whether the driver opens.
    public func isAvailable() -> Bool {
        // Opened now if it wasn't.
        open()
    }

    /// What a key holds, or nil when this Mac doesn't have it.
    /// - Parameter key: The key.
    public func read(_ key: SMCKey) -> SMCValue? {
        // Its type and size.
        guard let info = info(of: key) else { return nil }
        // Asks for its bytes.
        guard let answer = call(.read, key: key, size: info.size) else { return nil }
        // The bytes that belong to it.
        return SMCValue(type: info.type, bytes: Array(answer[Offset.bytes..<Offset.bytes + info.size]))
    }

    /// Changes a key; only root may.
    /// - Parameters:
    ///   - value: The new value.
    ///   - key: The key.
    public func write(_ value: SMCValue, to key: SMCKey) throws {
        // The driver.
        guard open() else { throw SMCError.unavailable }
        // Its type and size.
        guard let info = info(of: key) else { throw SMCError.missingKey(key.description) }
        // Exactly its size and type.
        guard value.bytes.count == info.size, value.type == info.type else {
            throw SMCError.wrongSize(key.description)
        }
        // Written.
        guard call(.write, key: key, size: info.size, bytes: value.bytes) != nil else {
            // Usually not root.
            throw SMCError.refused(key.description)
        }
    }

    /// Every key whose name starts with some text.
    /// - Parameter prefixes: The beginnings.
    public func keys(startingWith prefixes: [String]) -> [SMCKey] {
        // Listed once; there are a couple of thousand.
        let all = listed ?? list()
        // Kept.
        listed = all
        // The ones asked for.
        return all.filter { key in prefixes.contains { key.description.hasPrefix($0) } }
    }

    /// Names every key, by asking for each position.
    private func list() -> [SMCKey] {
        // How many there are: always stored high byte first, whatever the processor.
        guard let count = read("#KEY")?.bytes.reduce(UInt32(0), { $0 << 8 | UInt32($1) }), count < 10_000 else {
            return []
        }
        // Each position.
        return (0..<count).compactMap { index in
            // Its name.
            guard let answer = call(.keyAtIndex, key: SMCKey(code: 0), index: index) else { return nil }
            // As a key.
            return SMCKey(code: Self.number(in: answer, at: Offset.key))
        }
    }

    /// A key's type and size, or nil when this Mac doesn't have it.
    /// - Parameter key: The key.
    private func info(of key: SMCKey) -> (size: Int, type: String)? {
        // Known already.
        if let info = known[key] { return info }
        // Asked.
        guard let answer = call(.info, key: key) else { return nil }
        // Its size.
        let size = Int(Self.number(in: answer, at: Offset.size))
        // At most what fits in the record.
        guard size > 0, size <= Self.recordSize - Offset.bytes else { return nil }
        // Its type, written like a key.
        let info = (size: size, type: SMCKey(code: Self.number(in: answer, at: Offset.type)).description)
        // Kept.
        known[key] = info
        // Found.
        return info
    }

    /// Opens the driver if it isn't open.
    private func open() -> Bool {
        // Already.
        guard connection == 0 else { return true }
        // The driver.
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        // Not a Mac that has one (a virtual machine).
        guard service != 0 else { return false }
        // Not needed once it's open.
        defer { IOObjectRelease(service) }
        // Opened.
        return IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess
    }

    /// Sends one record and returns the answer, or nil when the driver or the controller refuses.
    /// - Parameters:
    ///   - command: What to do.
    ///   - key: The key.
    ///   - size: The size of its bytes.
    ///   - index: The position, for `keyAtIndex`.
    ///   - bytes: The bytes to write.
    private func call(
        _ command: Command, key: SMCKey, size: Int = 0, index: UInt32 = 0, bytes: [UInt8] = []
    ) -> [UInt8]? {
        // The driver.
        guard open() else { return nil }
        // The question.
        var question = [UInt8](repeating: 0, count: Self.recordSize)
        // Which key.
        Self.store(key.code, in: &question, at: Offset.key)
        // How many bytes.
        Self.store(UInt32(size), in: &question, at: Offset.size)
        // What to do.
        question[Offset.command] = command.rawValue
        // Which position.
        Self.store(index, in: &question, at: Offset.index)
        // What to write; callers keep it within the record.
        for (offset, byte) in bytes.enumerated() { question[Offset.bytes + offset] = byte }
        // The answer.
        var answer = [UInt8](repeating: 0, count: Self.recordSize)
        // Its size.
        var answerSize = Self.recordSize
        // Asked.
        let status = IOConnectCallStructMethod(
            connection, Self.selector, question, Self.recordSize, &answer, &answerSize)
        // The driver answered, in full, and the controller agreed.
        guard status == kIOReturnSuccess, answerSize == Self.recordSize, answer[Offset.result] == 0 else { return nil }
        // Done.
        return answer
    }

    /// Reads a 32-bit number from a record, in the processor's order.
    /// - Parameters:
    ///   - record: The record.
    ///   - offset: Where it starts.
    private static func number(in record: [UInt8], at offset: Int) -> UInt32 {
        // Four bytes.
        record.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self) }
    }

    /// Stores a 32-bit number in a record, in the processor's order.
    /// - Parameters:
    ///   - number: The number.
    ///   - record: The record.
    ///   - offset: Where it starts.
    private static func store(_ number: UInt32, in record: inout [UInt8], at offset: Int) {
        // Four bytes.
        record.withUnsafeMutableBytes { $0.storeBytes(of: number, toByteOffset: offset, as: UInt32.self) }
    }
}
