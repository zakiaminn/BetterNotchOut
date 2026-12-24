// AppKit reads pictures.
import AppKit
// Foundation provides dates and files.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The features whose files are read.
@testable import Activity
@testable import NetworkHistory
@testable import NotchKit
@testable import ScreenTime
@testable import SongID
// The feature under test.
@testable import YearInReview

/// Tests for Year in Review (APP-08).
@MainActor
@Suite("Year in Review")
struct YearInReviewTests {
    /// A calendar that doesn't depend on this Mac.
    private nonisolated static let calendar: Calendar = {
        // The usual one.
        var calendar = Calendar(identifier: .gregorian)
        // At Greenwich.
        calendar.timeZone = .gmt
        // Ready.
        return calendar
    }()

    /// Noon on a day.
    /// - Parameters:
    ///   - year: The year.
    ///   - month: The month.
    ///   - day: The day.
    private static func noon(_ year: Int, _ month: Int, _ day: Int) -> Date {
        // Always a real one.
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    /// A new temporary data folder.
    private static func makeFolder() -> URL {
        // Its own for each test.
        FileManager.default.temporaryDirectory.appendingPathComponent("year-\(UUID().uuidString)")
    }

    /// Writes what the Activity feature would write.
    /// - Parameters:
    ///   - days: Keys pressed, by day.
    ///   - folder: The data folder.
    private static func write(keys days: [String: Int], to folder: URL) throws {
        // The feature's own types.
        try write(days.mapValues { ActivityDay(keystrokes: $0) }, to: folder)
    }

    /// Writes days in the Activity feature's own file.
    /// - Parameters:
    ///   - days: The days.
    ///   - folder: The data folder.
    private static func write(_ days: [String: ActivityDay], to folder: URL) throws {
        // The feature's own type.
        var history = ActivityHistory()
        // Day by day.
        for (key, day) in days {
            // Year, month and day.
            let parts = key.split(separator: "-").compactMap { Int($0) }
            // As the feature records it.
            history.record(day, on: noon(parts[0], parts[1], parts[2]), calendar: calendar)
        }
        // Where the feature has it.
        try FeatureDataFile<ActivityHistory>(feature: ActivityFeature.id, name: "history.json", directory: folder)
            .save(history)
    }

    /// The reader understands what the four features really write.
    @Test func readsWhatTheFeaturesWrite() throws {
        // A temporary home.
        let folder = Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The rings, one day.
        try Self.write(["2026-03-01": ActivityDay(keystrokes: 7, clicks: 5, meters: 3, focusMinutes: 2)], to: folder)
        // An hour in an app.
        var usage = UsageLedger()
        // At noon.
        usage.add(
            "editor", from: Self.noon(2026, 3, 1), to: Self.noon(2026, 3, 1) + 3600, calendar: Self.calendar)
        // Written.
        try FeatureDataFile<UsageLedger>(feature: ScreenTimeFeature.id, name: "usage.json", directory: folder)
            .save(usage)
        // Some data; its type only counts, so the file is made from its own coding.
        let day = TrafficDay(
            wifi: TrafficTotals(received: 10, sent: 1), ethernet: TrafficTotals(received: 100, sent: 2))
        // As the log writes it.
        let log = try JSONDecoder().decode(
            TrafficLog.self, from: JSONEncoder().encode(["days": ["2026-03-01": day]]))
        // Written.
        try FeatureDataFile<TrafficLog>(feature: NetworkHistoryFeature.id, name: "traffic.json", directory: folder)
            .save(log)
        // Two songs by one artist.
        var library = SongLibrary()
        // The same evening.
        for title in ["One", "Two"] {
            // Heard.
            library.add(SongMatch(title: title, artist: "Somebody", date: Self.noon(2026, 3, 1), source: .shortcut))
        }
        // Written.
        try FeatureDataFile<SongLibrary>(feature: SongIDFeature.id, name: "library.json", directory: folder)
            .save(library)
        // Everything in one day.
        let summary = try #require(
            YearKeeper.look(at: [YearPeriod(key: "2026-03")], in: folder, calendar: Self.calendar).first)
        // Each number.
        #expect(
            summary.totals
                == YearTotals(
                    keystrokes: 7, clicks: 5, meters: 3, focusMinutes: 2, bytes: 113, apps: ["editor": 3600], songs: 2,
                    artists: ["Somebody": 2]))
        // One day, though four features counted it.
        #expect(summary.activeDays == 1)
        // The names are the features' own.
        #expect(
            Set(YearSource.allCases.map(\.rawValue))
                == Set(
                    [ActivityFeature.id, ScreenTimeFeature.id, NetworkHistoryFeature.id, SongIDFeature.id].map(
                        \.rawValue)))
        // Looking writes nothing.
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("yearInReview").path))
    }

    /// Days stay in their month after their feature forgot them, and never count twice.
    @Test func monthsOutlastTheHistories() async throws {
        // A temporary home.
        let folder = Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // This month and this year.
        let periods = [YearPeriod(key: "2026-03"), YearPeriod(key: "2026")]
        // Three days, the last one today.
        try Self.write(keys: ["2026-03-01": 1, "2026-03-04": 10, "2026-03-05": 100], to: folder)
        // The first look.
        let first = YearKeeper(directory: folder, calendar: Self.calendar)
        // Everything's in it, today too.
        #expect(await first.summaries(of: periods, now: Self.noon(2026, 3, 5)).map(\.totals.keystrokes) == [111, 111])
        // Again, with more keys today.
        try Self.write(keys: ["2026-03-01": 1, "2026-03-04": 10, "2026-03-05": 200], to: folder)
        // Nothing twice.
        #expect(await first.summaries(of: periods, now: Self.noon(2026, 3, 5)).map(\.totals.keystrokes) == [211, 211])
        // A month later the feature has forgotten March, and the app was restarted.
        try Self.write(keys: ["2026-04-02": 1000], to: folder)
        // March's first day was over at the last look; the others weren't for sure.
        let second = YearKeeper(directory: folder, calendar: Self.calendar)
        // What's left.
        let later = await second.summaries(of: periods, now: Self.noon(2026, 4, 2))
        // The kept day, and April in the year.
        #expect(later.map(\.totals.keystrokes) == [1, 1001])
        // Each month has its own bar.
        #expect(later[1].months.mapValues(\.keystrokes) == [3: 1, 4: 1000])
        // Two days.
        #expect(later[1].activeDays == 2)
    }

    /// Starting over forgets the past, though the features still have it.
    @Test func startsOver() async throws {
        // A temporary home.
        let folder = Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // Two days.
        try Self.write(keys: ["2026-03-01": 1, "2026-03-05": 100], to: folder)
        // Counted.
        let keeper = YearKeeper(directory: folder, calendar: Self.calendar)
        // The month.
        let month = [YearPeriod(key: "2026-03")]
        // Both.
        #expect(await keeper.summaries(of: month, now: Self.noon(2026, 3, 5)).first?.totals.keystrokes == 101)
        // From today.
        await keeper.clear(now: Self.noon(2026, 3, 5))
        // Only today, also after a restart.
        for keeper in [keeper, YearKeeper(directory: folder, calendar: Self.calendar)] {
            // Not the first of March.
            #expect(await keeper.summaries(of: month, now: Self.noon(2026, 3, 5)).first?.totals.keystrokes == 100)
        }
    }

    /// Periods know their names and their neighbors.
    @Test func periods() {
        // A day in December.
        let date = Self.noon(2026, 12, 23)
        // Its month and year.
        #expect(YearPeriod.month(of: date, calendar: Self.calendar).key == "2026-12")
        // Without a month.
        let year = YearPeriod.year(of: date, calendar: Self.calendar)
        // The year before.
        #expect(year.key == "2026" && year.isYear && year.previousYear.key == "2025")
        // Written with its number.
        #expect(year.title(calendar: .current).contains("2026"))
    }

    /// Only numbers that aren't zero are shown, and only apps that still exist.
    @Test func factsAndApps() {
        // A quiet month.
        let totals = YearTotals(keystrokes: 3, focusMinutes: 0.2, apps: ["a": 50, "gone": 500, "b": 50, "c": 90])
        // Under a minute of focus is nothing; three minutes of apps is something.
        #expect(YearFact.all(for: totals).map(\.id) == ["apps", "keys"])
        // The longest first, ties by name, without the one that's gone.
        #expect(YearApp.top(totals, count: 2) { $0 == "gone" ? nil : $0.uppercased() }.map(\.name) == ["C", "A"])
        // Nothing at all.
        #expect(YearFact.all(for: YearTotals()).isEmpty)
    }

    /// The popup comes once, in January, when there's enough to look at.
    @Test func announcesOnce() async throws {
        // A temporary home.
        let folder = Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // Forty days of last year.
        let days = (1...40).map { (String(format: "2026-%02d-%02d", $0 > 28 ? 11 : 10, ($0 - 1) % 28 + 1), 5) }
        // Written.
        try Self.write(keys: Dictionary(uniqueKeysWithValues: days), to: folder)
        // The services.
        let harness = FeatureHarness(YearInReviewFeature.id)
        // The time.
        final class Clock {
            /// Now.
            var now = Date.distantPast
        }
        // Still December.
        let clock = Clock()
        // The last day.
        clock.now = Self.noon(2026, 12, 31)
        // The feature.
        let feature = YearInReviewFeature(
            context: harness.context, keeper: YearKeeper(directory: folder, calendar: Self.calendar),
            now: { clock.now })
        // On.
        try await feature.start()
        // Its tab and its command are there.
        #expect(harness.tabs.tab(id: YearInReviewFeature.tabID) != nil)
        // The command leads to the picture.
        #expect(await harness.commands.commands().map(\.id) == ["yearInReview.shareNotch"])
        // This month has nothing, so last year isn't the one before 2026.
        #expect(feature.model.summaries.map(\.period.key) == ["2026-12", "2026"])
        // Too early.
        #expect(harness.said.isEmpty)
        // The new year.
        clock.now = Self.noon(2027, 1, 1)
        // Its first look.
        await feature.lookBack()
        // Ready.
        #expect(harness.said.count == 1)
        // The tab opens at last year.
        #expect(feature.model.current?.period.key == "2026")
        // The day after.
        clock.now = Self.noon(2027, 1, 2)
        // Again.
        await feature.lookBack()
        // Not again.
        #expect(harness.said.count == 1)
        // Off.
        await feature.stop()
        // Nothing left behind.
        #expect(harness.context.resources.isEmpty && harness.tabs.tabs.isEmpty)
    }

    /// Both pictures can be drawn, at twice their size.
    @Test func drawsPictures() throws {
        // Some numbers.
        var summary = YearSummary(period: YearPeriod(key: "2026"))
        // A little.
        summary.totals = YearTotals(keystrokes: 1000)
        // The year's.
        let year = try #require(
            SharePicture.png(of: YearCard(summary: summary, apps: [], title: "2026"), size: YearCard.size))
        // The notch's.
        let notch = try #require(
            SharePicture.png(of: NotchCard(theme: .standard, tabs: ["house"]), size: NotchCard.size))
        // Their pixels.
        for (data, size) in [(year, YearCard.size), (notch, NotchCard.size)] {
            // Read back.
            let picture = try #require(NSBitmapImageRep(data: data))
            // Twice the points.
            #expect(picture.pixelsWide == Int(size.width) * 2 && picture.pixelsHigh == Int(size.height) * 2)
        }
    }
}
