// Foundation provides calendars and dates.
import Foundation
// NotchKit provides the data file.
import NotchKit
// SystemBridge provides the interface counters.
import SystemBridge

/// Counts traffic and keeps the log on disk, off the main thread.
actor TrafficRecorder {
    /// The counters.
    private let stats: any SystemStatsReading
    /// Where the log is kept.
    private let file: FeatureDataFile<TrafficLog>
    /// The user's calendar.
    private let calendar: Calendar
    /// The log, once read from disk.
    private var log: TrafficLog?
    /// The counters at the last count; nil when the next count only sets a starting point.
    private var last: [InterfaceCounters]?

    /// Creates a recorder.
    /// - Parameters:
    ///   - stats: The counters.
    ///   - file: Where the log is kept.
    ///   - calendar: The user's calendar.
    init(stats: any SystemStatsReading, file: FeatureDataFile<TrafficLog>, calendar: Calendar = .current) {
        // Kept.
        self.stats = stats
        // Kept.
        self.file = file
        // Kept.
        self.calendar = calendar
    }

    /// Counts what went through since the last time.
    /// - Parameter date: Now.
    /// - Returns: The log.
    func count(at date: Date = Date()) async -> TrafficLog {
        // From disk the first time.
        var log = self.log ?? file.load() ?? TrafficLog()
        // Now.
        let counters = await stats.network()
        // Compared with the last time, if there was one.
        if let last, log.add(counters, since: last, on: date, calendar: calendar) {
            // Saved; a full disk only loses this count.
            try? file.save(log)
        }
        // For next time.
        last = counters
        // Kept.
        self.log = log
        // As it is.
        return log
    }

    /// Forgets the starting point, so whatever goes through until the next count isn't counted
    /// (the Mac is asleep).
    func pause() {
        // The next count starts over.
        last = nil
    }

    /// Deletes the history.
    func clear() {
        // Empty.
        log = TrafficLog()
        // From disk too.
        file.remove()
    }
}
