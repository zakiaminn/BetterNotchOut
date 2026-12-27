// CoreGraphics provides CGRect and CGPoint.
import CoreGraphics
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides a lock for the made-up pointer.
import os

// The module under test.
@testable import NotchKit

/// Whether a level or a card would be seen, asked on other threads.
@Suite("Island reach")
struct IslandReachTests {
    /// The built-in display.
    static let builtIn = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// A monitor to its right, reaching further up.
    static let monitor = CGRect(x: 1512, y: -98, width: 1920, height: 1080)

    /// The display under the pointer answers; edges belong to it too, and nowhere means the main display.
    @MainActor @Test func thePointersDisplayAnswers() {
        // A pointer the test moves.
        let pointer = OSAllocatedUnfairLock<CGPoint?>(initialState: CGPoint(x: 100, y: 100))
        // The note.
        let reach = IslandReach(pointer: { pointer.withLock { $0 } })
        // Before the islands are up, nobody would see a level.
        #expect(!reach.showsLevels)
        // Only the monitor shows levels.
        reach.update([
            .init(frame: Self.builtIn, showsLevels: false, cardIslands: []),
            .init(frame: Self.monitor, showsLevels: true, cardIslands: [2]),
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
            .init(frame: Self.builtIn, showsLevels: true, cardIslands: []),
            .init(frame: Self.monitor, showsLevels: false, cardIslands: []),
        ])
        // Heard at once.
        #expect(reach.showsLevels)
        // The islands are gone.
        reach.update([])
        // Nothing.
        #expect(!reach.showsLevels)
    }

    /// The real pointer can be read away from the main thread, measured from the top left like the displays.
    @MainActor @Test func readsTheRealPointerOnAnyThread() async {
        // Everywhere there could be a pointer.
        let everywhere = CGRect(x: -100_000, y: -100_000, width: 200_000, height: 200_000)
        // The note as the app makes it.
        let reach = IslandReach()
        // The main display says no, but it's nowhere near.
        reach.update([
            .init(frame: CGRect(x: 200_000, y: 0, width: 10, height: 10), showsLevels: false, cardIslands: []),
            .init(frame: everywhere, showsLevels: true, cardIslands: []),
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

    /// Cards go to the island by the pointer, and the note also knows the others.
    @MainActor @Test func cardsFollowThePointer() {
        // A pointer the test moves.
        let pointer = OSAllocatedUnfairLock<CGPoint?>(initialState: CGPoint(x: 100, y: 100))
        // The note.
        let reach = IslandReach(pointer: { pointer.withLock { $0 } })
        // Before the islands are up, nobody would see a card.
        #expect(reach.cardIslands == ([], []))
        // A video fills the built-in display.
        reach.update([
            .init(frame: Self.builtIn, showsLevels: true, cardIslands: []),
            .init(frame: Self.monitor, showsLevels: true, cardIslands: [2]),
        ])
        // Not here, but over there. The level is another question.
        #expect(reach.cardIslands == ([], [2]) && reach.showsLevels)
        // On the monitor.
        pointer.withLock { $0 = CGPoint(x: 2000, y: 100) }
        // Here.
        #expect(reach.cardIslands == ([2], [2]))
    }

    /// Who follows the cards hears each change once, and nothing about anything else.
    @MainActor @Test func tellsWhenCardsMove() {
        // The note.
        let reach = IslandReach(pointer: { .zero })
        // How often it was told.
        var count = 0
        // Following.
        let subscription = reach.onCardChange { count += 1 }
        // The islands are up.
        reach.update([.init(frame: Self.builtIn, showsLevels: true, cardIslands: [1])])
        // Heard.
        #expect(count == 1)
        // Only the level is another one, as when a feature hides the island in full screen.
        reach.update([.init(frame: Self.builtIn, showsLevels: false, cardIslands: [1])])
        // The same again, as with every app that comes to the front.
        reach.update([.init(frame: Self.builtIn, showsLevels: false, cardIslands: [1])])
        // No news.
        #expect(count == 1)
        // Hidden.
        reach.update([.init(frame: Self.builtIn, showsLevels: false, cardIslands: [])])
        // Heard.
        #expect(count == 2)
        // No longer following.
        subscription.cancel()
        // Back.
        reach.update([.init(frame: Self.builtIn, showsLevels: true, cardIslands: [1])])
        // Not heard.
        #expect(count == 2)
    }

    /// Cards show on an island that's there, also behind the open panel and on the lock screen, where they wait. An
    /// island that's hidden, or only out on request, shows none.
    @MainActor @Test func theIslandsAnswerForCards() throws {
        // An island on screen.
        let fixture = try IslandFixture()
        // Shorthand.
        let island = fixture.island
        // Shows them.
        #expect(island.showsCards)
        // Every reason to hide.
        for reason in IslandHideReason.allCases {
            // Hidden.
            island.setHideReasons([reason])
            // None, also over full screen, where levels show.
            #expect(!island.showsCards, "\(reason)")
        }
        // The shortcut has it out over a full-screen app.
        island.send(.toggle)
        // Open, until it closes and hides again.
        #expect(island.state == .open && !island.showsCards)
        // Closed.
        island.send(.toggle)
        // Hidden.
        #expect(island.state == .hidden && !island.showsCards)
        // Nothing hides it.
        island.setHideReasons([])
        // Again.
        #expect(island.showsCards)
        // Opened.
        island.send(.toggle)
        // A card comes out from behind the panel.
        #expect(island.state == .open && island.showsCards)
        // On the lock screen.
        island.setLocked(true)
        // A card waits for the unlock.
        #expect(island.showsCards)
    }

    /// The displays' answers follow the same rules as popups: the pointer's island, any island for a display without
    /// one, or all of them.
    @MainActor @Test func theDisplaysAnswers() throws {
        // Made-up islands on displays 1 and 2.
        let islands = try [1, 2].map { try IslandFixture(displayID: $0).island }
        // A third display has no island.
        let screens: [(id: DisplayID?, frame: CGRect)] = [
            (1, Self.builtIn), (2, Self.monitor), (3, CGRect(x: 0, y: 982, width: 800, height: 600)),
        ]
        // Where cards go from each display.
        func cards(followsPointer: Bool) -> [Set<DisplayID>] {
            // As the coordinator notes it.
            DisplayCoordinator.reach(of: screens, islands: islands, followsPointer: followsPointer).map(\.cardIslands)
        }
        // Both are there.
        #expect(cards(followsPointer: true) == [[1], [2], [1]])
        // With popups on every display.
        #expect(cards(followsPointer: false) == [[1, 2], [1, 2], [1, 2]])
        // A video fills the first.
        islands[0].setHideReasons([.fullScreen])
        // Only that one shows none.
        #expect(cards(followsPointer: true) == [[], [2], []])
        // The other one is enough.
        #expect(cards(followsPointer: false) == [[2], [2], [2]])
        // Levels come out over the video.
        #expect(
            DisplayCoordinator.reach(of: screens, islands: islands, followsPointer: true).map(\.showsLevels) == [
                true, true, true,
            ])
        // The user hides both.
        for island in islands { island.setHideReasons([.userHidden]) }
        // Nowhere.
        #expect(cards(followsPointer: true) == [[], [], []] && cards(followsPointer: false) == [[], [], []])
        // No islands at all.
        #expect(
            DisplayCoordinator.reach(of: screens, islands: [], followsPointer: false).allSatisfy {
                // Neither.
                !$0.showsLevels && $0.cardIslands.isEmpty
            })
    }
}
