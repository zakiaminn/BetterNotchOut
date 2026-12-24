// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the card types.
import NotchKit
// SwiftUI provides Text for the test cards.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Home

/// The Home grid's saved layout and packing (HOME-01).
@MainActor
@Suite("Home grid")
struct HomeTests {
    /// A card for the tests.
    /// - Parameters:
    ///   - id: Its key.
    ///   - order: Its default position.
    ///   - span: Its default size.
    ///   - showsByDefault: Whether it's on Home until removed.
    func card(
        _ id: String, order: Int = 100, span: HomeCardSpan = .small, showsByDefault: Bool = true
    ) -> HomeCard {
        // Text content; the tests never render it.
        HomeCard(
            id: id, title: id, systemImage: "square", order: order, showsByDefault: showsByDefault,
            defaultSpan: span, minimumSpan: .small, maximumSpan: .large
        ) { _ in Text(id) }
    }

    /// Cards pack in reading order and wrap to the next row when they don't fit.
    @Test func packsInReadingOrder() {
        // a(2×1) b(1×1) c(2×1) d(1×2) on 3 columns.
        let placements = HomeGrid.pack(
            [(id: "a", span: .wide), (id: "b", span: .small), (id: "c", span: .wide), (id: "d", span: .tall)],
            columns: 3)
        // a fills columns 0–1 of row 0, b column 2.
        #expect(placements[0] == HomeGridPlacement(id: "a", column: 0, row: 0, span: .wide))
        // b sits beside it.
        #expect(placements[1] == HomeGridPlacement(id: "b", column: 2, row: 0, span: .small))
        // c wraps to row 1.
        #expect(placements[2] == HomeGridPlacement(id: "c", column: 0, row: 1, span: .wide))
        // d takes column 2 of rows 1–2.
        #expect(placements[3] == HomeGridPlacement(id: "d", column: 2, row: 1, span: .tall))
        // Three rows in all.
        #expect(HomeGrid.rowCount(placements) == 3)
    }

    /// Later small cards don't back-fill holes left before earlier cards, so the grid keeps the
    /// user's order; cards wider than the grid shrink to fit.
    @Test func keepsOrderAndShrinksWideCards() {
        // b can't fit beside a in 2 columns, so it wraps; c must not jump back beside a.
        let placements = HomeGrid.pack(
            [(id: "a", span: .small), (id: "b", span: .wide), (id: "c", span: .small)], columns: 2)
        // a at the top left.
        #expect(placements[0].column == 0 && placements[0].row == 0)
        // b on row 1.
        #expect(placements[1].row == 1)
        // c after b, not in the hole beside a.
        #expect(placements[2].row == 2)
        // A 4-wide card in a 2-column grid becomes 2 wide.
        let wide = HomeGrid.pack([(id: "x", span: HomeCardSpan(columns: 4, rows: 1))], columns: 2)
        // Shrunk.
        #expect(wide[0].span.columns == 2)
    }

    /// Automatic columns fit as many minimum-width columns as the width allows; fixed uses the count.
    @Test func columnCounts() {
        // 4 × 120 + 3 × 8 = 504 fits in 520.
        #expect(HomeGrid.columns(mode: .automatic, fixedCount: 2, width: 520, minimumCellWidth: 120) == 4)
        // Very narrow still has one column.
        #expect(HomeGrid.columns(mode: .automatic, fixedCount: 2, width: 40, minimumCellWidth: 120) == 1)
        // Fixed mode ignores the width.
        #expect(HomeGrid.columns(mode: .fixed, fixedCount: 3, width: 1000, minimumCellWidth: 120) == 3)
        // Fixed counts stay in range.
        #expect(HomeGrid.columns(mode: .fixed, fixedCount: 99, width: 1000, minimumCellWidth: 120) == 8)
    }

    /// A card goes to any place among the others, and the order survives a save and reload.
    @Test func movesAndPersists() {
        // Three registered cards.
        let cards = [card("a", order: 1), card("b", order: 2), card("c", order: 3)]
        // A fresh layout.
        var layout = HomeLayout()
        // Default order.
        #expect(layout.visibleCards(cards).map(\.id) == ["a", "b", "c"])
        // Put a after both others.
        layout.place("a", at: 2, cards: cards)
        // New order.
        #expect(layout.visibleCards(cards).map(\.id) == ["b", "c", "a"])
        // Put a before both others.
        layout.place("a", at: 0, cards: cards)
        // New order.
        #expect(layout.visibleCards(cards).map(\.id) == ["a", "b", "c"])
        // Save and reload.
        let reloaded = HomeLayout.decode(layout.encoded)
        // Identical.
        #expect(reloaded == layout)
    }

