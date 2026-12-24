// Foundation provides UUID and UserDefaults.
import Foundation
// NotchKit provides the feature context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import BreakReminders

/// Idle and quiet answers a test sets.
@MainActor
final class FakeBreakConditions: BreakConditions {
    /// Seconds since the last input.
    var idleSeconds: TimeInterval = 0
    /// Whether it's a quiet moment.
    var quiet = false
    /// How often the quiet check ran.
    private(set) var quietChecks = 0

    /// Answers with `quiet`.
    func isQuietTime() async -> Bool {
        // Count it.
        quietChecks += 1
        // The answer.
        return quiet
    }
}

/// TIME-06: reminders come due, stay quiet at bad moments, and time away counts as a break.
@MainActor
struct BreakRemindersTests {
    /// The decision table.
    @Test func decides() {
        // Active and not quiet: remind.
        #expect(BreakDecision.decide(idleSeconds: 10, awaySeconds: 300, isQuietTime: false) == .remind)
        // In a call: wait.
        #expect(BreakDecision.decide(idleSeconds: 10, awaySeconds: 300, isQuietTime: true) == .quiet)
        // Away: start over, even if quiet.
        #expect(BreakDecision.decide(idleSeconds: 400, awaySeconds: 300, isQuietTime: true) == .away)
    }

    /// A due reminder shows and the next one is armed.
    @Test func remindsWhenDue() async throws {
        // Active, not quiet.
        let conditions = FakeBreakConditions()
        // A scheduler with a short snooze.
        let scheduler = BreakScheduler(conditions: conditions, snooze: .milliseconds(40))
        // What it reminded of.
        var reminded: [BreakKind] = []
        // Record reminders.
        scheduler.onRemind = { reminded.append($0) }
        // The eye break every 50 ms.
        scheduler.configure([.eyes: .milliseconds(50)])
        // Wait for one.
        await Self.waitUntil { !reminded.isEmpty }
        // At least one reminder, and still armed for the next.
        #expect(reminded.first == .eyes && scheduler.isArmed(.eyes))
        // Stop.
        scheduler.cancelAll()
    }

    /// A quiet moment snoozes instead of reminding; an away user gets no reminder at all.
    @Test func quietAndAway() async throws {
        // In a call.
        let conditions = FakeBreakConditions()
        // Quiet.
        conditions.quiet = true
        // A scheduler.
        let scheduler = BreakScheduler(conditions: conditions, snooze: .milliseconds(30))
        // Reminders.
        var reminded = 0
        // Count them.
        scheduler.onRemind = { _ in reminded += 1 }
        // Water every 30 ms.
        scheduler.configure([.water: .milliseconds(30)])
        // Wait for two checks.
        await Self.waitUntil { conditions.quietChecks >= 2 }
        // Never shown, but checked (and snoozed) more than once.
        #expect(reminded == 0 && conditions.quietChecks >= 2)
        // The user walks away: idle past the away threshold.
        conditions.idleSeconds = 1000
        // A check that's already under way still finds the call.
        try await Task.sleep(for: .milliseconds(50))
        // The call ends.
        conditions.quiet = false
        // The quiet check count now.
        let checks = conditions.quietChecks
        // Wait.
        try await Task.sleep(for: .milliseconds(150))
        // Still no reminder, and away skips the quiet check entirely.
        #expect(reminded == 0 && conditions.quietChecks == checks)
        // Stop.
        scheduler.cancelAll()
    }

    /// Turning a kind off stops its alarm; an unchanged interval keeps its deadline.
    @Test func configureKeepsAndDrops() {
        // A scheduler.
        let scheduler = BreakScheduler(conditions: FakeBreakConditions())
        // Two kinds.
        scheduler.configure([.eyes: .seconds(600), .stand: .seconds(900)])
        // Both armed.
        #expect(scheduler.isArmed(.eyes) && scheduler.isArmed(.stand))
        // Stand turned off.
        scheduler.configure([.eyes: .seconds(600)])
        // Only the eyes.
        #expect(scheduler.isArmed(.eyes) && !scheduler.isArmed(.stand))
        // Stop.
        scheduler.cancelAll()
        // Nothing armed.
        #expect(!scheduler.isArmed(.eyes))
    }

    /// The feature arms the eye break by default, shows the countdown, and stop releases it all.
    @Test func featureLifecycle() async throws {
        // A context.
        let context = FeatureContext(
            featureID: BreakRemindersFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature with fake conditions.
        let feature = BreakRemindersFeature(
            context: context, scheduler: BreakScheduler(conditions: FakeBreakConditions()))
        // Start.
        try await feature.start()
        // Only the eye break by default, every 20 minutes.
        #expect(feature.scheduler.intervals == [.eyes: .seconds(20 * 60)])
        // Turn water on.
        context.settings[BreakSettings.enabled(.water)] = true
        // Now armed too.
        #expect(feature.scheduler.isArmed(.water))
        // The custom text falls back when empty.
        #expect(!feature.title(for: .custom).isEmpty)
        // The user's own text wins.
        context.settings[BreakSettings.customText] = "Check posture"
        // Used.
        #expect(feature.title(for: .custom) == "Check posture")
        // An eye reminder shows the countdown.
        feature.remind(.eyes)
        // Shown.
        #expect(context.isShowingActivity(id: BreakRemindersFeature.eyeActivityID))
        // Stop.
        await feature.stop()
        // Nothing armed, nothing shown, nothing held.
        #expect(
            !feature.scheduler.isArmed(.eyes) && !context.isShowingActivity(id: BreakRemindersFeature.eyeActivityID)
                && context.resources.isEmpty)
    }

    /// Waits until a condition holds, checking every 10 ms, at most a thousand times.
    /// - Parameter condition: The condition.
    static func waitUntil(_ condition: @MainActor () -> Bool) async {
        // A thousand tries, not a time: on a busy machine the main thread can be taken for seconds.
        for _ in 0..<1_000 where !condition() {
            // Let the alarms run.
            try? await Task.sleep(for: .milliseconds(10))
        }
    }
}
