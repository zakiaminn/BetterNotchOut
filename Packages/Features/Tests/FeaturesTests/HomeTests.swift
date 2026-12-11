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
        // The cell at column 2, row 2 belongs to d.
        #expect(HomeGrid.card(atColumn: 2, row: 2, in: placements) == "d")
        // Column 0, row 2 is empty.
        #expect(HomeGrid.card(atColumn: 0, row: 2, in: placements) == nil)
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

    /// Dragging a card onto another moves it after (forward) or before (backward) the target, and
    /// the order survives a save and reload.
    @Test func movesAndPersists() {
        // Three registered cards.
        let cards = [card("a", order: 1), card("b", order: 2), card("c", order: 3)]
        // A fresh layout.
        var layout = HomeLayout()
        // Default order.
        #expect(layout.visibleCards(cards).map(\.id) == ["a", "b", "c"])
        // Drag a onto c: forward, so after c.
        layout.move("a", onto: "c", cards: cards)
        // New order.
        #expect(layout.visibleCards(cards).map(\.id) == ["b", "c", "a"])
        // Drag a onto b: backward, so before b.
        layout.move("a", onto: "b", cards: cards)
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
        layout.move("b", onto: "a", cards: all)
        // b's feature turns off.
        let withoutB = [card("a", order: 1), card("c", order: 3)]
        // b is simply missing.
        #expect(layout.visibleCards(withoutB).map(\.id) == ["a", "c"])
        // A new card registers.
        let withNew = all + [card("d", order: 0)]
        // b is first again and the newcomer comes last despite its low default order.
        #expect(layout.visibleCards(withNew).map(\.id) == ["b", "a", "c", "d"])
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
        // A point inside column 2, row 0.
        #expect(metrics.cell(at: CGPoint(x: 260, y: 10)) == (column: 2, row: 0))
        // Two rows are 128 tall.
        #expect(metrics.height(rows: 2) == 128)
    }
}
