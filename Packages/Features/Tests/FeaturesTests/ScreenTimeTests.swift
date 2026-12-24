// Foundation provides dates, UUIDs and files.
import Foundation
// NotchKit provides the feature context and data files.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import ScreenTime

/// Input and video answers a test sets.
@MainActor
final class FakePresence: PresenceSource {
    /// Seconds since the last input.
    var secondsSinceLastInput: TimeInterval = 0
    /// Whether a video holds the display on.
    var otherAppKeepsDisplayOn = false
}

/// TIME-11: the ledger and the tracker.
@MainActor
struct ScreenTimeTests {
    /// A calendar in UTC so the tests don't depend on where they run.
    static let calendar: Calendar = {
        // Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        // UTC.
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        // Ready.
        return calendar
    }()

    /// A span across midnight is split between the two days.
    @Test func splitsAtMidnight() throws {
        // 23:50 UTC on some day.
        let start = try #require(
            Self.calendar.date(from: DateComponents(year: 2026, month: 3, day: 4, hour: 23, minute: 50)))
        // Twenty minutes later, 00:10 the next day.
        let end = start.addingTimeInterval(20 * 60)
        // A ledger.
        var ledger = UsageLedger()
        // Add the span.
        ledger.add("com.example.editor", from: start, to: end, calendar: Self.calendar)
        // Ten minutes the first day.
        #expect(ledger.usage(on: start, calendar: Self.calendar)["com.example.editor"] == 600)
        // Ten minutes the next.
        #expect(ledger.usage(on: end, calendar: Self.calendar)["com.example.editor"] == 600)
        // A backwards span adds nothing.
        ledger.add("com.example.editor", from: end, to: start, calendar: Self.calendar)
        // Unchanged.
        #expect(ledger.usage(on: end, calendar: Self.calendar)["com.example.editor"] == 600)
        // The week holds both.
        #expect(ledger.usage(weekOf: start, calendar: Self.calendar)["com.example.editor"] == 1200)
    }

    /// Old days are dropped.
    @Test func keepsFiveWeeks() {
        // A ledger.
        var ledger = UsageLedger()
        // Fifty days of a minute each.
        for day in 0..<50 {
            // A minute at noon each day.
            let noon = Date(timeIntervalSince1970: 1_800_000_000 + Double(day) * 86_400)
            // Add.
            ledger.add("com.example.app", from: noon, to: noon.addingTimeInterval(60), calendar: Self.calendar)
        }
        // Only the newest five weeks.
        #expect(ledger.days.count == UsageLedger.keptDays)
    }

    /// Time goes to the app in front; a lock pauses it.
    @Test func followsTheFrontApp() {
        // A tracker with fixed answers.
        let tracker = ScreenTimeTracker(presence: FakePresence())
        // The start.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // The editor comes forward.
        tracker.appActivated("com.example.editor", at: t0)
        // Two minutes later the browser.
        tracker.appActivated("com.example.browser", at: t0.addingTimeInterval(120))
        // A minute later the screen locks.
        tracker.pause(.locked, at: t0.addingTimeInterval(180))
        // Ten minutes locked, then unlocked.
        tracker.resume(.locked, at: t0.addingTimeInterval(780))
        // Another minute.
        tracker.commit(until: t0.addingTimeInterval(840))
        // The day's usage.
        let usage = tracker.ledger.usage(on: t0)
        // Two minutes of editor.
        #expect(usage["com.example.editor"] == 120)
        // One minute before the lock and one after.
        #expect(usage["com.example.browser"] == 120)
    }

    /// Idleness pauses from when input stopped; input resumes from when it came back; a video
    /// keeps counting.
    @Test func idlePausesUnlessVideo() {
        // Answers the test sets.
        let presence = FakePresence()
        // A tracker.
        let tracker = ScreenTimeTracker(presence: presence)
        // Two minutes to idle.
        tracker.idleThreshold = 120
        // The start.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // The editor.
        tracker.appActivated("com.example.editor", at: t0)
        // Five minutes later, idle for three of them.
        presence.secondsSinceLastInput = 180
        // The minute check.
        tracker.tick(at: t0.addingTimeInterval(300))
        // Paused for idleness.
        #expect(tracker.paused == .idle)
        // Only the two active minutes count.
        #expect(tracker.ledger.usage(on: t0)["com.example.editor"] == 120)
        // At 10:00, input came back 30 s ago.
        presence.secondsSinceLastInput = 30
        // The check.
        tracker.tick(at: t0.addingTimeInterval(600))
        // Counting again, and the last 30 s count.
        #expect(tracker.paused.isEmpty && tracker.ledger.usage(on: t0)["com.example.editor"] == 150)
        // Now a long idle stretch while a video plays.
        presence.secondsSinceLastInput = 500
        // A video holds the display on.
        presence.otherAppKeepsDisplayOn = true
        // The check a minute later.
        tracker.tick(at: t0.addingTimeInterval(660))
        // Still counting: 60 more seconds.
        #expect(tracker.paused.isEmpty && tracker.ledger.usage(on: t0)["com.example.editor"] == 210)
    }

    /// Sleep and lock both pause; counting resumes only when both have ended.
    @Test func reasonsStack() {
        // A tracker.
        let tracker = ScreenTimeTracker(presence: FakePresence())
        // The start.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // The editor.
        tracker.appActivated("com.example.editor", at: t0)
        // Locked at one minute.
        tracker.pause(.locked, at: t0.addingTimeInterval(60))
        // Asleep too.
        tracker.pause(.asleep, at: t0.addingTimeInterval(70))
        // Wakes (still locked).
        tracker.resume(.asleep, at: t0.addingTimeInterval(1000))
        // Still paused.
        #expect(tracker.paused == .locked && tracker.current == nil)
        // An app switch while locked doesn't count either.
        tracker.appActivated("com.example.browser", at: t0.addingTimeInterval(1010))
        // Unlocked.
        tracker.resume(.locked, at: t0.addingTimeInterval(1100))
        // Twenty seconds of browser.
        tracker.commit(until: t0.addingTimeInterval(1120))
        // The day's usage.
        let usage = tracker.ledger.usage(on: t0)
        // One minute of editor, twenty seconds of browser.
        #expect(usage["com.example.editor"] == 60 && usage["com.example.browser"] == 20)
    }

    /// A missed sleep notice can't add hours: each commit adds at most the longest span.
    @Test func capsLongSpans() {
        // A tracker.
        let tracker = ScreenTimeTracker(presence: FakePresence())
        // The start.
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        // The editor.
        tracker.appActivated("com.example.editor", at: t0)
        // Five hours pass unseen.
        tracker.commit(until: t0.addingTimeInterval(5 * 3600))
        // At most the cap.
        #expect(tracker.ledger.usage(on: t0)["com.example.editor"] == ScreenTimeTracker.longestSpan)
    }

    /// The feature saves on stop, loads on start, and clears on request.
    @Test func featureSavesAndClears() async throws {
        // A temporary folder.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: directory) }
        // The file.
        let file = FeatureDataFile<UsageLedger>(feature: ScreenTimeFeature.id, name: "usage.json", directory: directory)
        // Some saved usage.
        var saved = UsageLedger()
        // A minute of an app now.
        saved.add("com.example.editor", from: Date().addingTimeInterval(-60), to: Date())
        // On disk.
        try file.save(saved)
        // A context.
        let context = FeatureContext(
            featureID: ScreenTimeFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = ScreenTimeFeature(context: context, file: file, presence: FakePresence())
        // Start.
        try await feature.start()
        // Loaded.
        #expect((feature.tracker?.ledger.usage(on: Date())["com.example.editor"] ?? 0) >= 60)
        // Clear.
        feature.clearHistory()
        // Gone, on disk too.
        #expect(feature.tracker?.ledger.days.isEmpty == true && file.load() == nil)
        // Stop.
        await feature.stop()
        // Nothing held.
        #expect(context.resources.isEmpty)
    }

    /// Durations read naturally.
    @Test func durations() {
        // Under an hour.
        #expect(ScreenTimeTabView.duration(12 * 60 + 30) == "12m")
        // Over an hour.
        #expect(ScreenTimeTabView.duration(2 * 3600 + 5 * 60) == "2h 05m")
    }

    /// The top apps come out longest first, ties by ID.
    @Test func topApps() {
        // Usage.
        let usage = ["b": 10.0, "a": 10.0, "c": 30.0, "d": 1.0]
        // The top three.
        #expect(AppUsage.top(usage, limit: 3).map(\.id) == ["c", "a", "b"])
    }
}
