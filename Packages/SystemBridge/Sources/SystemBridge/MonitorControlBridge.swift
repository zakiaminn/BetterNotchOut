// CoreFoundation types cross the private calls.
import CoreFoundation
// CoreGraphics provides display IDs.
import CoreGraphics
// Foundation provides UserDefaults.
import Foundation
// IOKit provides the registry the monitor connections are found in.
import IOKit

/// A setting a monitor understands over DDC/CI, by its number in the VESA standard (MCCS).
public enum MonitorSetting: UInt8, CaseIterable, Sendable {
    /// How bright the backlight is.
    case brightness = 0x10
    /// Contrast.
    case contrast = 0x12
    /// A color temperature preset.
    case colorPreset = 0x14
    /// Which socket it shows.
    case input = 0x60
}

/// A monitor setting's value and the most it goes to.
public struct MonitorLevel: Equatable, Sendable {
    /// The value now.
    public let current: Int
    /// The most.
    public let maximum: Int

    /// Creates a level.
    /// - Parameters:
    ///   - current: The value now.
    ///   - maximum: The most.
    public init(current: Int, maximum: Int) {
        // Kept.
        self.current = current
        // Kept.
        self.maximum = maximum
    }

    /// The value as a share of the most, from 0 to 1.
    public var share: Double {
        // Some monitors say 0.
        maximum > 0 ? min(max(Double(current) / Double(maximum), 0), 1) : 0
    }
}

/// The messages DDC/CI puts on the wire.
public enum DDCPacket {
    /// The monitor's address on the bus.
    static let address: UInt8 = 0x37
    /// The address messages claim to come from.
    static let source: UInt8 = 0x51
    /// How long an answer is.
    static let replyLength = 11

    /// Asks for a setting.
    /// - Parameters:
    ///   - setting: The setting.
    ///   - leavesOutSource: Some monitors only answer when the source address isn't in the checksum.
    static func question(_ setting: MonitorSetting, leavesOutSource: Bool = false) -> [UInt8] {
        // "Two bytes follow: read this one."
        let body: [UInt8] = [0x82, 0x01, setting.rawValue]
        // With its checksum.
        return body + [checksum(body, seed: leavesOutSource ? address << 1 : address << 1 ^ source)]
    }

    /// Changes a setting.
    /// - Parameters:
    ///   - setting: The setting.
    ///   - value: The new value.
    static func change(_ setting: MonitorSetting, to value: UInt16) -> [UInt8] {
        // "Four bytes follow: set this one to high byte, low byte."
        let body: [UInt8] = [0x84, 0x03, setting.rawValue, UInt8(value >> 8), UInt8(value & 0xFF)]
        // With its checksum.
        return body + [checksum(body, seed: address << 1 ^ source)]
    }

    /// Reads an answer, or nil when it's damaged or about something else.
    /// - Parameters:
    ///   - reply: The bytes.
    ///   - setting: The setting that was asked for.
    static func level(in reply: [UInt8], for setting: MonitorSetting) -> MonitorLevel? {
        // Whole, from the monitor, "reading follows", no error, about this setting.
        guard reply.count == replyLength, reply[2] == 0x02, reply[3] == 0x00, reply[4] == setting.rawValue
        else { return nil }
        // Undamaged; answers are summed as if sent to 0x50.
        guard checksum(Array(reply.dropLast()), seed: 0x50) == reply[10] else { return nil }
        // The most, then the value.
        return MonitorLevel(
            current: Int(reply[8]) << 8 | Int(reply[9]), maximum: Int(reply[6]) << 8 | Int(reply[7]))
    }

    /// The standard's checksum: every byte combined with exclusive or.
    /// - Parameters:
    ///   - bytes: The bytes.
    ///   - seed: The addresses, already combined.
    static func checksum(_ bytes: [UInt8], seed: UInt8) -> UInt8 {
        // One after another.
        bytes.reduce(seed, ^)
    }
}

/// One monitor's wire.
protocol MonitorWire {
    /// Sends bytes.
    /// - Parameter bytes: The message.
    func send(_ bytes: [UInt8]) -> Bool
    /// Receives an answer.
    /// - Parameter count: How many bytes.
    func receive(_ count: Int) -> [UInt8]?
}

/// Talks DDC/CI over a wire, trying again because monitors miss messages.
struct MonitorChannel {
    /// The wire.
    let wire: any MonitorWire
    /// How long a monitor needs to answer.
    var answerDelay: Duration = .milliseconds(50)
    /// How long it needs between messages.
    var messageGap: Duration = .milliseconds(20)
    /// How often to try.
    var attempts = 4

