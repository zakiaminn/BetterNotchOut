// CoreGraphics provides CGEventType.
import CoreGraphics
// Foundation provides dates, UUIDs and files.
import Foundation
// NotchKit provides the feature context, focus session and event tap.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import Activity

/// TIME-10's counting and scoring, off the main actor.
struct ActivityCountingTests {
    /// Each kind of event adds what it should; repeats and other events add nothing.
    @Test func eventsCount() {
        // A counter.
        let counter = ActivityCounter()
        // Two key presses.
        counter.count(TapEvent(type: .keyDown, keyCode: 0))
        // A second.
        counter.count(TapEvent(type: .keyDown, keyCode: 1))
        // An auto-repeat doesn't count.
        counter.count(TapEvent(type: .keyDown, keyCode: 1, isRepeat: true))
        // A release doesn't count.
        counter.count(TapEvent(type: .keyUp, keyCode: 1))
        // Two clicks.
        counter.count(TapEvent(type: .leftMouseDown))
        // A right click.
        counter.count(TapEvent(type: .rightMouseDown))
        // A 3-4-5 move.
        counter.count(TapEvent(type: .mouseMoved, deltaX: 3, deltaY: 4))
        // A drag of 5.
        counter.count(TapEvent(type: .leftMouseDragged, deltaX: -5))
        // Drain.
        let counts = counter.drain()
        // Two keys, two clicks, ten points.
        #expect(counts == ActivityCounts(keystrokes: 2, clicks: 2, pointerPoints: 10))
        // Draining empties it.
        #expect(counter.drain().isEmpty)
    }

    /// Counting from many threads at once loses nothing.
    @Test func countsFromManyThreads() async {
        // A counter.
        let counter = ActivityCounter()
        // Eight tasks, a thousand keys each.
        await withTaskGroup(of: Void.self) { group in
            // Each task.
            for _ in 0..<8 {
                // Count a thousand keys.
                group.addTask { for _ in 0..<1000 { counter.count(TapEvent(type: .keyDown)) } }
            }
        }
        // All of them.
        #expect(counter.drain().keystrokes == 8000)
    }

    /// Days and totals add up; old days drop but totals stay.
    @Test func historyRecords() throws {
        // A fixed calendar.
        var calendar = Calendar(identifier: .gregorian)
        // UTC, so the test doesn't depend on where it runs.
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        // A day.
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        // Empty history.
        var history = ActivityHistory()
        // Two records the same day.
        history.record(ActivityDay(keystrokes: 10, clicks: 2, meters: 1.5), on: day, calendar: calendar)
        // The second.
        history.record(ActivityDay(keystrokes: 5, focusMinutes: 25), on: day, calendar: calendar)
        // Combined.
        #expect(
            history.day(day, calendar: calendar)
                == ActivityDay(keystrokes: 15, clicks: 2, meters: 1.5, focusMinutes: 25))
        // Many more days.
        for offset in 1...(ActivityHistory.keptDays + 5) {
            // One key a day.
            history.record(
                ActivityDay(keystrokes: 1), on: day.addingTimeInterval(Double(offset) * 86_400), calendar: calendar)
        }
        // Old days dropped.
        #expect(history.days.count == ActivityHistory.keptDays)
        // The first day is gone from the list.
        #expect(history.day(day, calendar: calendar) == ActivityDay())
        // But it still counts in the totals.
        #expect(history.total.keystrokes == 15 + ActivityHistory.keptDays + 5)
    }

    /// Levels: 0, 100, 300, 600 points; progress runs 0 to 1 within a level.
    @Test func levels() {
        // The start.
        #expect(ActivityLevel.level(for: 0) == 1)
        // Just short of level 2.
        #expect(ActivityLevel.level(for: 99.9) == 1)
        // Level 2.
        #expect(ActivityLevel.level(for: 100) == 2)
        // Level 3.
        #expect(ActivityLevel.level(for: 300) == 3)
        // Level 4.
        #expect(ActivityLevel.level(for: 600) == 4)
        // Halfway through level 2 (100 to 300).
        #expect(abs(ActivityLevel.progress(for: 200) - 0.5) < 1e-9)
        // A big number stays consistent.
        let big = ActivityLevel.level(for: 1_000_000)
        // Between its threshold and the next.
        #expect(ActivityLevel.threshold(big) <= 1_000_000 && ActivityLevel.threshold(big + 1) > 1_000_000)
    }

    /// Rings, calories and experience follow their formulas.
    @Test func ringsAndScores() {
        // A day.
        let day = ActivityDay(keystrokes: 2_500, clicks: 1_000, meters: 50, focusMinutes: 60)
        // Default goals.
        let rings = ActivityGoals().rings(for: day)
        // Half of each.
        #expect(rings.move == 0.5 && rings.type == 0.5 && rings.focus == 0.5)
        // 3.75 + 1 + 1.5 kcal.
        #expect(abs(day.calories - 6.25) < 1e-9)
        // 250 + 200 + 50 + 120 points.
        #expect(abs(day.experience - 620) < 1e-9)
    }
}

