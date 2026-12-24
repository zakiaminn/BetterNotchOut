// Foundation provides UserDefaults and UUID.
import Foundation
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import SystemMonitor

/// The System Monitor: the arithmetic, and reading only when asked.
@MainActor
struct SystemMonitorTests {
    /// A program's counters.
    /// - Parameters:
    ///   - id: Its number.
    ///   - cpu: Processor seconds so far.
    ///   - joules: Energy so far.
    ///   - started: When it started.
    static func process(_ id: pid_t, cpu: Double, joules: Double = 0, started: UInt64 = 1) -> ProcessSample {
        // Named after its number.
        ProcessSample(
            id: id, started: started, name: "app \(id)", path: "", cpuSeconds: cpu, joules: joules, memory: 10)
    }

    /// Two sets of counters give shares, speeds and each program's use.
    @Test func comparesTwoMoments() {
        // One moment.
        let start = ContinuousClock.now
        // Its counters.
        let first = SystemCounters(
            time: start, cores: [CoreTicks(user: 0, system: 0, idle: 0, nice: 0)],
            network: [InterfaceCounters(name: "en0", kind: .wifi, received: 1000, sent: 500)],
            processes: [Self.process(1, cpu: 10, joules: 4), Self.process(2, cpu: 1), Self.process(3, cpu: 5)])
        // Two seconds later.
        let second = SystemCounters(
            time: start + .seconds(2), cores: [CoreTicks(user: 25, system: 0, idle: 75, nice: 0)],
            network: [
                InterfaceCounters(name: "en0", kind: .wifi, received: 5000, sent: 700),
                // Newly connected: nothing to compare with.
                InterfaceCounters(name: "en7", kind: .ethernet, received: 9999, sent: 9999),
            ],
            processes: [
                Self.process(1, cpu: 11, joules: 10), Self.process(2, cpu: 4),
                // Another program that got the same number.
                Self.process(3, cpu: 6, started: 9),
            ])
        // Compared.
        let reading = second.reading(since: first)
        // A quarter busy.
        #expect(reading.processor == 0.25)
        // Per second.
        #expect(reading.download == 2000 && reading.upload == 100)
        // By processor use: the second one used more.
        #expect(reading.top(5, byEnergy: false).map(\.id) == [2, 1])
        // One and a half cores.
        #expect(reading.top(1, byEnergy: false).first?.load == 1.5)
        // By energy: the first one.
        #expect(reading.top(1, byEnergy: true).first?.watts == 3)
        // The same moment says nothing.
        #expect(first.reading(since: first) == SystemReading())
    }

    /// Without energy counts, sorting by energy falls back to processor use.
    @Test func energyFallsBack() {
        // Two programs, no watts.
        let reading = SystemReading(processes: [
            TopProcess(id: 1, name: "a", path: "", load: 0.1, watts: 0, memory: 0),
            TopProcess(id: 2, name: "b", path: "", load: 0.9, watts: 0, memory: 0),
        ])
        // The busiest first.
        #expect(reading.top(2, byEnergy: true).map(\.id) == [2, 1])
        // Shown as a share then.
        #expect(reading.top(1, byEnergy: true).first.map { SystemMonitorTab.amount($0, byEnergy: true) } == "90%")
    }

    /// Charts keep only the newest readings.
    @Test func historyIsBounded() {
        // Full.
        let full = Array(repeating: 0.5, count: SystemMonitorModel.historyLength)
        // One more.
        let next = SystemMonitorModel.appended(0.9, to: full)
        // As long as before, with the new one last.
        #expect(next.count == full.count && next.last == 0.9)
    }

    /// Nothing is read until the tab asks; a closed tab costs nothing.
    @Test func readsOnlyWhenAsked() async throws {
        // Made-up statistics.
        let stats = MemorySystemStats()
        // A context.
        let tabs = TabRegistry()
        // Its services.
        let context = FeatureContext(
            featureID: SystemMonitorFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: tabs)
        // The feature.
        let feature = SystemMonitorFeature(
            context: context, stats: stats,
            sensors: MemoryTemperatureSensors([TemperatureReading(sensor: "PMU tdie1", celsius: 50)]))
        // Started.
        try await feature.start()
        // Its tab is there, and nothing was read.
        #expect(tabs.tab(id: SystemMonitorFeature.tabID) != nil)
        // Not once.
        #expect(await stats.reads == 0)
        // No timer either.
        #expect(context.resources.count(of: .timer) == 0)
        // The tab asks.
        await feature.model.update()
        // Read.
        #expect(feature.model.reading?.temperatures.chip == 50 && feature.model.processorHistory.count == 1)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty && tabs.tabs.isEmpty)
    }
}