    /// Reads a setting, or nil when the monitor doesn't answer.
    /// - Parameters:
    ///   - setting: The setting.
    ///   - isolation: The caller's actor, which the wire stays on.
    func read(_ setting: MonitorSetting, isolation: isolated (any Actor)? = #isolation) async -> MonitorLevel? {
        // A few times.
        for attempt in 0..<attempts {
            // The question, every other time in the form some monitors insist on.
            let question = DDCPacket.question(setting, leavesOutSource: !attempt.isMultiple(of: 2))
            // Sent.
            if wire.send(question) {
                // Time to answer.
                try? await Task.sleep(for: answerDelay)
                // The answer.
                if let reply = wire.receive(DDCPacket.replyLength), let level = DDCPacket.level(in: reply, for: setting)
                {
                    // Understood.
                    return level
                }
            }
            // Nobody waits anymore.
            if Task.isCancelled { return nil }
            // Before the next try.
            try? await Task.sleep(for: messageGap)
        }
        // It doesn't speak DDC/CI, or not now.
        return nil
    }

    /// Changes a setting.
    /// - Parameters:
    ///   - setting: The setting.
    ///   - value: The new value.
    ///   - isolation: The caller's actor, which the wire stays on.
    /// - Returns: Whether the message was sent; monitors don't confirm changes.
    func write(
        _ setting: MonitorSetting, _ value: Int, isolation: isolated (any Actor)? = #isolation
    ) async -> Bool {
        // What fits.
        let message = DDCPacket.change(setting, to: UInt16(clamping: value))
        // A few times.
        for _ in 0..<attempts {
            // Sent.
            if wire.send(message) {
                // Room for the next message.
                try? await Task.sleep(for: messageGap)
                // Done.
                return true
            }
            // Before the next try.
            try? await Task.sleep(for: messageGap)
        }
        // The wire refused.
        return false
    }
}

/// Reads and changes a monitor's own settings.
public protocol MonitorControlling: Sendable {
    /// Whether monitors can be reached from this Mac, and if not, why.
    func availability() async -> BridgeAvailability
    /// A setting, or nil when the monitor doesn't answer.
    /// - Parameters:
    ///   - setting: The setting.
    ///   - display: The monitor.
    func level(of setting: MonitorSetting, on display: CGDirectDisplayID) async -> MonitorLevel?
    /// Changes a setting.
    /// - Parameters:
    ///   - value: The new value.
    ///   - setting: The setting.
    ///   - display: The monitor.
    /// - Returns: Whether the message was sent.
    @discardableResult
    func set(_ value: Int, for setting: MonitorSetting, on display: CGDirectDisplayID) async -> Bool
    /// Forgets which monitor is where, after one was plugged in or out.
    func displaysChanged() async
}

