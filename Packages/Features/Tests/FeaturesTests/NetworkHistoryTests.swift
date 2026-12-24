// Foundation provides calendars, dates and files.
import Foundation
// NotchKit provides the context and data file.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the double.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import NetworkHistory

/// Network History: adding up, leaving sleep out, forgetting after a year.
@MainActor
struct NetworkHistoryTests {
    /// A calendar that doesn't depend on where the tests run.
    static let calendar: Calendar = {
        // The usual one.
        var calendar = Calendar(identifier: .gregorian)
        // Fixed.
        calendar.timeZone = .gmt
        // Ready.
        return calendar
    }()

    /// Noon of a day.
    /// - Parameter text: The day as "2026-03-09".
    static func noon(_ text: String) -> Date {
        // Parsed; a typo would fail the expectations.
        (try? Date("\(text)T12:00:00Z", strategy: .iso8601)) ?? .distantPast
    }

    /// Wi-Fi counters.
    /// - Parameters:
    ///   - received: Received so far.
    ///   - sent: Sent so far.
    static func wifi(_ received: UInt64, _ sent: UInt64 = 0) -> InterfaceCounters {
        // The usual name.
        InterfaceCounters(name: "en0", kind: .wifi, received: received, sent: sent)
    }

    /// A file that doesn't exist yet.
    static func file() -> FeatureDataFile<TrafficLog> {
        // In a folder of its own.
        FeatureDataFile(
            feature: "networkHistory", name: "traffic.json",
            directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    /// Traffic lands on its day and adds up to months and years, by kind.
    @Test func addsUp() {
        // Empty.
        var log = TrafficLog()
        // Nothing went through.
        let nothing = log.add(
            [Self.wifi(10)], since: [Self.wifi(10)], on: Self.noon("2026-03-09"), calendar: Self.calendar)
        // Some in March.
        let some = log.add(
            [Self.wifi(110, 5)], since: [Self.wifi(10)], on: Self.noon("2026-03-09"), calendar: Self.calendar)
        // Only the second one changed anything.
        #expect(!nothing && some)
        // More the next day, over a cable.
        _ = log.add(
            [InterfaceCounters(name: "en7", kind: .ethernet, received: 50, sent: 0)],
            since: [InterfaceCounters(name: "en7", kind: .ethernet, received: 0, sent: 0)],
            on: Self.noon("2026-03-10"), calendar: Self.calendar)
        // And in April.
        _ = log.add([Self.wifi(7)], since: [Self.wifi(0)], on: Self.noon("2026-04-01"), calendar: Self.calendar)
        // The day.
        #expect(
            log.total(of: .day, containing: Self.noon("2026-03-09"), calendar: Self.calendar).all
                == TrafficTotals(received: 100, sent: 5))
        // The month, by kind.
        #expect(
            log.total(of: .month, containing: Self.noon("2026-03-20"), calendar: Self.calendar)
                == TrafficDay(
                    wifi: TrafficTotals(received: 100, sent: 5), ethernet: TrafficTotals(received: 50, sent: 0)))
        // The year.
        #expect(log.total(of: .year, containing: Self.noon("2026-12-31"), calendar: Self.calendar).all.all == 162)
        // The last days, with an empty one.
        #expect(
            log.recent(3, until: Self.noon("2026-03-11"), calendar: Self.calendar).map(\.traffic.all.all) == [
                105, 50, 0,
            ])
    }

    /// Counters that start over count from zero, and new interfaces wait for a second look.
    @Test func handlesCounterResets() {
        // Empty.
        var log = TrafficLog()
        // Wi-Fi was switched off and on again; a new cable showed up.
        _ = log.add(
            [Self.wifi(30), InterfaceCounters(name: "en9", kind: .ethernet, received: 999, sent: 999)],
            since: [Self.wifi(1000)], on: Self.noon("2026-03-09"), calendar: Self.calendar)
        // Only what Wi-Fi received since.
        #expect(log.total(of: .year, containing: Self.noon("2026-03-09"), calendar: Self.calendar).all.all == 30)
    }

    /// Days over a year old go.
    @Test func forgetsAfterAYear() {
        // Empty.
        var log = TrafficLog()
        // An old day.
        _ = log.add([Self.wifi(1)], since: [Self.wifi(0)], on: Self.noon("2025-01-01"), calendar: Self.calendar)
        // Over a year later.
        _ = log.add([Self.wifi(2)], since: [Self.wifi(0)], on: Self.noon("2026-03-09"), calendar: Self.calendar)
        // Only the new one.
        #expect(Array(log.days.keys) == ["2026-03-09"])
    }

    /// Sleep is left out, and the history survives a restart.
    @Test func leavesSleepOut() async throws {
        // Made-up counters: start, before sleep, after sleep, later.
        let stats = MemorySystemStats(network: [
            [Self.wifi(0)], [Self.wifi(10)], [Self.wifi(5000)], [Self.wifi(5003)],
        ])
        // A temporary file.
        let file = Self.file()
        // Gone afterwards.
        defer { file.remove() }
        // A context.
        let context = FeatureContext(
            featureID: NetworkHistoryFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = NetworkHistoryFeature(context: context, recorder: TrafficRecorder(stats: stats, file: file))
        // Start: the first counters.
        try await feature.start()
        // Nothing yet.
        #expect(feature.model.log == TrafficLog())
        // Sleep: ten more.
        await feature.fallAsleep()
        // Wake: thousands went through meanwhile.
        await feature.wake()
        // Three more.
        await feature.count()
        // Thirteen, not thousands.
        #expect(feature.model.log.total(of: .year, containing: Date(), calendar: .current).all.all == 13)
        // Stop.
        await feature.stop()
        // Nothing left running.
        #expect(context.resources.isEmpty)
        // On disk.
        #expect(file.load() == feature.model.log)
    }
}
