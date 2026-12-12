// Foundation provides UUID and UserDefaults.
import Foundation
// NotchKit provides the feature context and the event tap.
import NotchKit
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import KeyboardCleaner

/// Records blackouts instead of covering the screens.
@MainActor
final class FakeBlackout: BlackoutPresenting {
    /// Whether the black screens are up.
    private(set) var isShown = false
    /// The Unlock button's action, while shown.
    private(set) var unlock: (@MainActor () -> Void)?

    /// Records the blackout.
    /// - Parameters:
    ///   - lock: The lock.
    ///   - unlock: The Unlock button's action.
    func show(lock: KeyboardLock, unlock: @escaping @MainActor () -> Void) {
        // Up.
        isShown = true
        // Keep the button's action.
        self.unlock = unlock
    }

    /// Records the removal.
    func hide() {
        // Down.
        isShown = false
        // No button.
        unlock = nil
    }
}

/// TIME-13: the keyboard lock swallows keys only while locked, and every way out works.
@MainActor
struct KeyboardCleanerTests {
    /// A feature on a detached tap, with a fake blackout.
    /// - Parameter failing: A tap failure to simulate.
    static func make(failing: EventTapCenter.TapFailure? = nil) -> (
        KeyboardCleanerFeature, EventTapCenter, FakeBlackout, FeatureContext
    ) {
        // A tap that never installs.
        let center = EventTapCenter.detached(failing: failing)
        // No real windows.
        let blackout = FakeBlackout()
        // Settings of its own.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // The context.
        let context = FeatureContext(
            featureID: KeyboardCleanerFeature.id, settings: settings, permissions: PermissionsCenter(),
            tabs: TabRegistry())
        // The feature.
        let feature = KeyboardCleanerFeature(context: context, blackout: blackout, tapCenter: center)
        // All of it.
        return (feature, center, blackout, context)
    }

    /// Locked: every key is swallowed; ⌃⌥⌘⎋ unlocks and the tap goes away.
    @Test func swallowsUntilShortcut() async throws {
        // The parts.
        let (feature, center, blackout, context) = Self.make()
        // Start.
        try await feature.start()
        // No tap while unlocked.
        #expect(center.wanted == nil)
        // Lock (a click).
        feature.toggle()
        // Locked, filtering every keyboard event, without a blackout.
        #expect(feature.lock.isLocked && center.wanted?.filters == true && !blackout.isShown)
        // The mask covers keys, modifiers and media keys.
        #expect(center.wanted?.mask == KeyboardLockFilter.mask)
        // A letter is swallowed.
        #expect(center.deliver(TapEvent(type: .keyDown, keyCode: 0)) == .swallow)
        // Escape alone is swallowed and doesn't unlock.
        #expect(center.deliver(TapEvent(type: .keyDown, keyCode: 53)) == .swallow)
        // Let any hop run.
        await Self.settle()
        // Still locked.
        #expect(feature.lock.isLocked)
        // The shortcut.
        let shortcut = TapEvent(type: .keyDown, keyCode: 53, flags: [.maskControl, .maskAlternate, .maskCommand])
        // Swallowed too.
        #expect(center.deliver(shortcut) == .swallow)
        // Let the unlock hop run.
        await Self.settle()
        // Unlocked and the tap is gone.
        #expect(!feature.lock.isLocked && center.wanted == nil)
        // Stop.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }

    /// Holding the button blacks out the screens; the Unlock button ends it all.
    @Test func holdBlacksOut() async throws {
        // The parts.
        let (feature, center, blackout, _) = Self.make()
        // Start.
        try await feature.start()
        // Hold.
        feature.startCleaning(blackout: true)
        // Locked and black.
        #expect(feature.lock.isLocked && blackout.isShown)
        // Click Unlock.
        blackout.unlock?()
        // All gone.
        #expect(!feature.lock.isLocked && !blackout.isShown && center.wanted == nil)
        // Stop.
        await feature.stop()
    }

    /// The lock ends by itself on time.
    @Test func endsOnTime() async throws {
        // A bare lock.
        let lock = KeyboardLock()
        // A short lock.
        lock.lock(for: .milliseconds(80), blackout: false)
        // Locked.
        #expect(lock.isLocked && lock.isAlarmArmed)
        // Wait past the end (up to 2 s on a busy machine).
        await BreakRemindersTests.waitUntil { !lock.isLocked }
        // Unlocked.
        #expect(!lock.isLocked && lock.remaining() == .zero)
    }

    /// Stopping the feature while locked unlocks and removes the black screens.
    @Test func stopUnlocks() async throws {
        // The parts.
        let (feature, center, blackout, context) = Self.make()
        // Start.
        try await feature.start()
        // Lock with a blackout.
        feature.startCleaning(blackout: true)
        // Stop.
        await feature.stop()
        // Unlocked, nothing shown, no tap, nothing held.
        #expect(!feature.lock.isLocked && !blackout.isShown && center.wanted == nil && context.resources.isEmpty)
    }

    /// Without Accessibility the lock doesn't pretend: it unlocks at once.
    @Test func missingPermissionDoesNotLock() async throws {
        // A tap that reports missing Accessibility.
        let (feature, center, blackout, _) = Self.make(failing: .needsAccessibility)
        // Start.
        try await feature.start()
        // Try to lock with a blackout.
        feature.startCleaning(blackout: true)
        // Not locked, nothing black, no tap wanted.
        #expect(!feature.lock.isLocked && !blackout.isShown && center.wanted == nil)
        // Stop.
        await feature.stop()
    }

    /// The setting's length is kept within range.
    @Test func lengthIsClamped() async throws {
        // The parts.
        let (feature, _, _, context) = Self.make()
        // Start.
        try await feature.start()
        // An absurd length.
        context.settings[KeyboardCleanerSettings.seconds] = 100_000
        // Lock.
        feature.startCleaning(blackout: false)
        // At most the top of the range.
        #expect(feature.lock.remaining() <= .seconds(KeyboardCleanerSettings.range.upperBound))
        // Stop.
        await feature.stop()
    }

    /// The countdown shows in the closed island while locked and goes away on unlock.
    @Test func countdownActivity() async throws {
        // Where activities are posted.
        let activities = ActivityCenter()
        // The context.
        let context = FeatureContext(
            featureID: KeyboardCleanerFeature.id,
            settings: SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: activities)
        // The feature on a detached tap.
        let feature = KeyboardCleanerFeature(context: context, blackout: FakeBlackout(), tapCenter: .detached())
        // Start.
        try await feature.start()
        // Lock.
        feature.toggle()
        // The countdown shows.
        #expect(activities.activity(id: KeyboardCleanerFeature.activityID) != nil)
        // Unlock.
        feature.toggle()
        // Gone.
        #expect(activities.activity(id: KeyboardCleanerFeature.activityID) == nil)
        // Stop.
        await feature.stop()
        // Nothing held.
        #expect(context.resources.isEmpty)
    }

    /// Yields so queued main-actor tasks run.
    static func settle() async {
        // A few turns of the main actor.
        for _ in 0..<5 { await Task.yield() }
        // And a short sleep.
        try? await Task.sleep(for: .milliseconds(20))
    }
}