/// DDC/CI on Apple silicon through IOKit's private `IOAVService` calls, the only way to a
/// monitor's control wire there.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.DDC.disabled -bool YES`.
public actor MonitorControlBridge: MonitorControlling {
    /// The shared instance.
    public static let shared = MonitorControlBridge()
    /// The bridge's kill switch (`SystemBridge.DDC.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "DDC")
    /// Where the wire's calls live.
    static let wirePath = "/System/Library/Frameworks/IOKit.framework/IOKit"
    /// Where the display's place in the registry comes from.
    static let displayPath = "/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay"

    /// `IOAVServiceCreateWithService(allocator, service)`: the wire, owned by the caller.
    private typealias CreateFunction = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    /// `IOAVServiceWriteI2C(wire, address, offset, bytes, count)`.
    private typealias WriteFunction =
        @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeRawPointer, UInt32) -> IOReturn
    /// `IOAVServiceReadI2C(wire, address, offset, bytes, count)`.
    private typealias ReadFunction =
        @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    /// `CoreDisplay_DisplayCreateInfoDictionary(display)`: what macOS knows, owned by the caller.
    private typealias InfoFunction = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?

    /// Every call, once all are found.
    private struct Functions {
        /// Opens a wire.
        let create: CreateFunction
        /// Sends.
        let write: WriteFunction
        /// Receives.
        let read: ReadFunction
        /// Describes a display.
        let info: InfoFunction
    }

    /// A monitor's wire through the private calls.
    private struct Wire: MonitorWire {
        /// The wire.
        let service: CFTypeRef
        /// The calls.
        let functions: Functions

        /// Sends bytes.
        /// - Parameter bytes: The message.
        func send(_ bytes: [UInt8]) -> Bool {
            // To the monitor, from the usual address.
            functions.write(
                service, UInt32(DDCPacket.address), UInt32(DDCPacket.source), bytes, UInt32(bytes.count))
                == kIOReturnSuccess
        }

        /// Receives an answer.
        /// - Parameter count: How many bytes.
        func receive(_ count: Int) -> [UInt8]? {
            // Room for it.
            var bytes = [UInt8](repeating: 0, count: count)
            // Filled in.
            let status = functions.read(
                service, UInt32(DDCPacket.address), UInt32(DDCPacket.source), &bytes, UInt32(count))
            // The bytes, if any came.
            return status == kIOReturnSuccess ? bytes : nil
        }
    }

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// The opened frameworks.
    private var frameworks: [PrivateFramework] = []
    /// The calls.
    private var functions: Functions?
    /// Each monitor's wire, found once; nil inside means there isn't one.
    private var wires: [CGDirectDisplayID: CFTypeRef?] = [:]
    /// Whether a message is on its way; monitors lose track when two overlap.
    private var isBusy = false
    /// Callers waiting for their turn, first come first served.
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch, the frameworks and each call.
    public func availability() -> BridgeAvailability {
        // A switched-off bridge stays off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return .killed }
        // Found before.
        guard functions == nil else { return .available }
        // The wire's framework.
        guard let wire = PrivateFramework(path: Self.wirePath) else { return .frameworkMissing(path: Self.wirePath) }
        // The display's.
        guard let display = PrivateFramework(path: Self.displayPath) else {
            // Named.
            return .frameworkMissing(path: Self.displayPath)
        }
        // Each call, or the name of the missing one.
        guard let create = wire.function(named: "IOAVServiceCreateWithService", as: CreateFunction.self) else {
            return .symbolMissing(name: "IOAVServiceCreateWithService")
        }
        // Sending.
        guard let write = wire.function(named: "IOAVServiceWriteI2C", as: WriteFunction.self) else {
            return .symbolMissing(name: "IOAVServiceWriteI2C")
        }
        // Receiving.
        guard let read = wire.function(named: "IOAVServiceReadI2C", as: ReadFunction.self) else {
            return .symbolMissing(name: "IOAVServiceReadI2C")
        }
        // Describing.
        guard let info = display.function(named: "CoreDisplay_DisplayCreateInfoDictionary", as: InfoFunction.self)
        else { return .symbolMissing(name: "CoreDisplay_DisplayCreateInfoDictionary") }
        // Kept open as long as the calls are used.
        frameworks = [wire, display]
        // All of them.
        functions = Functions(create: create, write: write, read: read, info: info)
        // Ready.
        return .available
    }

    /// A setting, or nil when the monitor doesn't answer.
    /// - Parameters:
    ///   - setting: The setting.
    ///   - display: The monitor.
    public func level(of setting: MonitorSetting, on display: CGDirectDisplayID) async -> MonitorLevel? {
        // One conversation at a time.
        await takeTurn()
        // Then the next.
        defer { endTurn() }
        // Its wire.
        guard let channel = channel(to: display) else { return nil }
        // Asked.
        return await channel.read(setting)
    }

    /// Changes a setting.
    /// - Parameters:
    ///   - value: The new value.
    ///   - setting: The setting.
    ///   - display: The monitor.
    @discardableResult
    public func set(_ value: Int, for setting: MonitorSetting, on display: CGDirectDisplayID) async -> Bool {
        // One conversation at a time.
        await takeTurn()
        // Then the next.
        defer { endTurn() }
        // Its wire.
        guard let channel = channel(to: display) else { return false }
        // Sent.
        return await channel.write(setting, value)
    }

    /// Waits until no message is on its way.
    private func takeTurn() async {
        // Free.
        guard isBusy else {
            // Taken.
            isBusy = true
            // Go.
            return
        }
        // Woken by the one before, which leaves the turn taken.
        await withCheckedContinuation { waiting.append($0) }
    }

    /// Lets the next caller talk.
    private func endTurn() {
        // Nobody waits.
        guard !waiting.isEmpty else {
            // Free.
            isBusy = false
            // Done.
            return
        }
        // The first in line.
        waiting.removeFirst().resume()
    }

    /// Forgets which monitor is where.
    public func displaysChanged() {
        // Found again when needed.
        wires = [:]
    }

    /// A monitor's channel, or nil when it has none (the Mac's own screen, AirPlay, some docks).
    /// - Parameter display: The monitor.
    private func channel(to display: CGDirectDisplayID) -> MonitorChannel? {
        // Never the Mac's own screen, and only with the calls.
        guard CGDisplayIsBuiltin(display) == 0, availability().isAvailable, let functions else { return nil }
        // Looked up once; walking the registry takes a while.
        if wires[display] == nil { wires[display] = .some(Self.findWire(to: display, functions)) }
        // Its wire, if it has one.
        guard let found = wires[display], let service = found else { return nil }
        // Ready.
        return MonitorChannel(wire: Wire(service: service, functions: functions))
    }

    /// Finds a monitor's wire: the first external connection that follows the display's own entry
    /// in the registry.
    /// - Parameters:
    ///   - display: The monitor.
    ///   - functions: The calls.
    private static func findWire(to display: CGDirectDisplayID, _ functions: Functions) -> CFTypeRef? {
        // Where the display sits in the registry.
        let info = functions.info(display)?.takeRetainedValue() as? [String: Any]
        // As a path.
        guard let location = info?["IODisplayLocation"] as? String else { return nil }
        // Every entry, parents before children.
        var iterator: io_iterator_t = 0
        // From the top.
        guard
            IORegistryCreateIterator(
                kIOMainPortDefault, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &iterator)
                == KERN_SUCCESS
        else { return nil }
        // Released on return.
        defer { IOObjectRelease(iterator) }
        // Set once the display's own entry went by.
        var passedDisplay = false
        // Until none are left.
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            // Released before the next one.
            defer { IOObjectRelease(entry) }
            // Before the display: only its own entry matters.
            guard passedDisplay else {
                // This one.
                passedDisplay = path(of: entry) == location
                // On to the next.
                continue
            }
            // A connection.
            guard name(of: entry) == "DCPAVServiceProxy" else { continue }
            // Where it leads.
            let place = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)
            // Outside the Mac.
            guard place?.takeRetainedValue() as? String == "External" else { continue }
            // Opened.
            return functions.create(kCFAllocatorDefault, entry)?.takeRetainedValue()
        }
        // None.
        return nil
    }

    /// An entry's place in the registry.
    /// - Parameter entry: The entry.
    private static func path(of entry: io_registry_entry_t) -> String? {
        // As text.
        IORegistryEntryCopyPath(entry, kIOServicePlane)?.takeRetainedValue() as String?
    }

    /// An entry's name.
    /// - Parameter entry: The entry.
    private static func name(of entry: io_registry_entry_t) -> String? {
        // Room for it.
        var name = [CChar](repeating: 0, count: 128)
        // Asked.
        guard IORegistryEntryGetName(entry, &name) == KERN_SUCCESS else { return nil }
        // Up to its end.
        return String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
    }
}

