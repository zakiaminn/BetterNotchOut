// Darwin provides processes, host statistics and sysctl.
import Darwin
// Foundation provides names and dictionaries.
import Foundation
// IOKit provides the graphics driver's statistics.
import IOKit
// SystemConfiguration names the network interfaces.
import SystemConfiguration

/// How long one processor core has spent on what, counted since the Mac started.
public struct CoreTicks: Equatable, Sendable {
    /// Running apps.
    public let user: UInt32
    /// Running the system.
    public let system: UInt32
    /// Doing nothing.
    public let idle: UInt32
    /// Running low-priority work.
    public let nice: UInt32

    /// Creates a count.
    /// - Parameters:
    ///   - user: Running apps.
    ///   - system: Running the system.
    ///   - idle: Doing nothing.
    ///   - nice: Running low-priority work.
    public init(user: UInt32, system: UInt32, idle: UInt32, nice: UInt32) {
        // Kept.
        self.user = user
        // Kept.
        self.system = system
        // Kept.
        self.idle = idle
        // Kept.
        self.nice = nice
    }

    /// The share of time the core was busy since an earlier count, from 0 to 1.
    /// - Parameter earlier: The earlier count.
    public func busyShare(since earlier: CoreTicks) -> Double {
        // The counters wrap around, so the differences do too.
        let busy =
            UInt64(user &- earlier.user) + UInt64(system &- earlier.system) + UInt64(nice &- earlier.nice)
        // All of the time.
        let total = busy + UInt64(idle &- earlier.idle)
        // No time passed.
        return total == 0 ? 0 : Double(busy) / Double(total)
    }
}

/// How the Mac's memory is used, in bytes.
public struct MemoryUsage: Equatable, Sendable {
    /// How hard macOS is working to free memory.
    public enum Pressure: Int, Sendable {
        /// Plenty is free.
        case normal = 1
        /// It's getting tight.
        case warning = 2
        /// Apps slow down.
        case critical = 4
    }

    /// Memory apps use.
    public let apps: UInt64
    /// Memory the system can't move.
    public let wired: UInt64
    /// Memory squeezed to make room.
    public let compressed: UInt64
    /// All of it.
    public let total: UInt64
    /// Memory moved to the disk.
    public let swap: UInt64
    /// How tight it is.
    public let pressure: Pressure

    /// Creates a reading.
    /// - Parameters:
    ///   - apps: Memory apps use.
    ///   - wired: Memory the system can't move.
    ///   - compressed: Squeezed memory.
    ///   - total: All of it.
    ///   - swap: Memory moved to the disk.
    ///   - pressure: How tight it is.
    public init(apps: UInt64, wired: UInt64, compressed: UInt64, total: UInt64, swap: UInt64, pressure: Pressure) {
        // Kept.
        self.apps = apps
        // Kept.
        self.wired = wired
        // Kept.
        self.compressed = compressed
        // Kept.
        self.total = total
        // Kept.
        self.swap = swap
        // Kept.
        self.pressure = pressure
    }

    /// What Activity Monitor calls "Memory Used".
    public var used: UInt64 {
        // The three parts, never more than there is.
        min(apps + wired + compressed, total)
    }

    /// The used share, from 0 to 1.
    public var usedShare: Double {
        // Nothing known yet.
        total == 0 ? 0 : Double(used) / Double(total)
    }
}

/// What has gone through one network interface since it came up.
public struct InterfaceCounters: Equatable, Sendable {
    /// What kind of connection it is.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Wi-Fi.
        case wifi
        /// Ethernet, including adapters and phones shared over a cable.
        case ethernet
    }

    /// The system's name, like "en0".
    public let name: String
    /// What it is.
    public let kind: Kind
    /// Bytes received.
    public let received: UInt64
    /// Bytes sent.
    public let sent: UInt64

    /// Creates a reading.
    /// - Parameters:
    ///   - name: The system's name.
    ///   - kind: What it is.
    ///   - received: Bytes received.
    ///   - sent: Bytes sent.
    public init(name: String, kind: Kind, received: UInt64, sent: UInt64) {
        // Kept.
        self.name = name
        // Kept.
        self.kind = kind
        // Kept.
        self.received = received
        // Kept.
        self.sent = sent
    }
}

