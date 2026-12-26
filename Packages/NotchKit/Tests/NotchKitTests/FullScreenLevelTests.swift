// CoreGraphics provides CGSize.
import CoreGraphics
// SwiftUI provides a card's view.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The level after a volume or brightness key while the island is hidden: it comes out over a full-screen app and
/// over nothing else that hides the island (BEH-03, AUD-01).
@MainActor
@Suite("Levels over full screen")
struct FullScreenLevelTests {
    /// The popup after a volume key.
    /// - Parameter level: From 0 to 1.
    private func volume(_ level: Double = 0.5) -> IslandPopup {
        // As the HUDs make it.
        IslandPopup(
            systemImage: "speaker", title: "Volume", duration: 1.5, level: level, group: "huds.level",
            showsOverFullScreen: true)
    }

    /// The level comes out, a held key moves it in place, and then the island is hidden as before, without the
    /// resting island showing in between.
    @Test func levelComesOutAndGoesAgain() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Everything it showed since.
        var shown: [IslandPresentation] = []
        // Where its window ended up.
        var settled: [CGRect?] = []
        // Noted before each change.
        fixture.island.onFrameWillChange = { [island = fixture.island] _, _ in shown.append(island.presentation) }
        // Noted after each change.
        fixture.island.onFrameDidSettle = { settled.append($0) }
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Hidden, with no window.
        #expect(fixture.island.presentation == .hidden && settled == [nil])
        // Louder.
        fixture.island.showPopup(volume(0.5))
        // The level shows.
        #expect(fixture.island.presentation == .popup && fixture.island.shownPopup?.level == 0.5)
        // In a window of its size.
        #expect(settled.last == fixture.island.layout.windowFrame(for: .popup))
        // The island itself is still hidden.
        #expect(fixture.island.state == .hidden)
        // Held down.
        fixture.island.showPopup(volume(0.6))
        // Moved in place.
        #expect(fixture.island.shownPopup?.level == 0.6 && settled.count == 2)
        // Its time is up.
        fixture.scheduler.fire(1.5)
        // Hidden again, and the window is gone.
        #expect(fixture.island.presentation == .hidden && settled.count == 3 && settled.last == .some(nil))
        // From closed to hidden, hidden to the level, and back: the resting island never came between.
        #expect(shown == [.closed, .hidden, .popup])
    }

    /// Anything else stays away: news, answers without the mark, and cards.
    @Test func nothingElseComesOut() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // A line of text.
        fixture.island.showPopup(IslandPopup(systemImage: "bell", title: "News"))
        // Nothing.
        #expect(fixture.island.presentation == .hidden && fixture.island.popup == nil)
        // A message.
        let card = IslandPopup(
            systemImage: "message", title: "Message",
            card: IslandPopupCard(size: CGSize(width: 440, height: 90)) { EmptyView() })
        // Arrives.
        fixture.island.showPopup(card)
        // Nothing either.
        #expect(fixture.island.presentation == .hidden && fixture.island.popup == nil)
        // The volume.
        fixture.island.showPopup(volume())
        // The message again, while the volume shows.
        fixture.island.showPopup(card)
        // Still the volume.
        #expect(fixture.island.popup?.title == "Volume")
        // Its time is up.
        fixture.scheduler.fire(1.5)
        // And nothing came after it.
        #expect(fixture.island.presentation == .hidden && fixture.island.popup == nil)
    }

    /// Hidden for any other reason, or for one more, nothing comes out at all.
    @Test(arguments: IslandHideReason.allCases.filter { $0 != .fullScreen })
    func otherReasonsHideTheLevelToo(_ reason: IslandHideReason) throws {
        // The reason alone, and on top of full screen.
        for reasons in [[reason], [reason, .fullScreen]] as [Set<IslandHideReason>] {
            // A closed island.
            let fixture = try IslandFixture()
            // Hidden.
            fixture.island.setHideReasons(reasons)
            // Louder.
            fixture.island.showPopup(volume())
            // Nothing.
            #expect(fixture.island.presentation == .hidden && fixture.island.popup == nil)
        }
    }

    /// A level that's up goes at once when something else hides the island as well.
    @Test func anotherReasonTakesTheLevelAway() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Louder.
        fixture.island.showPopup(volume())
        // The user hides the island.
        fixture.island.setHideReasons([.fullScreen, .userHidden])
        // Gone, with its countdown.
        #expect(fixture.island.presentation == .hidden && fixture.scheduler.pendingDelays.isEmpty)
        // The island comes back to the full-screen app.
        fixture.island.setHideReasons([.fullScreen])
        // The old level doesn't.
        #expect(fixture.island.presentation == .hidden)
        // The same from an island on screen.
        fixture.island.setHideReasons([])
        // Louder.
        fixture.island.showPopup(volume())
        // The user hides it.
        fixture.island.setHideReasons([.userHidden])
        // Gone too.
        #expect(fixture.island.presentation == .hidden && fixture.island.popup == nil)
    }

    /// A level that's up stays for its time when full screen begins or ends under it.
    @Test func levelOutlivesTheChange() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Louder.
        fixture.island.showPopup(volume())
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Still there.
        #expect(fixture.island.presentation == .popup && fixture.island.state == .hidden)
        // The video ends.
        fixture.island.setHideReasons([])
        // Still there.
        #expect(fixture.island.presentation == .popup && fixture.island.state == .closed)
        // Its time is up.
        fixture.scheduler.fire(1.5)
        // The resting island.
        #expect(fixture.island.presentation == .closed)
    }

    /// The pointer on the level, a click and a swipe don't bring the island out; the shortcut still does.
    @Test func levelDoesNotOpenTheIsland() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Louder.
        fixture.island.showPopup(volume())
        // The pointer rests on it.
        fixture.island.pointerMoved(inside: true)
        // A click.
        _ = fixture.island.handleClick(count: 1)
        // A swipe down.
        fixture.island.handleSwipe(.down, inHeader: true)
        // Still only the level, on its way out.
        #expect(fixture.island.state == .hidden && fixture.scheduler.pendingDelays == [1.5])
        // The shortcut.
        fixture.island.send(.toggle)
        // Open.
        #expect(fixture.island.presentation == .open)
    }

    /// Cards that wait for the island aren't used up behind the video by a volume key.
    @Test func waitingCardsAreKept() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // On the lock screen.
        fixture.island.setLocked(true)
        // A message waits for the user.
        fixture.island.showPopup(
            IslandPopup(
                systemImage: "message", title: "Message", duration: 5,
                card: IslandPopupCard(size: CGSize(width: 440, height: 90)) { EmptyView() }))
        // Back to a video that fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Unlocked.
        fixture.island.setLocked(false)
        // Louder.
        fixture.island.showPopup(volume())
        // Its time is up.
        fixture.scheduler.fire(1.5)
        // The message isn't counting down where nobody sees it.
        #expect(fixture.island.popup == nil && fixture.scheduler.pendingDelays.isEmpty)
        // The video ends.
        fixture.island.setHideReasons([])
        // Louder.
        fixture.island.showPopup(volume())
        // Its time is up.
        fixture.scheduler.fire(1.5)
        // Now it shows.
        #expect(fixture.island.popup?.title == "Message" && fixture.island.presentation == .popup)
    }
}
