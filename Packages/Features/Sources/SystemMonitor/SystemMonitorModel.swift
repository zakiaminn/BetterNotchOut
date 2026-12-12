// Foundation provides the clock.
import Foundation
// Observation provides the @Observable macro.
import Observation
// SystemBridge provides the statistics and sensors.
import SystemBridge

/// What the System tab and card show. It reads only when one of them asks, so a closed island
/// costs nothing.
@MainActor
@Observable
final class SystemMonitorModel {
    /// How many readings the little charts keep.
    static let historyLength = 40
    /// How long the first two readings are apart when the tab opens.
    static let firstGap: Duration = .milliseconds(500)
    /// Counters older than this say nothing about now.
    static let staleAfter: Duration = .seconds(12)

    /// The newest reading; nil until the first one.
    private(set) var reading: SystemReading?
    /// Processor use over time, oldest first.
    private(set) var processorHistory: [Double] = []
    /// Graphics use over time, oldest first.
    private(set) var graphicsHistory: [Double] = []

    /// The statistics.
    @ObservationIgnored private let stats: any SystemStatsReading
    /// The temperatures.
    @ObservationIgnored private let sensors: any TemperatureSensing
    /// The last counters.
    @ObservationIgnored private var last: SystemCounters?
    /// Whether a reading is being taken.
    @ObservationIgnored private var isReading = false

    /// Creates the model.
    /// - Parameters:
    ///   - stats: The statistics.
    ///   - sensors: The temperatures.
    init(stats: any SystemStatsReading, sensors: any TemperatureSensing) {
        // Kept.
        self.stats = stats
        // Kept.
        self.sensors = sensors
    }

    /// Takes a reading. The first one after a while compares two moments half a second apart.
    func update() async {
        // One at a time.
        guard !isReading else { return }
        // Busy.
        isReading = true
        // Free again, however this ends.
        defer { isReading = false }
        // Nothing recent to compare with.
        if last.map({ ContinuousClock.now - $0.time > Self.staleAfter }) ?? true {
            // Old charts would show a jump.
            (processorHistory, graphicsHistory) = ([], [])
            // The first moment.
            last = await counters()
            // A little later; gone if the tab closed.
            try? await Task.sleep(for: Self.firstGap)
        }
        // Closed meanwhile.
        guard !Task.isCancelled, let last else { return }
        // Now.
        let now = await counters()
        // What happened in between.
        var reading = now.reading(since: last)
        // The memory.
        reading.memory = await stats.memory()
        // The graphics.
        reading.graphics = await stats.graphics()
        // The temperatures.
        reading.temperatures = TemperatureSummary(await sensors.readings())
        // For next time.
        self.last = now
        // Shown.
        self.reading = reading
        // The charts.
        processorHistory = Self.appended(reading.processor, to: processorHistory)
        // Only where the Mac says.
        if let graphics = reading.graphics { graphicsHistory = Self.appended(graphics, to: graphicsHistory) }
    }

    /// Reads every counter.
    private func counters() async -> SystemCounters {
        // One after another: each is quick.
        let cores = await stats.cores()
        // The network.
        let network = await stats.network()
        // The programs.
        let processes = await stats.processes()
        // At this moment.
        return SystemCounters(time: .now, cores: cores, network: network, processes: processes)
    }

    /// A history with one more reading, and the oldest dropped when it's full.
    /// - Parameters:
    ///   - value: The new reading.
    ///   - history: The history.
    static func appended(_ value: Double, to history: [Double]) -> [Double] {
        // The newest last.
        Array((history + [value]).suffix(historyLength))
    }
}