    /// A card whose feature is off keeps its place for when it comes back; newcomers go last.
    @Test func absentCardsKeepTheirPlace() {
        // b's feature is on at first.
        let all = [card("a", order: 1), card("b", order: 2), card("c", order: 3)]
        // A layout with b first.
        var layout = HomeLayout()
        // Move b before a.
        layout.place("b", at: 0, cards: all)
        // b's feature turns off.
        let withoutB = [card("a", order: 1), card("c", order: 3)]
        // b is simply missing.
        #expect(layout.visibleCards(withoutB).map(\.id) == ["a", "c"])
        // A new card registers.
        let withNew = all + [card("d", order: 0)]
        // b is first again and the newcomer comes last despite its low default order.
        #expect(layout.visibleCards(withNew).map(\.id) == ["b", "a", "c", "d"])
    }

    /// Moving past a card that isn't on Home keeps that card's place, and placing a card where it
    /// already is saves nothing.
    @Test func placesAroundHiddenCards() {
        // b isn't on Home.
        let cards = [card("a", order: 1), card("b", order: 2, showsByDefault: false), card("c", order: 3)]
        // A fresh layout.
        var layout = HomeLayout()
        // a is already first.
        layout.place("a", at: 0, cards: cards)
        // Nothing was saved.
        #expect(layout.order.isEmpty)
        // Put a after c, the only other card shown.
        layout.place("a", at: 1, cards: cards)
        // b keeps its place before c.
        #expect(layout.order == ["b", "c", "a"])
        // A card that isn't on Home can't be placed.
        layout.place("b", at: 0, cards: cards)
        // Unchanged.
        #expect(layout.order == ["b", "c", "a"])
    }

    /// Four columns of 125.5 × 64 points, like Home on a notched MacBook.
    nonisolated private var dragMetrics: HomeGridMetrics {
        // Fixed columns, so the width alone decides the sizes.
        HomeGridMetrics(width: 526, mode: .fixed, fixedCount: 4, minimumCellWidth: 120, rowHeight: 64)
    }

    /// In a language that's read from the right, the first column is on the right, but the pointer is still told
    /// from the left.
    @Test func dragsAreMirrored() {
        // The middle of the first column, and of the last.
        let first = dragMetrics.frame(of: HomeGridPlacement(id: "", column: 0, row: 0, span: .small))
        // On the other side.
        let last = dragMetrics.frame(of: HomeGridPlacement(id: "", column: 3, row: 0, span: .small))
        // The pointer on the right.
        let pointer = CGPoint(x: last.midX, y: last.midY)
        // In English that's the last column.
        #expect(dragMetrics.gridPoint(pointer, .leftToRight) == pointer)
        // In Arabic it's the first.
        #expect(abs(dragMetrics.gridPoint(pointer, .rightToLeft).x - first.midX) < 0.001)
    }

    /// A dragged card takes the place whose slot is nearest to where it's held.
    @Test func dragFindsNearestPlace() {
        // Three wide cards: a and b on the first row, c below a.
        let a = (id: "a", span: HomeCardSpan.wide)
        // The cards a moves among.
        let others = [(id: "b", span: HomeCardSpan.wide), (id: "c", span: HomeCardSpan.wide)]
        // The place a gets when its middle is held over a slot.
        func place(column: Int, row: Int) -> Int {
            // That slot's frame.
            let slot = dragMetrics.frame(of: HomeGridPlacement(id: "", column: column, row: row, span: .wide))
            // Starting from first place.
            return HomeGrid.dropIndex(
                of: a, at: CGPoint(x: slot.midX, y: slot.midY), among: others, current: 0, metrics: dragMetrics)
        }
        // Over its own slot it stays.
        #expect(place(column: 0, row: 0) == 0)
        // Over b: second.
        #expect(place(column: 2, row: 0) == 1)
        // Over c: last.
        #expect(place(column: 0, row: 1) == 2)
        // No order fills the empty slot beside c, so the slot right above it is the nearest.
        #expect(place(column: 2, row: 1) == 1)
        // Alone on Home there's one place.
        #expect(HomeGrid.dropIndex(of: a, at: .zero, among: [], current: 0, metrics: dragMetrics) == 0)
    }

    /// Holding a card right between two places, with a wobbling hand, leaves the others alone.
    @Test func wobbleBetweenPlacesChangesNothing() {
        // Two wide cards side by side.
        let a = (id: "a", span: HomeCardSpan.wide)
        // The one it could trade places with.
        let others = [(id: "b", span: HomeCardSpan.wide)]
        // Halfway between the two slots' middles.
        let middle = CGPoint(x: 263, y: 32)
        // From either place.
        for start in [0, 1] {
            // Its place so far.
            var place = start
            // A hand moving two points to each side.
            for offset in [-2.0, 2, -2, 2, -2, 2] {
                // Its place there.
                place = HomeGrid.dropIndex(
                    of: a, at: CGPoint(x: middle.x + offset, y: middle.y), among: others, current: place,
                    metrics: dragMetrics)
                // It never moved.
                #expect(place == start)
            }
        }
    }

