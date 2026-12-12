// Foundation provides process IDs.
import Foundation
// NotchKit provides durations in seconds.
import NotchKit
// SystemBridge provides the raw counters.
import SystemBridge

/// One program and what it used since the last reading.
struct TopProcess: Equatable, Identifiable {
    /// Its process ID.
    let id: pid_t
    /// Its name.
    let name: String
    /// Where it runs from.
    let path: String
    /// Processor use: 1 is one core fully busy.
    let load: Double
    /// Power in watts; 0 where the Mac doesn't count it.
    let watts: Double
    /// Memory in bytes.
    let memory: UInt64
}

/// What the Mac is doing, worked out from two sets of counters.
struct SystemReading: Equatable {
    /// How busy each core was, 0…1.
    var cores: [Double] = []
    /// How busy the graphics were, 0…1, or nil when the Mac doesn't say.
    var graphics: Double?
    /// The memory.
    var memory: MemoryUsage?
    /// Bytes received each second.
    var download: Double = 0
    /// Bytes sent each second.
    var upload: Double = 0
    /// The temperatures.
    var temperatures = TemperatureSummary()
    /// The programs that used something, in no order.
    var processes: [TopProcess] = []

    /// How busy all cores were together, 0…1.
    var processor: Double {
        // Nothing read yet.
        cores.isEmpty ? 0 : cores.reduce(0, +) / Double(cores.count)
    }

    /// The programs that used the most.
    /// - Parameters:
    ///   - count: How many.
    ///   - byEnergy: By power instead of processor use; the Mac may not count it, then processor
    ///     use decides.
    func top(_ count: Int, byEnergy: Bool) -> [TopProcess] {
        // Whether this Mac counts energy.
        let countsEnergy = byEnergy && processes.contains { $0.watts > 0 }
        // The most first; names keep equal ones in place.
        let sorted = processes.sorted { first, second in
            // What counts.
            let one = countsEnergy ? first.watts : first.load
            // The other's.
            let two = countsEnergy ? second.watts : second.load
            // More first.
            return one != two ? one > two : first.name < second.name
        }
        // Only as many as asked.
        return Array(sorted.prefix(count))
    }
}

/// Every counter at one moment.
struct SystemCounters: Equatable {
    /// When.
    var time: ContinuousClock.Instant
    /// Each core's time.
    var cores: [CoreTicks] = []
    /// Each network interface's bytes.
    var network: [InterfaceCounters] = []
    /// Each program's use.
    var processes: [ProcessSample] = []

    /// What happened between an earlier moment and this one.
    /// - Parameter earlier: The earlier counters.
    func reading(since earlier: SystemCounters) -> SystemReading {
        // Nothing without time in between.
        let seconds = (time - earlier.time).timeInterval
        // An empty reading.
        var reading = SystemReading()
        // Too close together to say.
        guard seconds > 0 else { return reading }
        // Core by core, when there are as many as before.
        if cores.count == earlier.cores.count {
            // Each one's busy share.
            reading.cores = zip(cores, earlier.cores).map { $0.busyShare(since: $1) }
        }
        // The earlier bytes by interface.
        let before = Dictionary(earlier.network.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        // Each interface that was there before.
        for interface in network {
            // Counters start over when one comes back; then there's nothing to compare.
            guard let old = before[interface.name], interface.received >= old.received, interface.sent >= old.sent
            else { continue }
            // Received.
            reading.download += Double(interface.received - old.received) / seconds
            // Sent.
            reading.upload += Double(interface.sent - old.sent) / seconds
        }
        // The earlier use by program.
        let used = Dictionary(earlier.processes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Each program that was there before, and isn't another one with the same number.
        reading.processes = processes.compactMap { process in
            // Its earlier use.
            guard let old = used[process.id], old.started == process.started else { return nil }
            // What it used since.
            return TopProcess(
                id: process.id, name: process.name, path: process.path,
                load: max(process.cpuSeconds - old.cpuSeconds, 0) / seconds,
                watts: max(process.joules - old.joules, 0) / seconds, memory: process.memory)
        }
        // Done.
        return reading
    }
}