/// Monitors held in memory, for tests.
public actor MemoryMonitors: MonitorControlling {
    /// Each monitor's settings; one that's missing doesn't answer.
    public private(set) var settings: [CGDirectDisplayID: [MonitorSetting: MonitorLevel]]
    /// How often the layout was forgotten.
    public private(set) var layoutChanges = 0
    /// How often a monitor was asked for a setting.
    public private(set) var questions = 0

    /// Creates monitors.
    /// - Parameter settings: Each one's settings.
    public init(_ settings: [CGDirectDisplayID: [MonitorSetting: MonitorLevel]] = [:]) {
        // Kept.
        self.settings = settings
    }

    /// Always there.
    public func availability() -> BridgeAvailability {
        // Nothing to look up.
        .available
    }

    /// A setting.
    /// - Parameters:
    ///   - setting: The setting.
    ///   - display: The monitor.
    public func level(of setting: MonitorSetting, on display: CGDirectDisplayID) -> MonitorLevel? {
        // Counted.
        questions += 1
        // As stored.
        return settings[display]?[setting]
    }

    /// Changes a setting the monitor has.
    /// - Parameters:
    ///   - value: The new value.
    ///   - setting: The setting.
    ///   - display: The monitor.
    @discardableResult
    public func set(_ value: Int, for setting: MonitorSetting, on display: CGDirectDisplayID) -> Bool {
        // Only what it has.
        guard let level = settings[display]?[setting] else { return false }
        // Kept.
        settings[display]?[setting] = MonitorLevel(current: value, maximum: level.maximum)
        // Sent.
        return true
    }

    /// Counts a layout change.
    public func displaysChanged() {
        // Counted.
        layoutChanges += 1
    }
}