    /// Straight drags never make the cards swap back and forth, whatever their sizes.
    /// Off the main actor, so the arithmetic doesn't hold up other suites' timing tests.
    @Test nonisolated func dragNeverFlickers() {
        // Equal cards, then mixed sizes, which used to swap hundreds of times in one drag.
        let sets: [[HomeCardSpan]] = [
            [.wide, .wide, .wide, .wide], [.large, .wide, .wide, .wide], [.wide, .large, .small, .tall],
        ]
        // The most order changes, and changes straight back, seen in one drag.
        var mostChanges = 0
        // Undone changes.
        var mostUndone = 0
        // Every set.
        for spans in sets {
            // Named by position.
            let items = spans.enumerated().map { (id: "\($0.offset)", span: $0.element) }
            // Every card as the dragged one.
            for (start, item) in items.enumerated() {
                // The ones it moves among.
                let others = items.filter { $0.id != item.id }
                // Where it starts.
                let from = dragMetrics.frame(of: HomeGrid.pack(items, columns: 4)[start])
                // Ends near the left and right edges.
                for x in [70.0, 455] {
                    // Near the top, and below the last card.
                    for y in [30.0, 250] {
                        // The places it took.
                        var places = [start]
                        // How often it went straight back.
                        var undone = 0
                        // A slow, straight drag.
                        for step in 0...80 {
                            // How far along.
                            let progress = Double(step) / 80
                            // One point either way, like a hand.
                            let wobble = step.isMultiple(of: 2) ? 1.0 : -1.0
                            // Where the card's middle is.
                            let center = CGPoint(
                                x: from.midX + (x - from.midX) * progress + wobble,
                                y: from.midY + (y - from.midY) * progress + wobble)
                            // Its place there.
                            let place = HomeGrid.dropIndex(
                                of: item, at: center, among: others, current: places[places.count - 1],
                                metrics: dragMetrics)
                            // Unchanged.
                            if place == places[places.count - 1] { continue }
                            // Straight back to the place before.
                            if places.count > 1, places[places.count - 2] == place { undone += 1 }
                            // Remember it.
                            places.append(place)
                        }
                        // Keep the worst drag.
                        mostChanges = max(mostChanges, places.count - 1)
                        // And the most undone changes.
                        mostUndone = max(mostUndone, undone)
                    }
                }
            }
        }
        // Never straight back.
        #expect(mostUndone == 0)
        // At most one change per other card.
        #expect(mostChanges <= 3)
    }

    /// Sizes are saved within limits and the default size stores nothing.
    @Test func resizes() {
        // A card that starts small.
        let small = card("a")
        // A fresh layout.
        var layout = HomeLayout()
        // Make it large.
        layout.resize(small, to: .large)
        // Saved.
        #expect(layout.span(of: small, columns: 4) == .large)
        // Limited by the grid's columns.
        #expect(layout.span(of: small, columns: 1) == HomeCardSpan(columns: 1, rows: 2))
        // Too big is cut to the card's maximum.
        layout.resize(small, to: HomeCardSpan(columns: 9, rows: 9))
        // The maximum.
        #expect(layout.span(of: small, columns: 4) == .large)
        // Back to the default removes the entry.
        layout.resize(small, to: .small)
        // Nothing stored.
        #expect(layout.spans.isEmpty)
    }

    /// Default cards can be removed and non-default ones added; only exceptions are stored.
    @Test func showsAndHides() {
        // One default card and one opt-in card.
        let cards = [card("default"), card("extra", showsByDefault: false)]
        // A fresh layout.
        var layout = HomeLayout()
        // Only the default shows.
        #expect(layout.visibleCards(cards).map(\.id) == ["default"])
        // Add the extra card and remove the default.
        layout.setShown(cards[1], true)
        // Remove the default.
        layout.setShown(cards[0], false)
        // Swapped.
        #expect(layout.visibleCards(cards).map(\.id) == ["extra"])
        // Turning the default back on clears its exception.
        layout.setShown(cards[0], true)
        // No exceptions left for it.
        #expect(layout.removed.isEmpty)
    }

    /// Damaged saved text reads as a fresh layout instead of failing.
    @Test func damagedLayoutIsFresh() {
        // Not JSON.
        #expect(HomeLayout.decode("{nope") == HomeLayout())
        // Empty.
        #expect(HomeLayout.decode("") == HomeLayout())
    }

    /// Grid metrics put cells and gaps where the packing says, and find the cell under a point.
    @Test func metrics() {
        // 3 columns in 376 points: (376 − 16) / 3 = 120 wide.
        let metrics = HomeGridMetrics(
            width: 376, mode: .fixed, fixedCount: 3, minimumCellWidth: 100, rowHeight: 60)
        // Each column is 120 wide.
        #expect(metrics.cellWidth == 120)
        // A 2×2 card at column 1, row 1.
        let frame = metrics.frame(of: HomeGridPlacement(id: "x", column: 1, row: 1, span: .large))
        // x = 128, y = 68, width = 248, height = 128.
        #expect(frame == CGRect(x: 128, y: 68, width: 248, height: 128))
        // Two rows are 128 tall.
        #expect(metrics.height(rows: 2) == 128)
    }
}