/// What one running program has used since it started.
public struct ProcessSample: Equatable, Sendable, Identifiable {
    /// Its process ID.
    public let id: pid_t
    /// When it started, so a reused process ID isn't mistaken for the same program.
    public let started: UInt64
    /// Its name.
    public let name: String
    /// Where its program is, or "" when unknown.
    public let path: String
    /// Processor time, in seconds.
    public let cpuSeconds: Double
    /// Energy, in joules.
    public let joules: Double
    /// Memory, in bytes.
    public let memory: UInt64

    /// Creates a reading.
    /// - Parameters:
    ///   - id: Its process ID.
    ///   - started: When it started.
    ///   - name: Its name.
    ///   - path: Where its program is.
    ///   - cpuSeconds: Processor time.
    ///   - joules: Energy.
    ///   - memory: Memory.
    public init(
        id: pid_t, started: UInt64 = 0, name: String, path: String = "", cpuSeconds: Double, joules: Double = 0,
        memory: UInt64 = 0
    ) {
        // Kept.
        self.id = id
        // Kept.
        self.started = started
        // Kept.
        self.name = name
        // Kept.
        self.path = path
        // Kept.
        self.cpuSeconds = cpuSeconds
        // Kept.
        self.joules = joules
        // Kept.
        self.memory = memory
    }
}

/// Reads how busy the Mac is. Counters only; callers work out rates from two readings.
public protocol SystemStatsReading: Sendable {
    /// Each processor core's time so far.
    func cores() async -> [CoreTicks]
    /// The memory, or nil when it can't be read.
    func memory() async -> MemoryUsage?
    /// How busy the graphics processor is, from 0 to 1, or nil when the driver doesn't say.
    func graphics() async -> Double?
    /// Wi-Fi and Ethernet counters.
    func network() async -> [InterfaceCounters]
    /// The user's own running programs (macOS doesn't describe other users' to apps).
    func processes() async -> [ProcessSample]
}

