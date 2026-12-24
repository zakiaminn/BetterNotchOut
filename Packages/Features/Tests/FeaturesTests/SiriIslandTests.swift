// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context and commands.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// The lock shared with the fake window list.
import os

// The feature under test.
@testable import SiriIsland

/// The Siri island: it appears and goes with Siri's window. Siri is never opened for real.
@MainActor
@Suite("Siri island", .serialized)
struct SiriIslandTests {
    /// A Siri the test moves around.
    @MainActor
    private final class FakeSiri {
        /// Its process.
        var processID: pid_t?
        /// Told when apps change.
        var changed: (@MainActor () -> Void)?
        /// How often it was opened.
        var opened = 0
        /// Whether it's on screen, and how often that was asked.
        let window = OSAllocatedUnfairLock(initialState: (isShowing: false, looks: 0))

        /// The feature's world.
        /// - Parameter slow: The wait between rare looks.
        func environment(slow: Duration = .milliseconds(2)) -> SiriEnvironment {
            // For the window list's thread.
            let window = window
            // Nothing real.
            return SiriEnvironment(
                processID: { self.processID },
                observeApps: { changed in
                    // Kept.
                    self.changed = changed
                    // Ended.
                    return { self.changed = nil }
                },
                isShowing: { _ in
                    // Counted and answered.
                    window.withLock { state in
                        // One more.
                        state.looks += 1
                        // The answer.
                        return state.isShowing
                    }
                }, open: { self.opened += 1 }, quickPause: .milliseconds(2), slowPause: slow)
        }
    }

    /// Waits for something to become true.
    /// - Parameter condition: What.
    private func wait(for condition: () -> Bool) async throws {
        // Two seconds at most.
        for _ in 0..<1_000 where !condition() { try await Task.sleep(for: .milliseconds(2)) }
    }

    /// A context of its own.
    private func makeContext() -> FeatureContext {
        // Nothing shared.
        FeatureContext(
            featureID: SiriIslandFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: ActivityCenter())
    }

    /// Nothing is asked before Siri runs; then the island follows its window.
    @Test func followsSiri() async throws {
        // Not running.
        let siri = FakeSiri()
        // The context.
        let context = makeContext()
        // The feature.
        let feature = SiriIslandFeature(context: context, environment: siri.environment())
        // Started.
        try await feature.start()
        // Another app starts.
        siri.changed?()
        // A while.
        try await Task.sleep(for: .milliseconds(20))
        // Not a single look.
        #expect(siri.window.withLock { $0.looks } == 0)
        // Siri is called.
        siri.processID = 42
        // On screen.
        siri.window.withLock { $0.isShowing = true }
        // Noticed.
        siri.changed?()
        // On the island.
        try await wait { context.isShowingActivity(id: SiriIslandFeature.activityID) }
        // There.
        #expect(context.isShowingActivity(id: SiriIslandFeature.activityID))
        // Gone, though its process stays.
        siri.window.withLock { $0.isShowing = false }
        // Off the island.
        try await wait { !context.isShowingActivity(id: SiriIslandFeature.activityID) }
        // Gone.
        #expect(!context.isShowingActivity(id: SiriIslandFeature.activityID))
        // Back again.
        siri.window.withLock { $0.isShowing = true }
        // On the island.
        try await wait { context.isShowingActivity(id: SiriIslandFeature.activityID) }
        // Its process quits.
        siri.processID = nil
        // Noticed.
        siri.changed?()
        // Off at once.
        #expect(!context.isShowingActivity(id: SiriIslandFeature.activityID))
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty && siri.changed == nil)
    }

    /// When Siri only waits in the background, looks become rare; calling it makes them quick again.
    @Test func slowsDown() async throws {
        // Running, not on screen.
        let siri = FakeSiri()
        // Its process.
        siri.processID = 42
        // The context.
        let context = makeContext()
        // Rare looks never come in this test.
        let feature = SiriIslandFeature(context: context, environment: siri.environment(slow: .seconds(600)))
        // Started.
        try await feature.start()
        // Every quick look.
        try await wait { siri.window.withLock { $0.looks } >= SiriIslandFeature.quickLooks }
        // A while longer.
        try await Task.sleep(for: .milliseconds(30))
        // No more than those.
        #expect(siri.window.withLock { $0.looks } == SiriIslandFeature.quickLooks)
        // Called from the palette.
        #expect(await context.commands.run(id: "siriIsland.open"))
        // Opened.
        #expect(siri.opened == 1)
        // Looking again.
        try await wait { siri.window.withLock { $0.looks } > SiriIslandFeature.quickLooks }
        // Quickly.
        #expect(siri.window.withLock { $0.looks } > SiriIslandFeature.quickLooks)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }
}
