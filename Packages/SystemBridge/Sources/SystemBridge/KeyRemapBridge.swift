// Foundation runs the system's tool and reads its answer.
import Foundation

/// One key acting as another, by HID usage (the keyboard page and the key's number on it).
public struct KeyMapping: Equatable, Hashable, Sendable {
    /// The key that's pressed.
    public let source: UInt64
    /// The key the system sees.
    public let destination: UInt64

    /// Creates a mapping.
    /// - Parameters:
    ///   - source: The key that's pressed.
    ///   - destination: The key the system sees.
    public init(source: UInt64, destination: UInt64) {
        // Kept.
        self.source = source
        // Kept.
        self.destination = destination
    }

    /// Caps Lock as F18, a key no keyboard has, so holding it can be noticed without locking
    /// capitals or lighting the light.
    public static let capsLockAsF18 = KeyMapping(source: 0x7_0000_0039, destination: 0x7_0000_006D)
}

/// Makes Caps Lock act as F18, and puts it back.
public protocol KeyRemapping: Sendable {
    /// Maps Caps Lock to F18, next to whatever else is mapped.
    /// - Returns: Whether Caps Lock now is F18.
    func begin() async -> Bool
    /// Puts the mapping back as it was before `begin`.
    func end() async
}

/// Remaps Caps Lock with `hidutil`, macOS's own tool for it, which needs no permission.
///
/// The mapping belongs to the login session, not to the app, so it would outlive a crash. A small
/// shell waits on a pipe from the app and puts the original mapping back when the pipe closes:
/// when `end` is called, when the app quits, and when it's killed. Mappings the user made
/// themselves are kept the whole time.
public actor KeyRemapBridge: KeyRemapping {
    /// The shared instance; it does nothing outside a real app bundle, so tests can't remap the
    /// keyboard they're run from.
    public static let shared = KeyRemapBridge(isAllowed: Bundle.main.bundlePath.hasSuffix(".app"))

    /// The system's tool.
    static let toolPath = "/usr/bin/hidutil"
    /// Waits for the pipe to close, then runs the tool with the original mapping. `$0` is the tool.
    static let keeperScript = "while read -r _; do :; done; exec \"$0\" property --set \"$1\""

    /// The tool to run; tests use a script of their own.
    private let tool: String
    /// Whether anything may be changed.
    private let isAllowed: Bool
    /// Finishes when the waiting shell is done; nil while Caps Lock isn't remapped.
    private var keeper: AsyncStream<Int32>?
    /// The writing end of the pipe it waits on.
    private var lifeline: FileHandle?

    /// Creates a bridge.
    /// - Parameters:
    ///   - tool: The tool to run.
    ///   - isAllowed: Whether anything may be changed.
    public init(tool: String = "/usr/bin/hidutil", isAllowed: Bool) {
        // Kept.
        self.tool = tool
        // Kept.
        self.isAllowed = isAllowed
    }

    /// Maps Caps Lock to F18, next to whatever else is mapped.
    /// - Returns: Whether Caps Lock now is F18.
    public func begin() async -> Bool {
        // Already done.
        guard keeper == nil else { return true }
        // Not from tests.
        guard isAllowed, let output = await Self.run(tool, ["property", "--get", "UserKeyMapping"]) else {
            return false
        }
        // What's mapped now; something unreadable is left alone, since it couldn't be put back.
        guard let original = Self.parse(output) else { return false }
        // The user already does this themselves: nothing to change, and nothing to put back.
        guard !original.contains(.capsLockAsF18) else { return true }
        // The shell first, so there's never a mapping without someone to undo it.
        guard startKeeper(restoring: original) else { return false }
        // The user's others, without one for Caps Lock.
        let wanted = original.filter { $0.source != KeyMapping.capsLockAsF18.source } + [.capsLockAsF18]
        // Applied.
        _ = await Self.run(tool, ["property", "--set", Self.argument(for: wanted)])
        // Checked, because the tool says nothing when it's refused.
        let result = await Self.run(tool, ["property", "--get", "UserKeyMapping"]).flatMap(Self.parse)
        // Done.
        if result?.contains(.capsLockAsF18) == true { return true }
        // Refused: as it was.
        await end()
        // Not remapped.
        return false
    }

    /// Puts the mapping back as it was before `begin`.
    public func end() async {
        // Nothing was changed.
        guard let keeper, let lifeline else { return }
        // Only once.
        self.keeper = nil
        // Gone with it.
        self.lifeline = nil
        // The same thing that happens when the app dies.
        try? lifeline.close()
        // Until it's really back, which takes a few milliseconds.
        for await _ in keeper {}
    }

    /// Starts the shell that puts the mapping back.
    /// - Parameter original: The mapping to put back.
    private func startKeeper(restoring original: [KeyMapping]) -> Bool {
        // Closed by the system when the app dies, however it dies.
        let lifeline = Pipe()
        // No other program the app starts may hold it open.
        guard fcntl(lifeline.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC) == 0 else { return false }
        // The shell.
        let keeper = Process()
        // The system's.
        keeper.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Its script, the tool, and what to put back.
        keeper.arguments = ["-c", Self.keeperScript, tool, Self.argument(for: original)]
        // What it waits on: only the reading end, so nothing but this actor keeps the pipe open.
        keeper.standardInput = lifeline.fileHandleForReading
        // Quiet.
        keeper.standardOutput = FileHandle.nullDevice
        // Quiet.
        keeper.standardError = FileHandle.nullDevice
        // Told when it's done; waiting on a process from another thread can miss that.
        let (exits, exited) = AsyncStream<Int32>.makeStream()
        // Once.
        keeper.terminationHandler = { process in
            // How it went.
            exited.yield(process.terminationStatus)
            // Nothing more.
            exited.finish()
        }
        // May fail when the system is out of processes.
        do { try keeper.run() } catch { return false }
        // Not stopped with the app's group, e.g. by ⌃C in a terminal.
        _ = setpgid(keeper.processIdentifier, keeper.processIdentifier)
        // Kept.
        self.keeper = exits
        // Kept open.
        self.lifeline = lifeline.fileHandleForWriting
        // Waiting.
        return true
    }

    /// Runs the tool without blocking a thread.
    /// - Parameters:
    ///   - tool: The tool.
    ///   - arguments: What to ask it.
    /// - Returns: What it printed, or nil when it failed.
    private static func run(_ tool: String, _ arguments: [String]) async -> String? {
        // The tool.
        let process = Process()
        // Its path.
        process.executableURL = URL(fileURLWithPath: tool)
        // The question.
        process.arguments = arguments
        // Its answer.
        let output = Pipe()
        // Read below.
        process.standardOutput = output
        // Not interesting.
        process.standardError = FileHandle.nullDevice
        // Nothing to type.
        process.standardInput = FileHandle.nullDevice
        // Told when it's done.
        let (exits, exited) = AsyncStream<Int32>.makeStream()
        // Once.
        process.terminationHandler = { process in
            // How it went.
            exited.yield(process.terminationStatus)
            // Nothing more.
            exited.finish()
        }
        // Missing tool.
        do { try process.run() } catch { return nil }
        // A few lines at most, which fit in the pipe, so reading can wait until it's done.
        guard await exits.first(where: { _ in true }) == 0 else { return nil }
        // Everything it printed.
        let data = (try? output.fileHandleForReading.readToEnd()) ?? nil
        // Its answer.
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    /// Reads the tool's list of mappings.
    /// - Parameter output: What it printed: "(null)", or a list in the old property list style.
    /// - Returns: The mappings, or nil when it can't be read.
    static func parse(_ output: String) -> [KeyMapping]? {
        // Without the line's end.
        let text = output.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing mapped.
        if text.isEmpty || text == "(null)" { return [] }
        // The old style, with numbers as text.
        guard let list = try? PropertyListSerialization.propertyList(from: Data(text.utf8), format: nil) as? [Any]
        else {
            return nil
        }
        // Each entry.
        let mappings = list.compactMap { entry -> KeyMapping? in
            // Both keys.
            guard let entry = entry as? [String: Any], let source = number(entry["HIDKeyboardModifierMappingSrc"]),
                let destination = number(entry["HIDKeyboardModifierMappingDst"])
            else { return nil }
            // As numbers.
            return KeyMapping(source: source, destination: destination)
        }
        // All of them or none: a forgotten one couldn't be put back.
        return mappings.count == list.count ? mappings : nil
    }

    /// Reads a number written as a number or as text.
    /// - Parameter value: The value.
    private static func number(_ value: Any?) -> UInt64? {
        // As a number.
        if let number = value as? NSNumber { return number.uint64Value }
        // As text, maybe hexadecimal.
        guard let text = value as? String else { return nil }
        // "0x700000039", or "30064771129".
        return text.hasPrefix("0x") ? UInt64(text.dropFirst(2), radix: 16) : UInt64(text)
    }

    /// The tool's argument that sets a list of mappings.
    /// - Parameter mappings: The mappings.
    static func argument(for mappings: [KeyMapping]) -> String {
        // Each entry.
        let entries = mappings.map { mapping in
            // The names the tool wants.
            "{\"HIDKeyboardModifierMappingSrc\":\(mapping.source),\"HIDKeyboardModifierMappingDst\":\(mapping.destination)}"
        }
        // An empty list clears it.
        return "{\"UserKeyMapping\":[\(entries.joined(separator: ","))]}"
    }
}

/// A remapping that only remembers, for tests.
public actor MemoryKeyRemapper: KeyRemapping {
    /// Whether Caps Lock would be remapped now.
    public private(set) var isActive = false
    /// How often it was turned on.
    public private(set) var begins = 0
    /// Whether it works.
    private let works: Bool

    /// Creates the double.
    /// - Parameter works: Whether remapping works.
    public init(works: Bool = true) {
        // Kept.
        self.works = works
    }

    /// Remembers that it's on.
    public func begin() -> Bool {
        // Counted.
        begins += 1
        // If it works.
        isActive = works
        // The answer.
        return works
    }

    /// Remembers that it's off.
    public func end() {
        // As before.
        isActive = false
    }
}
