// AppKit provides the window with a text field.
import AppKit
// CoreGraphics provides CGSize.
import CoreGraphics
// Foundation provides files and UUID.
import Foundation
// NotchUI provides the motion system.
import NotchUI
// SwiftUI provides the card's view.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Popup cards: notifications and messages with their own view, buttons and text fields.
@MainActor
@Suite("Popup cards")
struct PopupCardTests {
    /// A popup with a card.
    /// - Parameters:
    ///   - title: Its text while small.
    ///   - expandsOnHover: Whether it starts small.
    ///   - takesTyping: Whether it has a text field.
    ///   - waitsItsTurn: Whether it waits for others instead of getting lost.
    ///   - group: The conversation it belongs to.
    ///   - id: Its identity; a new one unless a test shows a card again.
    private func card(
        _ title: String = "Card", expandsOnHover: Bool = false, takesTyping: Bool = false, waitsItsTurn: Bool = false,
        group: String? = nil, id: UUID = UUID()
    ) -> IslandPopup {
        // 5 s on screen, 90 points below the notch row.
        IslandPopup(
            systemImage: "bell", title: title, duration: 5, group: group,
            card: IslandPopupCard(
                size: CGSize(width: 440, height: 90), expandsOnHover: expandsOnHover, takesTyping: takesTyping
            ) { Text(verbatim: title) }, waitsItsTurn: waitsItsTurn, id: id)
    }

    /// The title of a new song: a line of text that covers a card for a moment.
    private var songTitle: IslandPopup {
        // As Now Playing shows it.
        IslandPopup(systemImage: "music.note", title: "Song", duration: 3, importance: .notice)
    }

    /// A card that remembers what's typed in it, as long as it's the same view.
    private struct TypedCard: View {
        /// Its text.
        let title: String
        /// What was typed.
        @State private var answer = ""

        /// The text and the field.
        var body: some View {
            // Both.
            HStack {
                // The text.
                Text(verbatim: title)
                // The field.
                TextField("Reply", text: $answer)
            }
        }
    }

    /// A card decides its own size, and gives the space back to plain popups.
    @Test func cardSetsTheSize() throws {
        // A closed island beside a 220 × 38 notch.
        let island = try IslandFixture().island
        // The card.
        island.showPopup(card())
        // Its own width, and its height below the notch row.
        #expect(island.layout.bodySize(for: .popup) == CGSize(width: 440, height: 128))
        // A plain popup.
        island.dismissPopup()
        // After it.
        island.showPopup(IslandPopup(systemImage: "bell", title: "Plain"))
        // The usual strip.
        #expect(island.layout.bodySize(for: .popup) == CGSize(width: 420, height: 72))
    }

    /// Settings changing while a card is up don't take its room away.
    @Test func cardKeepsItsSizeThroughLayoutChanges() throws {
        // A closed island.
        let island = try IslandFixture().island
        // The card.
        island.showPopup(card())
        // A layout from the settings, which knows nothing of the card.
        var layout = island.layout
        // No card.
        layout.popupCard = nil
        // Something else changed.
        layout.openWidth = 700
        // Applied.
        island.applyLayout(layout, animated: true)
        // Still there.
        #expect(island.layout.popupCard == CGSize(width: 440, height: 90))
    }