/// Statistics from the kernel and the graphics driver. Everything here is public API and needs no
/// permission.
public actor SystemStatsBridge: SystemStatsReading {
    /// The shared instance.
    public static let shared = SystemStatsBridge()
    /// The kernel's statistics port.
    private let host = mach_host_self()
    /// Each interface's kind by name; looked up again when an unknown one appears.
    private var kinds: [String: InterfaceCounters.Kind] = [:]
    /// Interfaces that aren't Wi-Fi or Ethernet, so they aren't looked up every time.
    private var ignored: Set<String> = []

    /// Creates a reader.
    public init() {}

    /// Each processor core's time so far.
    public func cores() -> [CoreTicks] {
        // How many cores.
        var count: natural_t = 0
        // Their counters, allocated by the kernel.
        var info: processor_info_array_t?
        // How many numbers that is.
        var size: mach_msg_type_number_t = 0
        // Asked.
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info
        else { return [] }
        // Given back when done.
        defer {
            // The bytes it takes.
            let bytes = vm_size_t(Int(size) * MemoryLayout<integer_t>.stride)
            // Freed.
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: info)), bytes)
        }
        // Four numbers per core.
        return (0..<Int(count)).map { core in
            // Where this core's start.
            let base = core * Int(CPU_STATE_MAX)
            /// One of the core's counters.
            /// - Parameter state: Which.
            func ticks(_ state: Int32) -> UInt32 {
                // The counters are unsigned.
                UInt32(bitPattern: info[base + Int(state)])
            }
            // Together.
            return CoreTicks(
                user: ticks(CPU_STATE_USER), system: ticks(CPU_STATE_SYSTEM), idle: ticks(CPU_STATE_IDLE),
                nice: ticks(CPU_STATE_NICE))
        }
    }

    /// The memory, or nil when it can't be read.
    public func memory() -> MemoryUsage? {
        // The kernel's page counts.
        var statistics = vm_statistics64()
        // Their size in numbers.
        var size = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        // Asked.
        let status = withUnsafeMutablePointer(to: &statistics) { pointer in
            // As numbers.
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                // Filled in.
                host_statistics64(host, HOST_VM_INFO64, $0, &size)
            }
        }
        // Not answered.
        guard status == KERN_SUCCESS else { return nil }
        // One page in bytes.
        let page = UInt64(getpagesize())
        // Pages of apps, without the ones macOS may drop.
        let internalPages = UInt64(statistics.internal_page_count)
        // The ones it may drop.
        let purgeable = UInt64(statistics.purgeable_count)
        // How tight it is.
        let pressure = Self.number("kern.memorystatus_vm_pressure_level").flatMap { MemoryUsage.Pressure(rawValue: $0) }
        // Together.
        return MemoryUsage(
            apps: (internalPages - min(purgeable, internalPages)) * page,
            wired: UInt64(statistics.wire_count) * page,
            compressed: UInt64(statistics.compressor_page_count) * page,
            total: ProcessInfo.processInfo.physicalMemory, swap: Self.swapUsed(), pressure: pressure ?? .normal)
    }

    /// How busy the graphics processor is, from the driver's own statistics.
    public func graphics() -> Double? {
        // Every graphics driver.
        var iterator: io_iterator_t = 0
        // Asked.
        guard
            IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
                == KERN_SUCCESS
        else { return nil }
        // Released on return.
        defer { IOObjectRelease(iterator) }
        // The busiest one (Macs with two graphics processors).
        var busiest: Double?
        // The first driver.
        var service = IOIteratorNext(iterator)
        // Until none are left.
        while service != 0 {
            // Its statistics.
            let value = IORegistryEntryCreateCFProperty(
                service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            // Read.
            if let share = Self.graphicsShare(value as? [String: Any] ?? [:]) { busiest = max(busiest ?? 0, share) }
            // Done with it.
            IOObjectRelease(service)
            // The next.
            service = IOIteratorNext(iterator)
        }
        // The answer.
        return busiest
    }

    /// Reads the busy share out of a driver's statistics.
    /// - Parameter statistics: The driver's dictionary.
    static func graphicsShare(_ statistics: [String: Any]) -> Double? {
        // Apple silicon and Intel say "Device Utilization %"; some older drivers only the activity.
        let percent = (statistics["Device Utilization %"] ?? statistics["GPU Activity(%)"]) as? NSNumber
        // As a share.
        return percent.map { min(max($0.doubleValue / 100, 0), 1) }
    }

    /// Wi-Fi and Ethernet counters.
    public func network() -> [InterfaceCounters] {
        // What to ask: every interface with 64-bit counters.
        var request: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        // How big the answer is.
        var size = 0
        // Asked for the size first.
        guard sysctl(&request, u_int(request.count), nil, &size, nil, 0) == 0, size > 0 else { return [] }
        // Room for it.
        var buffer = [UInt8](repeating: 0, count: size)
        // The answer.
        guard sysctl(&request, u_int(request.count), &buffer, &size, nil, 0) == 0 else { return [] }
        // Every interface's counters.
        let found = Self.counters(in: buffer, size: size)
        // A new interface (a plugged-in adapter) may have appeared.
        if found.contains(where: { kinds[$0.name] == nil && !ignored.contains($0.name) }) {
            // Look the kinds up again.
            kinds = Self.interfaceKinds()
            // The rest are tunnels, bridges and the like.
            ignored = Set(found.map(\.name)).subtracting(kinds.keys)
        }
        // Only Wi-Fi and Ethernet.
        return found.compactMap { entry in
            // Its kind, with the counters.
            kinds[entry.name].map {
                InterfaceCounters(name: entry.name, kind: $0, received: entry.received, sent: entry.sent)
            }
        }
    }

    /// Reads the interfaces out of the kernel's answer.
    /// - Parameters:
    ///   - buffer: The answer: one message after another.
    ///   - size: How much of it is used.
    private static func counters(in buffer: [UInt8], size: Int) -> [(name: String, received: UInt64, sent: UInt64)] {
        // The interfaces.
        var found: [(name: String, received: UInt64, sent: UInt64)] = []
        // Where the next message starts.
        var offset = 0
        // As raw memory.
        buffer.withUnsafeBytes { bytes in
            // While a whole header fits.
            while offset + MemoryLayout<if_msghdr>.size <= size {
                // The message's header.
                let header = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                // A damaged answer would loop forever.
                guard header.ifm_msglen > 0 else { break }
                // Only interface messages with the big counters.
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= size {
                    // The whole message.
                    let message = bytes.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    // Room for the name.
                    var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE))
                    // Its name.
                    if if_indextoname(UInt32(message.ifm_index), &name) != nil {
                        // Kept with its counters.
                        found.append(
                            (
                                String(decoding: name.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self),
                                message.ifm_data.ifi_ibytes, message.ifm_data.ifi_obytes
                            ))
                    }
                }
                // The next message.
                offset += Int(header.ifm_msglen)
            }
        }
        // Done.
        return found
    }

    /// Which interfaces are Wi-Fi and which are Ethernet, by name.
    private static func interfaceKinds() -> [String: InterfaceCounters.Kind] {
        // Every hardware interface macOS knows.
        let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] ?? []
        // By name.
        var kinds: [String: InterfaceCounters.Kind] = [:]
        // Each one.
        for interface in interfaces {
            // Its name and type.
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String?,
                let type = SCNetworkInterfaceGetInterfaceType(interface)
            else { continue }
            // Wi-Fi.
            if type == kSCNetworkInterfaceTypeIEEE80211 { kinds[name] = .wifi }
            // A cable.
            if type == kSCNetworkInterfaceTypeEthernet { kinds[name] = .ethernet }
        }
        // Done.
        return kinds
    }

    /// The user's own running programs.
    public func processes() -> [ProcessSample] {
        // How many there are, with room for new ones.
        let count = Int(proc_listallpids(nil, 0)) + 64
        // Nothing to list.
        guard count > 64 else { return [] }
        // Room for them.
        var identifiers = [pid_t](repeating: 0, count: count)
        // Listed.
        let listed = proc_listallpids(&identifiers, Int32(count * MemoryLayout<pid_t>.stride))
        // Each one that can be read.
        return identifiers.prefix(Int(max(listed, 0))).filter { $0 > 0 }.compactMap(Self.sample)
    }

    /// Reads one program, or nil when macOS doesn't let us.
    /// - Parameter identifier: Its process ID.
    private static func sample(_ identifier: pid_t) -> ProcessSample? {
        // What it has used.
        var usage = rusage_info_v6()
        // Asked.
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            // The call takes an untyped pointer.
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                // Filled in.
                proc_pid_rusage(identifier, RUSAGE_INFO_V6, $0)
            }
        }
        // Another user's, or already gone.
        guard status == 0 else { return nil }
        // Where its program is.
        let path = text(size: 4 * Int(MAXPATHLEN)) { proc_pidpath(identifier, $0, $1) }
        // Its file's name, which isn't cut short like the kernel's.
        let fileName = (path as NSString).lastPathComponent
        // Together.
        return ProcessSample(
            id: identifier, started: usage.ri_proc_start_abstime,
            name: fileName.isEmpty ? text(size: 64) { proc_name(identifier, $0, $1) } : fileName, path: path,
            cpuSeconds: seconds(usage.ri_user_time + usage.ri_system_time),
            joules: Double(usage.ri_energy_nj) / 1_000_000_000, memory: usage.ri_phys_footprint)
    }

    /// Fills a text buffer through one of the kernel's calls.
    /// - Parameters:
    ///   - size: The buffer's size.
    ///   - fill: The call; it returns the length.
    private static func text(size: Int, _ fill: (UnsafeMutablePointer<UInt8>, UInt32) -> Int32) -> String {
        // Room.
        var buffer = [UInt8](repeating: 0, count: size)
        // Filled.
        let length = fill(&buffer, UInt32(size))
        // As text; nothing when the call failed.
        return length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : ""
    }

    /// Turns the processor's clock ticks into seconds.
    /// - Parameter ticks: The ticks.
    private static func seconds(_ ticks: UInt64) -> Double {
        // Ticks to billionths of a second.
        Double(ticks) * ticksToNanoseconds / 1_000_000_000
    }

    /// How many billionths of a second one clock tick is.
    private static let ticksToNanoseconds: Double = {
        // The ratio.
        var base = mach_timebase_info_data_t()
        // Asked once.
        mach_timebase_info(&base)
        // One to one if it fails.
        return base.denom == 0 ? 1 : Double(base.numer) / Double(base.denom)
    }()

    /// Memory moved to the disk, in bytes.
    private static func swapUsed() -> UInt64 {
        // The kernel's answer.
        var usage = xsw_usage()
        // Its size.
        var size = MemoryLayout<xsw_usage>.stride
        // Asked.
        return sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 ? usage.xsu_used : 0
    }

    /// A whole number the kernel keeps, or nil.
    /// - Parameter name: Its name.
    private static func number(_ name: String) -> Int? {
        // The answer.
        var value: Int32 = 0
        // Its size.
        var size = MemoryLayout<Int32>.stride
        // Asked.
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? Int(value) : nil
    }
}

