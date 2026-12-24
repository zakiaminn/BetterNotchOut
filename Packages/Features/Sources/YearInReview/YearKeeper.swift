// Foundation provides dates and files.
import Foundation
// NotchKit provides the data files.
import NotchKit

/// Reads the other features' histories. They're read as files, so the review works whether or not a feature is on
/// right now, and none of them has to know about it. A test checks these shapes against what the features write.
struct YearHistoryReader: Sendable {
    /// The activity rings' file.
    private struct ActivityFile: Codable, Sendable {
        /// One day.
        struct Day: Codable, Sendable {
            /// Keys pressed.
            var keystrokes: Int
            /// Clicks.
            var clicks: Int
            /// Pointer travel.
            var meters: Double
            /// Focus time.
            var focusMinutes: Double
        }
        /// By day.
        var days: [String: Day]
    }

    /// Network History's file.
    private struct TrafficFile: Codable, Sendable {
        /// Both directions.
        struct Totals: Codable, Sendable {
            /// Bytes in.
            var received: UInt64
            /// Bytes out.
            var sent: UInt64
        }
        /// One day.
        struct Day: Codable, Sendable {
            /// Over Wi-Fi.
            var wifi: Totals
            /// Over Ethernet.
            var ethernet: Totals
        }
        /// By day.
        var days: [String: Day]
    }

    /// Screen Time's file.
    private struct UsageFile: Codable, Sendable {
        /// Seconds by day and app.
        var days: [String: [String: Double]]
    }

    /// Song ID's file.
    private struct SongFile: Codable, Sendable {
        /// One song.
        struct Song: Codable, Sendable {
            /// Who made it.
            var artist: String?
            /// When it was heard.
            var date: Date
        }
        /// The newest first.
        var history: [Song]
    }

    /// The app's data folder.
    let directory: URL
    /// The user's calendar.
    let calendar: Calendar

    /// Everything the features remember now.
    func read() -> YearHistory {
        // The answer.
        var history = YearHistory()
        // The rings.
        history.days[.activity] = load(ActivityFile.self, .activity, "history.json")?.days.mapValues {
            // As totals.
            YearTotals(
                keystrokes: $0.keystrokes, clicks: $0.clicks, meters: $0.meters, focusMinutes: $0.focusMinutes)
        }
        // The network.
        history.days[.networkHistory] = load(TrafficFile.self, .networkHistory, "traffic.json")?.days.mapValues {
            // Both ways, both kinds.
            YearTotals(bytes: $0.wifi.received + $0.wifi.sent + $0.ethernet.received + $0.ethernet.sent)
        }
        // The apps.
        history.days[.screenTime] = load(UsageFile.self, .screenTime, "usage.json")?.days.mapValues {
            // By app.
            YearTotals(apps: $0)
        }
        // The songs, which have dates instead of days.
        if let songs = load(SongFile.self, .songID, "library.json")?.history {
            // Gathered by day.
            history.days[.songID] = Dictionary(grouping: songs) {
                YearBook.dayKey(for: $0.date, calendar: calendar)
            }.mapValues { songs in
                // How many, and whose.
                YearTotals(
                    songs: songs.count,
                    artists: Dictionary(songs.compactMap(\.artist).map { ($0, 1) }, uniquingKeysWith: +))
            }
        }
        // Without days that have nothing, which would count as active ones.
        history.days = history.days.mapValues { $0.filter { !$0.value.isEmpty } }
        // Done.
        return history
    }

    /// Reads one file.
    /// - Parameters:
    ///   - type: Its shape.
    ///   - source: Whose it is.
    ///   - name: Its name.
    private func load<File: Codable & Sendable>(_ type: File.Type, _ source: YearSource, _ name: String) -> File? {
        // nil when the feature never ran.
        FeatureDataFile<File>(feature: FeatureID(source.rawValue), name: name, directory: directory).load()
    }
}

/// Keeps the monthly totals up to date, away from the main thread.
actor YearKeeper {
    /// The user's calendar.
    let calendar: Calendar
    /// Reads the histories.
    private let reader: YearHistoryReader
    /// Where the totals are.
    private let file: FeatureDataFile<YearBook>
    /// The totals, once read.
    private var book: YearBook?

    /// Creates a keeper.
    /// - Parameters:
    ///   - directory: The app's data folder.
    ///   - calendar: The user's calendar.
    init(directory: URL = FeatureDataFile<YearBook>.defaultDirectory, calendar: Calendar = .current) {
        // Kept.
        self.calendar = calendar
        // For the histories.
        reader = YearHistoryReader(directory: directory, calendar: calendar)
        // For our own file.
        file = FeatureDataFile(feature: YearBook.feature, name: "months.json", directory: directory)
    }

    /// Adds the days that are over, and tells the numbers of some periods.
    /// - Parameters:
    ///   - periods: The months and years to show.
    ///   - now: The time.
    func summaries(of periods: [YearPeriod], now: Date = Date()) -> [YearSummary] {
        // What there was.
        var book = self.book ?? file.load() ?? YearBook()
        // What there is.
        let history = reader.read()
        // Yesterday may still be waiting to be written by its feature, so it's added tomorrow.
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        // Only real changes are written.
        if book.add(history, before: YearBook.dayKey(for: yesterday, calendar: calendar)) { try? file.save(book) }
        // For next time.
        self.book = book
        // With yesterday and today.
        return periods.map { book.summary(of: $0, with: history) }
    }

    /// Tells the numbers of some periods without writing anything.
    /// - Parameters:
    ///   - periods: The months and years to show.
    ///   - directory: The app's data folder.
    ///   - calendar: The user's calendar.
    static func look(
        at periods: [YearPeriod], in directory: URL = FeatureDataFile<YearBook>.defaultDirectory, calendar: Calendar
    ) -> [YearSummary] {
        // What was kept.
        let file = FeatureDataFile<YearBook>(
            feature: YearBook.feature, name: "months.json", directory: directory)
        // With what there is.
        let history = YearHistoryReader(directory: directory, calendar: calendar).read()
        // Together.
        let book = file.load() ?? YearBook()
        // Each period.
        return periods.map { book.summary(of: $0, with: history) }
    }

    /// Starts over: nothing from before today counts any more.
    /// - Parameter now: The time.
    func clear(now: Date = Date()) {
        // From today on.
        let empty = YearBook(since: YearBook.dayKey(for: now, calendar: calendar))
        // Replaces the old totals.
        try? file.save(empty)
        // Here too.
        book = empty
    }
}