/// TIME-10's model and feature on the main actor.
@MainActor
struct ActivityFeatureTests {
    /// Focus time counts while a focus session runs, from a manual clock.
    @Test func focusMinutesCount() {
        // A manual monotonic clock.
        var now = ContinuousClock.now
        // A box so the closure sees changes.
        let clock = InstantBox(now)
        // The model.
        let model = ActivityModel(instant: { clock.value })
        // Focus starts.
        model.focusChanged(true)
        // Thirty minutes pass.
        now += .seconds(30 * 60)
        // Tell the box.
        clock.value = now
        // Refresh.
        model.refresh()
        // Thirty minutes.
        #expect(abs(model.today.focusMinutes - 30) < 1e-6)
        // Ten more, then focus ends.
        clock.value = now + .seconds(600)
        // End.
        model.focusChanged(false)
        // Forty in all.
        #expect(abs(model.today.focusMinutes - 40) < 1e-6)
        // Time after the end doesn't count.
        clock.value = now + .seconds(3_600)
        // Refresh.
        model.refresh()
        // Still forty.
        #expect(abs(model.today.focusMinutes - 40) < 1e-6)
    }

    /// Through the tap: events count, the history is saved on stop and loaded on start.
    @Test func featureCountsAndSaves() async throws {
        // A temporary folder.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: directory) }
        // The file.
        let file = FeatureDataFile<ActivityHistory>(
            feature: ActivityFeature.id, name: "history.json", directory: directory)
        // A detached tap.
        let center = EventTapCenter.detached()
        // Where activities are posted.
        let activities = ActivityCenter()
        // A context.
        let context = FeatureContext(
            featureID: ActivityFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: activities)
        // The feature.
        let feature = ActivityFeature(context: context, file: file, focusSession: FocusSession(), tapCenter: center)
        // Start.
        try await feature.start()
        // Listen only, to keys, clicks and movement.
        #expect(center.wanted?.filters == false && center.wanted?.mask == ActivityFeature.events)
        // Three keys and a click.
        for type in [CGEventType.keyDown, .keyDown, .keyDown, .leftMouseDown] {
            // Deliver it; listening always passes.
            #expect(center.deliver(TapEvent(type: type)) == .pass)
        }
        // Rings beside the notch on.
        context.settings[ActivitySettings.notchRings] = true
        // Shown.
        #expect(activities.activity(id: ActivityFeature.ringsActivityID)?.priority == ActivityFeature.ringsPriority)
        // Off again.
        context.settings[ActivitySettings.notchRings] = false
        // Gone.
        #expect(activities.activity(id: ActivityFeature.ringsActivityID) == nil)
        // Stop (saves).
        await feature.stop()
        // Nothing held, no tap wanted.
        #expect(context.resources.isEmpty && center.wanted == nil)
        // The file holds them.
        let saved = try #require(file.load())
        // Three keys and a click.
        #expect(saved.total.keystrokes == 3 && saved.total.clicks == 1)
        // A fresh feature loads them.
        let again = ActivityFeature(context: context, file: file, focusSession: FocusSession(), tapCenter: center)
        // Start.
        try await again.start()
        // Loaded.
        #expect(again.model?.history.total.keystrokes == 3)
        // Clearing forgets them, on disk too.
        again.clearHistory()
        // Empty.
        #expect(again.model?.history.total.keystrokes == 0 && file.load() == nil)
        // Stop.
        await again.stop()
    }
}

/// A monotonic instant a test can move.
@MainActor
final class InstantBox {
    /// The current instant.
    var value: ContinuousClock.Instant

    /// Starts at an instant.
    /// - Parameter value: The instant.
    init(_ value: ContinuousClock.Instant) {
        // Store it.
        self.value = value
    }
}