/// Statistics held in memory, for tests.
public actor MemorySystemStats: SystemStatsReading {
    /// What `cores` returns, one reading after another; the last one repeats.
    private var coreReadings: [[CoreTicks]]
    /// What `memory` returns.
    private let memoryReading: MemoryUsage?
    /// What `graphics` returns.
    private let graphicsReading: Double?
    /// What `network` returns, one reading after another; the last one repeats.
    private var networkReadings: [[InterfaceCounters]]
    /// What `processes` returns, one reading after another; the last one repeats.
    private var processReadings: [[ProcessSample]]
    /// How many times anything was read.
    public private(set) var reads = 0

    /// Creates a reader.
    /// - Parameters:
    ///   - cores: Core readings, in order.
    ///   - memory: The memory.
    ///   - graphics: The graphics share.
    ///   - network: Network readings, in order.
    ///   - processes: Process readings, in order.
    public init(
        cores: [[CoreTicks]] = [], memory: MemoryUsage? = nil, graphics: Double? = nil,
        network: [[InterfaceCounters]] = [], processes: [[ProcessSample]] = []
    ) {
        // Kept.
        coreReadings = cores
        // Kept.
        memoryReading = memory
        // Kept.
        graphicsReading = graphics
        // Kept.
        networkReadings = network
        // Kept.
        processReadings = processes
    }

    /// The next reading, keeping the last one.
    /// - Parameter readings: The readings left.
    private func next<Reading>(_ readings: inout [[Reading]]) -> [Reading] {
        // Counted.
        reads += 1
        // Nothing left to move on to.
        guard readings.count > 1 else { return readings.first ?? [] }
        // The next.
        return readings.removeFirst()
    }

    /// The next core reading.
    public func cores() -> [CoreTicks] {
        // In order.
        next(&coreReadings)
    }

    /// The memory.
    public func memory() -> MemoryUsage? {
        // As given.
        memoryReading
    }

    /// The graphics share.
    public func graphics() -> Double? {
        // As given.
        graphicsReading
    }

    /// The next network reading.
    public func network() -> [InterfaceCounters] {
        // In order.
        next(&networkReadings)
    }

    /// The next process reading.
    public func processes() -> [ProcessSample] {
        // In order.
        next(&processReadings)
    }

    /// Replaces the network readings.
    /// - Parameter readings: The new ones, in order.
    public func setNetwork(_ readings: [[InterfaceCounters]]) {
        // Kept.
        networkReadings = readings
    }
}
