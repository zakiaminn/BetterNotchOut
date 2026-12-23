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
    private func card(_ title: String = "Card", expandsOnHover: Bool = false, takesTyping: Bool = false)
        -> IslandPopup
    {
        // 5 s on screen, 90 points below the notch row.
        IslandPopup(
            systemImage: "bell", title: title, duration: 5,
            card: IslandPopupCard(
                size: CGSize(width: 440, height: 90), expandsOnHover: expandsOnHover, takesTyping: takesTyping
            ) { Text(verbatim: title) })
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
