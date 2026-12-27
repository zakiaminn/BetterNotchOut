// CoreGraphics provides CGSize.
import CoreGraphics
// Foundation provides files and UUID.
import Foundation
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
    private func card(
        _ title: String = "Card", expandsOnHover: Bool = false, takesTyping: Bool = false, waitsItsTurn: Bool = false,
        group: String? = nil
    ) -> IslandPopup {
        // 5 s on screen, 90 points below the notch row.
        IslandPopup(
            systemImage: "bell", title: title, duration: 5, group: group,
            card: IslandPopupCard(
                size: CGSize(width: 440, height: 90), expandsOnHover: expandsOnHover, takesTyping: takesTyping
            ) { Text(verbatim: title) }, waitsItsTurn: waitsItsTurn)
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

    /// A filter keeps popups off the island until it's removed with its feature.
    @Test func filterHoldsPopups() async throws {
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
        // Only answers get through.
        context.filterPopups { $0.importance != .notice }
        // News.
        context.showPopup(IslandPopup(systemImage: "cart", title: "Sale", importance: .notice))
        // An answer.
        context.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // Just that.
        #expect(shown == ["Volume"])
        // The feature stops.
        context.resources.releaseAll()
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