    /// Reading a card stops its countdown, never opens the panel, and leaves clicks to its buttons.
    @Test func pointerHoldsTheCard() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The card.
        fixture.island.showPopup(card())
        // Counting down.
        #expect(fixture.scheduler.pendingDelays == [5])
        // The pointer comes.
        fixture.island.pointerMoved(inside: true)
        // No countdown, and no hover countdown to open either.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // Still closed under it.
        #expect(fixture.island.state == .closed)
        // Clicks go to the card.
        #expect(!fixture.island.handleClick(count: 1))
        // Still closed.
        #expect(fixture.island.state == .closed)
        // The pointer leaves.
        fixture.island.pointerMoved(inside: false)
        // Counting down again.
        fixture.scheduler.fire(5)
        // Gone.
        #expect(fixture.island.popup == nil)
    }

    /// A card that expands on hover starts as a plain popup.
    @Test func expandsOnHover() throws {
        // A closed island.
        let island = try IslandFixture().island
        // A small one.
        island.showPopup(card(expandsOnHover: true))
        // The usual strip.
        #expect(island.layout.popupCard == nil)
        // The pointer comes.
        island.pointerMoved(inside: true)
        // All of it.
        #expect(island.layout.popupCard == CGSize(width: 440, height: 90))
    }

    /// Cards replace each other, except while one is read; then they wait their turn.
    @Test func cardsWaitWhileOneIsRead() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Two cards in a row.
        fixture.island.showPopup(card("One"))
        // The second.
        fixture.island.showPopup(card("Two"))
        // Replaced.
        #expect(fixture.island.popup?.title == "Two")
        // Read.
        fixture.island.pointerMoved(inside: true)
        // A third.
        fixture.island.showPopup(card("Three"))
        // Not yet.
        #expect(fixture.island.popup?.title == "Two")
        // Done reading.
        fixture.island.pointerMoved(inside: false)
        // Its time is up.
        fixture.scheduler.fire(5)
        // The third's turn.
        #expect(fixture.island.popup?.title == "Three")
    }

    /// A volume key covers a card for a moment; then the card is back.
    @Test func plainPopupsOnlyCoverACard() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The card.
        fixture.island.showPopup(card("Message"))
        // A volume key.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume", level: 0.5, group: "huds"))
        // The volume shows.
        #expect(fixture.island.popup?.title == "Volume")
        // Held down.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume", level: 0.6, group: "huds"))
        // Released.
        fixture.scheduler.fire(2)
        // The card again.
        #expect(fixture.island.popup?.title == "Message")
        // With its size.
        #expect(fixture.island.layout.popupCard != nil)
    }

    /// A newer card takes the place of one that a song's title covers, as it does without the title, so the older one
    /// doesn't come out after it. One that mustn't get lost still does.
    /// - Parameter waitsItsTurn: Whether the older one mustn't get lost.
    @Test(arguments: [false, true])
    func newerCardsReplaceACoveredOne(waitsItsTurn: Bool) throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A notification.
        fixture.island.showPopup(card("Older", waitsItsTurn: waitsItsTurn))
        // The next song starts.
        fixture.island.showPopup(songTitle)
        // Its title covers the notification.
        #expect(fixture.island.popup?.title == "Song")
        // Another notification.
        fixture.island.showPopup(card("Newer"))
        // It shows at once, for its whole time.
        #expect(fixture.island.popup?.title == "Newer" && fixture.scheduler.pendingDelays == [5])
        // Its time is up.
        fixture.scheduler.fire(5)
        // The older one only comes back if it mustn't get lost, for its whole time.
        #expect(fixture.island.popup?.title == (waitsItsTurn ? "Older" : nil))
        // Its time is up too.
        if waitsItsTurn { fixture.scheduler.fire(5) }
        // The resting island.
        #expect(fixture.island.presentation == .closed && fixture.scheduler.pendingDelays.isEmpty)
    }

    /// Nor does the older one come out after an unlock, when the Mac is locked while the newer one is up.
    @Test func replacedCardsDontComeBackAfterTheUnlock() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A notification.
        fixture.island.showPopup(card("Older"))
        // A song's title covers it.
        fixture.island.showPopup(songTitle)
        // Another notification.
        fixture.island.showPopup(card("Newer"))
        // Locked.
        fixture.island.setLocked(true)
        // Unlocked.
        fixture.island.setLocked(false)
        // The newer one again.
        #expect(fixture.island.popup?.title == "Newer")
        // Its time is up.
        fixture.scheduler.fire(5)
        // Nothing else comes.
        #expect(fixture.island.presentation == .closed)
    }

    /// A card that's being read isn't lost when a song's title covers it and another one comes: that one waits, as it
    /// does without the title.
    /// - Parameter staysInside: Whether the pointer is still on the island then. The title is smaller than the card, so
    ///   a pointer on the card's lower part is beside it without having moved.
    @Test(arguments: [true, false])
    func cardsThatAreReadOutlastATitle(staysInside: Bool) throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A notification.
        fixture.island.showPopup(card("Read"))
        // The pointer is on it.
        fixture.island.pointerMoved(inside: true)
        // A song's title covers it.
        fixture.island.showPopup(songTitle)
        // The pointer is beside that, or still on it.
        fixture.island.pointerMoved(inside: staysInside)
        // Another notification.
        fixture.island.showPopup(card("Newer"))
        // The title goes.
        fixture.scheduler.fire(3)
        // The card is back under the pointer.
        fixture.island.pointerMoved(inside: true)
        // The first one can be read on.
        #expect(fixture.island.popup?.title == "Read" && fixture.scheduler.pendingDelays.isEmpty)
        // The pointer leaves.
        fixture.island.pointerMoved(inside: false)
        // Its time is up.
        fixture.scheduler.fire(5)
        // The newer one's turn.
        #expect(fixture.island.popup?.title == "Newer" && fixture.scheduler.pendingDelays == [5])
        // Its time is up.
        fixture.scheduler.fire(5)
        // Each came once.
        #expect(fixture.island.presentation == .closed)
    }

    /// The same when the pointer comes to the island, or the shortcut opens the panel, only once the title is up.
    /// - Parameter opensPanel: Whether the panel opens, or the pointer comes.
    @Test(arguments: [true, false])
    func coveredCardsAreHeldLikeOthers(opensPanel: Bool) throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A notification.
        fixture.island.showPopup(card("Older"))
        // A song's title covers it.
        fixture.island.showPopup(songTitle)
        // The panel, or the pointer.
        if opensPanel { fixture.island.send(.toggle) } else { fixture.island.pointerMoved(inside: true) }
        // Another notification.
        fixture.island.showPopup(card("Newer"))
        // The title goes.
        fixture.scheduler.fire(3)
        // The older one is there, and its time doesn't run.
        #expect(fixture.island.popup?.title == "Older" && !fixture.scheduler.pendingDelays.contains(5))
        // The panel closes, or the pointer leaves.
        if opensPanel { fixture.island.send(.close) } else { fixture.island.pointerMoved(inside: false) }
        // Now it does.
        fixture.scheduler.fire(5)
        // The newer one's turn.
        #expect(fixture.island.popup?.title == "Newer" && fixture.scheduler.pendingDelays == [5])
        // Its time is up.
        fixture.scheduler.fire(5)
        // Each came once.
        #expect(fixture.island.presentation == .closed)
    }

    /// Typing in a card keeps it up whatever else happens, until the keyboard goes elsewhere.
    @Test func typingKeepsTheCard() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A card without a text field doesn't get the keyboard.
        fixture.island.showPopup(card())
        // No.
        #expect(!fixture.island.allowsTyping)
        // One with a text field does.
        let reply = card("Reply", takesTyping: true)
        // Shown.
        fixture.island.showPopup(reply)
        // Yes.
        #expect(fixture.island.allowsTyping)
        // Clicked.
        fixture.island.setTypingInCard(true)
        // No countdown.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // A volume key doesn't take the text away.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // Still the reply.
        #expect(fixture.island.popup == reply)
        // Sent.
        fixture.island.dismissPopup(id: reply.id)
        // Gone, and the keyboard with it.
        #expect(fixture.island.popup == nil && !fixture.island.isTypingInCard && !fixture.island.allowsTyping)
    }

    /// Swiping up puts a card away; one that waited comes next, one taken back never does.
    @Test func swipesAndTakingBack() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The first.
        fixture.island.showPopup(card("One"))
        // Read.
        fixture.island.pointerMoved(inside: true)
        // Two more wait.
        let second = card("Two")
        // The second.
        fixture.island.showPopup(second)
        // The third.
        fixture.island.showPopup(card("Three"))
        // The second isn't needed any more.
        fixture.island.dismissPopup(id: second.id)
        // The first is still up.
        #expect(fixture.island.popup?.title == "One")
        // Pushed up.
        #expect(fixture.island.handleSwipe(.up, inHeader: false))
        // The third.
        #expect(fixture.island.popup?.title == "Three")
    }

    /// A card that waits its turn lets the one on screen finish, and comes back after one that took its place.
    @Test func patientCardsAreNotLost() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Something that needs an answer.
        fixture.island.showPopup(card("Question", waitsItsTurn: true))
        // Up at once, since nothing else is.
        #expect(fixture.island.popup?.title == "Question")
        // The greeting, a moment later.
        fixture.island.showPopup(card("Hello"))
        // News right after it.
        fixture.island.showPopup(card("Updated"))
        // The newest shows.
        #expect(fixture.island.popup?.title == "Updated")
        // Its time is up.
        fixture.scheduler.fire(5)
        // The question again, for its whole time.
        #expect(fixture.island.popup?.title == "Question" && fixture.scheduler.pendingDelays == [5])
        // Answered or not, it's over then.
        fixture.scheduler.fire(5)
        // Nothing comes after it.
        #expect(fixture.island.popup == nil && fixture.scheduler.pendingDelays.isEmpty)
        // The other way round: the greeting is up.
        fixture.island.showPopup(card("Hello"))
        // The question comes.
        fixture.island.showPopup(card("Question", waitsItsTurn: true))
        // It waits, although nobody reads the greeting.
        #expect(fixture.island.popup?.title == "Hello")
        // Its time is up.
        fixture.scheduler.fire(5)
        // Now it's the question's turn.
        #expect(fixture.island.popup?.title == "Question")
    }

    /// Volume keys and a row of messages don't push such a card out either.
    @Test func patientCardsOutlastTheOthers() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Something that needs an answer.
        let question = card("Question", waitsItsTurn: true)
        // Shown.
        fixture.island.showPopup(question)
        // A volume key covers it.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // A message takes the volume's place.
        fixture.island.showPopup(card("Message 0"))
        // Another volume key covers the message.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // Released.
        fixture.scheduler.fire(2)
        // The message is read.
        fixture.island.pointerMoved(inside: true)
        // Many more come, more than can wait.
        for number in 1...8 { fixture.island.showPopup(card("Message \(number)")) }
        // What came up, in this order.
        var titles: [String] = []
        // One after another.
        while let popup = fixture.island.popup, titles.count < 20 {
            // Noted.
            titles.append(popup.title)
            // Pushed away.
            fixture.island.handleSwipe(.up, inHeader: false)
        }
        // The newest messages, and the question after them; only messages were dropped.
        #expect(titles == ["Message 0", "Message 5", "Message 6", "Message 7", "Message 8", "Question"])
        // While a volume key covers a message.
        fixture.island.pointerMoved(inside: false)
        // The message.
        fixture.island.showPopup(card("Message"))
        // The key.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // The question waits for both.
        fixture.island.showPopup(question)
        // Released.
        fixture.scheduler.fire(2)
        // The message first.
        #expect(fixture.island.popup?.title == "Message")
        // Taken back meanwhile, because it was answered somewhere else.
        fixture.island.dismissPopup(id: question.id)
        // The message's time is up.
        fixture.scheduler.fire(5)
        // It never comes.
        #expect(fixture.island.popup == nil)
    }

    /// Such a card waits while the island is hidden, and is there as soon as the island is. A line of text can't wait.
    @Test func patientCardsWaitForTheIsland() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Something that needs an answer.
        fixture.island.showPopup(card("Question", waitsItsTurn: true))
        // An ordinary card.
        fixture.island.showPopup(card("Message"))
        // A line of text with the mark, which means nothing without a card.
        fixture.island.showPopup(IslandPopup(systemImage: "bell", title: "News", waitsItsTurn: true))
        // Nothing comes out, and no time runs.
        #expect(fixture.island.presentation == .hidden && fixture.scheduler.pendingDelays.isEmpty)
        // The video ends.
        fixture.island.setHideReasons([])
        // There it is, with its whole time.
        #expect(fixture.island.popup?.title == "Question" && fixture.scheduler.pendingDelays == [5])
        // Over.
        fixture.scheduler.fire(5)
        // The others are gone, as always.
        #expect(fixture.island.popup == nil)
        // On the lock screen.
        fixture.island.setLocked(true)
        // The question comes there.
        fixture.island.showPopup(card("Question", waitsItsTurn: true))
        // Not to be seen.
        #expect(fixture.island.popup == nil && fixture.island.presentation == .closed)
        // Unlocked.
        fixture.island.setLocked(false)
        // Now it is.
        #expect(fixture.island.popup?.title == "Question")
    }

    /// Such a card isn't used up where nobody sees it: when a video starts while it's up, or behind the open panel.
    @Test func patientCardsAreOnlyUpWhileTheyreSeen() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Something that needs an answer.
        fixture.island.showPopup(card("Question", waitsItsTurn: true))
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Its time doesn't run.
        #expect(fixture.island.popup == nil && !fixture.scheduler.pendingDelays.contains(5))
        // The video ends.
        fixture.island.setHideReasons([])
        // Back, for its whole time.
        #expect(fixture.island.popup?.title == "Question" && fixture.scheduler.pendingDelays.contains(5))
        // A volume key covers it.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume", showsOverFullScreen: true))
        // The next video.
        fixture.island.setHideReasons([.fullScreen])
        // The volume stays, as over any video.
        #expect(fixture.island.popup?.title == "Volume")
        // Released.
        fixture.scheduler.fire(2)
        // The question doesn't come out there.
        #expect(fixture.island.popup == nil)
        // The video ends.
        fixture.island.setHideReasons([])
        // It does now.
        #expect(fixture.island.popup?.title == "Question")
        // The shortcut opens the panel over it.
        fixture.island.send(.toggle)
        // Its time doesn't run there either.
        #expect(
            fixture.island.state == .open && fixture.island.popup == nil && !fixture.scheduler.pendingDelays.contains(5)
        )
        // A message comes, stays behind the panel and is taken back there.
        let message = card("Message")
        // Shown.
        fixture.island.showPopup(message)
        // Read somewhere else.
        fixture.island.dismissPopup(id: message.id)
        // The question isn't next yet.
        #expect(fixture.island.popup == nil)
        // The panel closes.
        fixture.island.send(.close)
        // Now it is.
        #expect(fixture.island.popup?.title == "Question")
        // Answered.
        fixture.island.dismissPopup()
        // The panel again.
        fixture.island.send(.toggle)
        // Another question comes while it's open.
        fixture.island.showPopup(card("Another", waitsItsTurn: true))
        // Not behind it.
        #expect(fixture.island.popup == nil)
        // The shortcut closes it.
        fixture.island.send(.toggle)
        // There it is.
        #expect(fixture.island.popup?.title == "Another")
    }

    /// The panel can be opened for a moment over a video. A card waits for the end of the video, not of the panel.
    @Test func patientCardsWaitThroughAShortLook() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A video fills the screen.
        fixture.island.setHideReasons([.fullScreen])
        // Something that needs an answer.
        fixture.island.showPopup(card("Question", waitsItsTurn: true))
        // The shortcut shows the panel anyway.
        fixture.island.send(.toggle)
        // Without it.
        #expect(fixture.island.state == .open && fixture.island.popup == nil)
        // And away.
        fixture.island.send(.toggle)
        // Hidden again, with nothing on it.
        #expect(fixture.island.state == .hidden && fixture.island.popup == nil)
        // The video ends.
        fixture.island.setHideReasons([])
        // There it is.
        #expect(fixture.island.popup?.title == "Question")
    }

    /// A card that comes while the panel is open has its whole time once the panel closes, and leaves by itself.
    /// - Parameter pointerInside: Whether the pointer was on the panel when it came, or the shortcut opened it.
    @Test(arguments: [true, false])
    func cardsComeOutFromBehindThePanel(pointerInside: Bool) throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The pointer, on the island or elsewhere.
        fixture.island.pointerMoved(inside: pointerInside)
        // The panel.
        fixture.island.send(.toggle)
        // A message comes.
        fixture.island.showPopup(card("Message"))
        // Another one.
        fixture.island.showPopup(card("Another"))
        // Nobody sees them, so no time runs.
        #expect(fixture.island.state == .open && !fixture.scheduler.pendingDelays.contains(5))
        // The pointer leaves, if it was there.
        fixture.island.pointerMoved(inside: false)
        // Still nothing.
        #expect(!fixture.scheduler.pendingDelays.contains(5))
        // The panel closes a moment later.
        fixture.island.send(.exitDelayElapsed)
        // The message can be seen, for its whole time.
        #expect(fixture.island.presentation == .popup && fixture.island.popup?.title == "Message")
        // Counting down.
        #expect(fixture.scheduler.pendingDelays == [5])
        // Its time is up.
        fixture.scheduler.fire(5)
        // The other one's turn, for its whole time too.
        #expect(fixture.island.popup?.title == "Another" && fixture.scheduler.pendingDelays == [5])
        // Over.
        fixture.scheduler.fire(5)
        // The resting island.
        #expect(fixture.island.presentation == .closed && fixture.scheduler.pendingDelays.isEmpty)
    }

    /// After a long time behind the panel, a conversation has one card and only the newest others come out.
    @Test func onlySomeCardsComeOutFromBehindThePanel() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The panel.
        fixture.island.send(.toggle)
        // A message.
        fixture.island.showPopup(card("Old message", group: "conversation"))
        // Another one from the same person.
        fixture.island.showPopup(card("New message", group: "conversation"))
        // Many more cards, more than can wait.
        for number in 1...8 { fixture.island.showPopup(card("Card \(number)")) }
        // The panel closes.
        fixture.island.send(.close)
        // What came up, in this order.
        var titles: [String] = []
        // One after another.
        while let popup = fixture.island.popup, titles.count < 20 {
            // Noted.
            titles.append(popup.title)
            // Its time is up.
            fixture.scheduler.fire(5)
        }
        // The first card, as it was in the end, and the five newest.
        #expect(titles == ["New message", "Card 4", "Card 5", "Card 6", "Card 7", "Card 8"])
    }

    /// A card the panel opens over is back when the panel closes, whether it was being read or counting down.
    /// - Parameter isRead: Whether the pointer was on the card.
    @Test(arguments: [true, false])
    func cardsOutlastThePanelOverThem(isRead: Bool) throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A message.
        fixture.island.showPopup(card("Message"))
        // Read, or not.
        fixture.island.pointerMoved(inside: isRead)
        // The shortcut opens the panel over it.
        fixture.island.send(.toggle)
        // Its time doesn't run there.
        #expect(fixture.island.state == .open && !fixture.scheduler.pendingDelays.contains(5))
        // The pointer leaves, if it was there.
        fixture.island.pointerMoved(inside: false)
        // The panel closes.
        fixture.island.send(.exitDelayElapsed)
        // The message is back, for its whole time.
        #expect(fixture.island.presentation == .popup && fixture.scheduler.pendingDelays == [5])
        // Its time is up.
        fixture.scheduler.fire(5)
        // The resting island.
        #expect(fixture.island.presentation == .closed)
    }

    /// A card that comes out right under the pointer is held as usual, and counts down when the pointer leaves.
    @Test func pointerHoldsACardFromBehindThePanel() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The pointer.
        fixture.island.pointerMoved(inside: true)
        // The panel.
        fixture.island.send(.toggle)
        // A message comes.
        fixture.island.showPopup(card("Message"))
        // Esc, with the pointer still there.
        fixture.island.send(.escape)
        // It's up and being read.
        #expect(fixture.island.presentation == .popup && fixture.scheduler.pendingDelays.isEmpty)
        // The pointer leaves.
        fixture.island.pointerMoved(inside: false)
        // Counting down.
        #expect(fixture.scheduler.pendingDelays == [5])
    }

    /// A volume key while the panel is open is over by the time the panel closes, and a card it covers there isn't.
    @Test func plainPopupsAreNotLateAfterThePanel() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The panel, with the pointer elsewhere.
        fixture.island.send(.toggle)
        // A volume key.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // Its time runs, seen or not.
        fixture.scheduler.fire(2)
        // The panel closes.
        fixture.island.send(.close)
        // No bar.
        #expect(fixture.island.presentation == .closed && fixture.scheduler.pendingDelays.isEmpty)
        // The panel again.
        fixture.island.send(.toggle)
        // A message comes.
        fixture.island.showPopup(card("Message"))
        // A volume key covers it.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // Released.
        fixture.scheduler.fire(2)
        // The message is there again, but its time doesn't run yet.
        #expect(fixture.island.popup?.title == "Message" && !fixture.scheduler.pendingDelays.contains(5))
        // The panel closes.
        fixture.island.send(.close)
        // Now it does.
        #expect(fixture.island.presentation == .popup && fixture.scheduler.pendingDelays == [5])
    }

    /// A card that nobody has seen yet isn't lost when a song's title covers it behind the panel and another one comes.
    /// Both come out, the older one first.
    /// - Parameter isClosed: Whether the panel closes before the other one comes, with the title still up, or later.
    @Test(arguments: [true, false])
    func coveredCardsComeOutFromBehindThePanel(isClosed: Bool) throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The panel, with the pointer elsewhere.
        fixture.island.send(.toggle)
        // A notification comes.
        fixture.island.showPopup(card("Older"))
        // A song's title covers it there.
        fixture.island.showPopup(songTitle)
        // The panel closes.
        if isClosed { fixture.island.send(.close) }
        // Another notification.
        fixture.island.showPopup(card("Newer"))
        // The title goes.
        fixture.scheduler.fire(3)
        // The panel closes now.
        if !isClosed { fixture.island.send(.close) }
        // The older one can be seen, for its whole time.
        #expect(fixture.island.presentation == .popup && fixture.island.popup?.title == "Older")
        // Counting down.
        #expect(fixture.scheduler.pendingDelays == [5])
        // Its time is up.
        fixture.scheduler.fire(5)
        // The newer one's turn.
        #expect(fixture.island.popup?.title == "Newer" && fixture.scheduler.pendingDelays == [5])
        // Its time is up.
        fixture.scheduler.fire(5)
        // Each came once.
        #expect(fixture.island.presentation == .closed)
    }

    /// A card from behind the panel waits for the island when that goes straight into hiding.
    /// - Parameter isRevealed: Whether the island was hidden before, and only shown for a moment by the shortcut.
    @Test(arguments: [true, false])
    func cardsFromBehindThePanelWaitForTheIsland(isRevealed: Bool) throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A video fills the screen already.
        if isRevealed { fixture.island.setHideReasons([.fullScreen]) }
        // The shortcut shows the panel.
        fixture.island.send(.toggle)
        // A message comes.
        fixture.island.showPopup(card("Message"))
        // The panel closes, or a video starts while it's open.
        if isRevealed { fixture.island.send(.toggle) } else { fixture.island.setHideReasons([.fullScreen]) }
        // Hidden, and no time runs.
        #expect(fixture.island.presentation == .hidden && fixture.scheduler.pendingDelays.isEmpty)
        // The video ends.
        fixture.island.setHideReasons([])
        // There it is, for its whole time.
        #expect(fixture.island.presentation == .popup && fixture.scheduler.pendingDelays == [5])
    }

    /// A card behind the panel isn't used up on the lock screen, and is there after the unlock.
    @Test func cardsFromBehindThePanelWaitForTheUnlock() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The panel.
        fixture.island.send(.toggle)
        // A message comes.
        fixture.island.showPopup(card("Message"))
        // The Mac is locked.
        fixture.island.setLocked(true)
        // Nothing to be seen, and no time runs.
        #expect(fixture.island.presentation == .closed && fixture.scheduler.pendingDelays.isEmpty)
        // Unlocked.
        fixture.island.setLocked(false)
        // There it is, for its whole time.
        #expect(fixture.island.popup?.title == "Message" && fixture.scheduler.pendingDelays == [5])
    }

    /// Closing the panel gives the keyboard back, also when a message with a text field comes out from behind it.
    @Test func cardsFromBehindThePanelDontKeepTheKeyboard() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // The panel.
        fixture.island.send(.toggle)
        // Its search field may have the keyboard.
        #expect(fixture.island.keepsKeyboard)
        // A message with a field comes.
        fixture.island.showPopup(card("Message", takesTyping: true))
        // Esc.
        fixture.island.send(.escape)
        // The message's field may take the keyboard, but nobody clicked it, so the front app gets it back.
        #expect(fixture.island.allowsTyping && !fixture.island.keepsKeyboard)
        // Clicked.
        fixture.island.setTypingInCard(true)
        // Now the card has it.
        #expect(fixture.island.keepsKeyboard)
        // Answered.
        fixture.island.dismissPopup()
        // Given back.
        #expect(!fixture.island.keepsKeyboard)
    }

    /// A card under the ID of the one that's up is the same card: whoever types in it goes on. Another one of its group
    /// takes its place with a field of its own, so nobody types any more and it counts down.
    @Test func theSameCardKeepsTheKeyboard() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A message with a text field.
        let first = card("One", takesTyping: true, group: "conversation")
        // Shown.
        fixture.island.showPopup(first)
        // Clicked.
        fixture.island.setTypingInCard(true)
        // The next message, in the same card.
        fixture.island.showPopup(card("Two", takesTyping: true, group: "conversation", id: first.id))
        // It shows, and the keyboard stays.
        #expect(fixture.island.popup?.title == "Two" && fixture.island.keepsKeyboard)
        // Nothing counts down.
        #expect(fixture.scheduler.pendingDelays.isEmpty)
        // One with a card of its own.
        fixture.island.showPopup(card("Three", takesTyping: true, group: "conversation"))
        // It shows, and the front app gets the keyboard back.
        #expect(fixture.island.popup?.title == "Three" && !fixture.island.keepsKeyboard)
        // Its time runs.
        #expect(fixture.scheduler.pendingDelays == [5])
        // It's up.
        fixture.scheduler.fire(5)
        // Gone.
        #expect(fixture.island.presentation == .closed)
    }

    /// A newer card takes the older one's place where that waits or is covered, so nothing old comes after it.
    @Test func newerCardsTakeTheOldersPlace() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Something that's being read.
        fixture.island.showPopup(card("Read"))
        // By the pointer.
        fixture.island.pointerMoved(inside: true)
        // A message waits.
        fixture.island.showPopup(card("One", group: "conversation"))
        // Something else waits.
        fixture.island.showPopup(card("Other"))
        // The next message waits, in place of the first.
        fixture.island.showPopup(card("Two", group: "conversation"))
        // What came up, in this order.
        var titles: [String] = []
        // One after another.
        while let popup = fixture.island.popup, titles.count < 20 {
            // Noted.
            titles.append(popup.title)
            // Pushed away.
            fixture.island.handleSwipe(.up, inHeader: false)
        }
        // One of each.
        #expect(titles == ["Read", "Other", "Two"])
        // The pointer leaves.
        fixture.island.pointerMoved(inside: false)
        // A message.
        fixture.island.showPopup(card("One", group: "conversation"))
        // A volume key covers it.
        fixture.island.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // The next message comes.
        fixture.island.showPopup(card("Two", group: "conversation"))
        // Shown, for its whole time.
        #expect(fixture.island.popup?.title == "Two" && fixture.scheduler.pendingDelays == [5])
        // It's up.
        fixture.scheduler.fire(5)
        // The older one doesn't come back.
        #expect(fixture.island.presentation == .closed)
    }

    /// On the island's real view the same card keeps its text field, with the text, the cursor and the keyboard.
    @Test func theSameCardKeepsItsField() async throws {
        // A closed island.
        let fixture = try IslandFixture()
        // What it needs to be drawn.
        let services = IslandServices(
            settings: fixture.settings, motion: MotionSystem(readSystemReduceMotion: { false }), tabs: TabRegistry(),
            buttons: HeaderButtonRegistry(), status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // A window that's never shown.
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 600, height: 300), styleMask: .borderless, backing: .buffered,
            defer: true)
        // The test's to release.
        window.isReleasedWhenClosed = false
        // Closed at the end.
        defer { window.close() }
        // The island.
        let view = NSHostingView(rootView: IslandRootView(island: fixture.island, services: services))
        // In it.
        window.contentView = view
        /// A card with a text field.
        /// - Parameters:
        ///   - title: Its text.
        ///   - id: Its identity.
        func reply(_ title: String, id: UUID) -> IslandPopup {
            // 5 s on screen.
            IslandPopup(
                systemImage: "message", title: title, duration: 5, group: "conversation",
                card: IslandPopupCard(size: CGSize(width: 440, height: 90), takesTyping: true) {
                    // The message and the answer.
                    TypedCard(title: title)
                }, id: id)
        }
        /// The text field that's drawn, once there is one.
        func field(in view: NSView) -> NSTextField? {
            // This one, or the first one in it.
            view as? NSTextField ?? view.subviews.lazy.compactMap { field(in: $0) }.first
        }
        /// Draws the island, and what follows from it.
        func draw() async throws {
            // A few times.
            for _ in 0..<5 {
                // Now.
                view.layoutSubtreeIfNeeded()
                // And what SwiftUI does a moment later.
                try await Task.sleep(for: .milliseconds(20))
            }
        }
        // The card.
        let id = UUID()
        // Shown.
        fixture.island.showPopup(reply("One", id: id))
        // Drawn.
        try await draw()
        // Its field.
        let first = try #require(field(in: view))
        // Clicked.
        #expect(window.makeFirstResponder(first))
        // The island knows.
        fixture.island.setTypingInCard(true)
        // What takes the keys.
        let editor = try #require(window.firstResponder as? NSTextView)
        // Something typed.
        editor.insertText("On my way", replacementRange: NSRange(location: NSNotFound, length: 0))
        // The cursor goes back a word.
        editor.setSelectedRange(NSRange(location: 6, length: 0))
        // The next message in the same card.
        fixture.island.showPopup(reply("Two", id: id))
        // Drawn.
        try await draw()
        // The same field, with the keyboard.
        #expect(field(in: view) === first && window.firstResponder === editor)
        // The text and the cursor.
        #expect(editor.string == "On my way" && editor.selectedRange() == NSRange(location: 6, length: 0))
        // A card of its own.
        fixture.island.showPopup(reply("Three", id: UUID()))
        // Drawn.
        try await draw()
        // Another field, and it's empty.
        #expect(field(in: view) !== first && field(in: view)?.stringValue == "")
        // Nobody types in it.
        #expect(!(window.firstResponder is NSTextView) && !fixture.island.isTypingInCard)
    }

    /// An activity with buttons gets the clicks, and hovering doesn't open the panel over it.
    @Test func activityButtonsTakeClicks() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // A call.
        fixture.island.closedTakesClicks = { true }
        // The pointer comes.
        fixture.island.pointerMoved(inside: true)
        // Not even a peek.
        #expect(fixture.island.state == .closed)
        // A click.
        #expect(!fixture.island.handleClick(count: 1))
        // Not opened.
        #expect(fixture.island.state == .closed)
        // The shortcut still opens it.
        fixture.island.send(.toggle)
        // Open.
        #expect(fixture.island.state == .open)
    }

    /// A hold keeps popups off the island until it's removed with its feature, and forgets one that's taken down.
    @Test func holdKeepsPopups() async throws {
        // The center.
        let activities = ActivityCenter()
        // What reaches the displays.
        var shown: [String] = []
        // Recorded.
        activities.popupHandler = { shown.append($0.title) }
        // A feature's services.
        let context = FeatureContext(
            featureID: "test", settings: SettingsStore(defaults: try makeTestDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: activities)
        // What waits.
        var kept: [IslandPopup] = []
        // Only answers get through.
        context.holdPopups(
            PopupHold(
                holds: { $0 == .notice }, keep: { kept.append($0) }, drop: { id in kept.removeAll { $0.id == id } }))
        // Known beforehand.
        #expect(context.holdsPopups(.notice) && !context.holdsPopups(.response))
        // News.
        let sale = IslandPopup(systemImage: "cart", title: "Sale", importance: .notice)
        // Posted.
        context.showPopup(sale)
        // An answer.
        context.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // Just that.
        #expect(shown == ["Volume"] && kept.map(\.title) == ["Sale"])
        // No longer news.
        context.dismissPopup(id: sale.id)
        // Forgotten.
        #expect(kept.isEmpty)
        // The feature stops.
        context.resources.releaseAll()
        // Nothing waits any more.
        #expect(!context.holdsPopups(.notice))
        // News again.
        context.showPopup(IslandPopup(systemImage: "cart", title: "Sale", importance: .notice))
        // Through.
        #expect(shown == ["Volume", "Sale"])
    }

    /// The Focus state follows the database while someone asks, and is unknown afterwards.
    @Test func focusIsFollowedWhileAsked() async throws {
        // A made-up database folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Made.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The file that says what's on.
        let file = folder.appendingPathComponent(FocusDatabase.assertionsFile)
        // Nothing is.
        try Data(#"{"data":[{}]}"#.utf8).write(to: file)
        // A state of our own.
        let focus = SystemFocus()
        // What followers hear.
        var heard: [Bool?] = []
        // Follow it.
        let subscription = focus.follow(directory: folder) { heard.append($0) }
        // Read at once.
        #expect(focus.isOn == false)
        // A Focus comes on.
        try Data(
            #"{"data":[{"storeAssertionRecords":[{"assertionDetails":{"assertionDetailsModeIdentifier":"a"}}]}]}"#.utf8
        ).write(to: file)
        // Read it, as the watcher does once the files settle.
        focus.reload()
        // On.
        #expect(focus.isOn == true && heard == [true])
        // A feature that read it itself stops; someone still follows.
        focus.clearUnlessFollowed()
        // Still known.
        #expect(focus.isOn == true)
        // Nobody asks any more.
        subscription.cancel()
        // Unknown.
        #expect(focus.isOn == nil)
    }
}
