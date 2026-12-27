// CoreGraphics provides CGRect and CGPoint.
import CoreGraphics
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides a lock for the made-up pointer.
import os

// The module under test.
@testable import NotchKit

/// Whether the level after a volume or brightness key would be seen, asked on the event tap's thread.
@Suite("Island reach")
struct IslandReachTests {
    /// The built-in display.
    static let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// A monitor to its right, reaching further up.
    static let monitor = CGRect(x: 1512, y: -98, width: 1920, height: 1080)

    /// The display under the pointer answers; edges belong to it too, and nowhere means the main display.
    @Test func thePointersDisplayAnswers() {
        // A pointer the test moves.
        let pointer = OSAllocatedUnfairLock<CGPoint?>(initialState: CGPoint(x: 100, y: 100))
        // The note.
        let reach = IslandReach(pointer: { pointer.withLock { $0 } })
        // Before the islands are up, nobody would see a level.
        #expect(!reach.showsLevels)
        // Only the monitor shows levels.
        reach.update([
            .init(frame: Self.builtIn, showsLevels: false), .init(frame: Self.monitor, showsLevels: true),
        ])
        // On the built-in display.
        #expect(!reach.showsLevels)
        // On the monitor, above the built-in display's top edge.
        pointer.withLock { $0 = CGPoint(x: 2000, y: -50) }
        // Its answer.
        #expect(reach.showsLevels)
        // Right on its far corner.
        pointer.withLock { $0 = CGPoint(x: 3432, y: 982) }
        // Still its answer.
        #expect(reach.showsLevels)
        // On no display at all.
        pointer.withLock { $0 = CGPoint(x: -900, y: 5000) }
        // The main display's answer.
        #expect(!reach.showsLevels)
        // Unknown.
        pointer.withLock { $0 = nil }
        // The same.
        #expect(!reach.showsLevels)
        // Now the main one shows levels.
        reach.update([
            .init(frame: Self.builtIn, showsLevels: true), .init(frame: Self.monitor, showsLevels: false),
        ])
        // Heard at once.
        #expect(reach.showsLevels)
        // The islands are gone.
        reach.update([])
        // Nothing.
        #expect(!reach.showsLevels)
    }

    /// The real pointer can be read away from the main thread, measured from the top left like the displays.
    @Test func readsTheRealPointerOnAnyThread() async {
        // Everywhere there could be a pointer.
        let everywhere = CGRect(x: -100_000, y: -100_000, width: 200_000, height: 200_000)
        // The note as the app makes it.
        let reach = IslandReach()
        // The main display says no, but it's nowhere near.
        reach.update([
            .init(frame: CGRect(x: 200_000, y: 0, width: 10, height: 10), showsLevels: false),
            .init(frame: everywhere, showsLevels: true),
        ])
        // Asked on another thread, as the tap does.
        let answer = await Task.detached { reach.showsLevels }.value
        // Found under the pointer.
        #expect(answer)
    }

    /// Only full screen leaves a key to the island; for every other reason, and on the lock screen, it's macOS's.
    @MainActor @Test func theIslandsOwnAnswer() throws {
        // An island on screen.
        let island = try IslandFixture().island
        // Shows them.
        #expect(island.showsLevels)
        // Every reason.
        for reason in IslandHideReason.allCases {
            // Alone.
            island.setHideReasons([reason])
            // Full screen only.
            #expect(island.showsLevels == (reason == .fullScreen), "\(reason)")
            // With full screen.
            island.setHideReasons([reason, .fullScreen])
            // The same.
            #expect(island.showsLevels == (reason == .fullScreen), "\(reason) in full screen")
        }
        // Nothing hides it.
        island.setHideReasons([])
        // But it's on the lock screen.
        island.setLocked(true)
        // Levels aren't made for that.
        #expect(!island.showsLevels)
        // Unlocked.
        island.setLocked(false)
        // Again.
        #expect(island.showsLevels)
    }
}
