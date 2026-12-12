// Foundation provides JSON coding.
import Foundation
// NotchKit provides the card types.
import NotchKit

/// Where the user put each Home card, how big they made it, and which cards they added or removed
/// (HOME-01). Saved as JSON in one setting, so dragging and resizing survive restarts.
struct HomeLayout: Codable, Equatable, Sendable {
    /// Card IDs in the user's order. Cards whose feature is off keep their place here.
    var order: [String] = []
    /// Sizes the user chose, by card ID.
    var spans: [String: HomeCardSpan] = [:]
    /// Cards that aren't on Home by default but the user added.
    var added: [String] = []
    /// Cards that are on Home by default but the user removed.
    var removed: [String] = []

    /// Reads a saved layout; anything unreadable is a fresh layout.
    /// - Parameter text: The saved JSON.
    static func decode(_ text: String) -> HomeLayout {
        // Nothing saved yet.
        guard !text.isEmpty else { return HomeLayout() }
        // Decode, falling back to a fresh layout for damaged data.
        return (try? JSONDecoder().decode(HomeLayout.self, from: Data(text.utf8))) ?? HomeLayout()
    }

    /// The layout as JSON for the setting.
    var encoded: String {
        // Sorted keys keep the saved text stable, so unchanged layouts don't rewrite the setting.
        let encoder = JSONEncoder()
        // Stable key order.
        encoder.outputFormatting = [.sortedKeys]
        // Encoding plain strings and integers can't fail; empty text is the safe fallback.
        guard let data = try? encoder.encode(self) else { return "" }
        // UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }

    /// Whether a card shows on Home.
    /// - Parameter card: The card.
    func isShown(_ card: HomeCard) -> Bool {
        // Default cards show until removed; the others only once added.
        card.showsByDefault ? !removed.contains(card.id) : added.contains(card.id)
    }

    /// Adds a card to Home or removes it.
    /// - Parameters:
    ///   - card: The card.
    ///   - shown: Whether it should show.
    mutating func setShown(_ card: HomeCard, _ shown: Bool) {
        // Forget any earlier choice about it.
        added.removeAll { $0 == card.id }
        // In both lists.
        removed.removeAll { $0 == card.id }
        // Record only choices that differ from the card's default.
        if shown != card.showsByDefault {
            // Remember the exception.
            if shown { added.append(card.id) } else { removed.append(card.id) }
        }
    }

    /// Every known card ID in order: the saved order, then registered cards it doesn't mention yet,
    /// by their default order.
    /// - Parameter cards: The registered cards, already sorted by default order.
    func fullOrder(_ cards: [HomeCard]) -> [String] {
        // IDs already placed.
        let placed = Set(order)
        // The saved order, then newcomers.
        return order + cards.map(\.id).filter { !placed.contains($0) }
    }

    /// The cards on Home, in the user's order.
    /// - Parameter cards: The registered cards, already sorted by default order.
    func visibleCards(_ cards: [HomeCard]) -> [HomeCard] {
        // Cards by ID.
        let byID = Dictionary(cards.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Walk the full order, keeping registered cards that show.
        return fullOrder(cards).compactMap { byID[$0] }.filter(isShown)
    }

    /// A card's size: the user's choice or its default, within its limits and the grid's width.
    /// - Parameters:
    ///   - card: The card.
    ///   - columns: The grid's columns.
    func span(of card: HomeCard, columns: Int) -> HomeCardSpan {
        // The user's size, or the default.
        let chosen = (spans[card.id] ?? card.defaultSpan).clamped(minimum: card.minimumSpan, maximum: card.maximumSpan)
        // Never wider than the grid.
        return HomeCardSpan(columns: min(chosen.columns, max(1, columns)), rows: chosen.rows)
    }

    /// Puts a card at a place among the cards on Home.
    /// - Parameters:
    ///   - id: The card being moved.
    ///   - index: How many of the other shown cards come before it.
    ///   - cards: The registered cards.
    mutating func place(_ id: String, at index: Int, cards: [HomeCard]) {
        // What's on Home now, in order.
        let shown = visibleCards(cards).map(\.id)
        // Already there, or not on Home: leave the saved order alone.
        guard let current = shown.firstIndex(of: id), current != index else { return }
        // The cards it moves among.
        let others = shown.filter { $0 != id }
        // Every known ID in order, without it.
        var ids = fullOrder(cards).filter { $0 != id }
        // Before the card that should follow it.
        if others.indices.contains(index), let next = ids.firstIndex(of: others[index]) {
            // In front of that one.
            ids.insert(id, at: next)
        } else if let last = others.last.flatMap(ids.firstIndex(of:)) {
            // Past the last shown card.
            ids.insert(id, at: last + 1)
        } else {
            // It's the only one.
            ids.append(id)
        }
        // Save the whole order so newcomers keep their place too.
        order = ids
    }

    /// Saves a size for a card.
    /// - Parameters:
    ///   - card: The card.
    ///   - span: The new size; it's kept within the card's limits.
    mutating func resize(_ card: HomeCard, to span: HomeCardSpan) {
        // Clamp to the card's limits.
        let clamped = span.clamped(minimum: card.minimumSpan, maximum: card.maximumSpan)
        // The default size needs no entry.
        spans[card.id] = clamped == card.defaultSpan ? nil : clamped
    }
}

/// One card's place on the grid, in cells.
struct HomeGridPlacement: Equatable, Sendable {
    /// The card's ID.
    let id: String
    /// The first column it covers, from 0.
    let column: Int
    /// The first row it covers, from 0.
    let row: Int
    /// How many columns and rows it covers.
    let span: HomeCardSpan
}

/// Grid arithmetic for the Home tab: how many columns fit, and where each card goes.
enum HomeGrid {
    /// Points between cards.
    static let spacing: CGFloat = 8
    /// How much closer another place must be, in points, before a dragged card takes it.
    static let switchMargin: CGFloat = 12

    /// How many columns the grid has.
    /// - Parameters:
    ///   - mode: Automatic or a fixed count.
    ///   - fixedCount: The count in fixed mode.
    ///   - width: The width available.
    ///   - minimumCellWidth: The narrowest a column may be in automatic mode.
    static func columns(mode: HomeColumnMode, fixedCount: Int, width: CGFloat, minimumCellWidth: CGFloat) -> Int {
        // The user's count, within the allowed range.
        if mode == .fixed {
            return min(max(fixedCount, HomeSettings.columnRange.lowerBound), HomeSettings.columnRange.upperBound)
        }
        // As many columns of at least the minimum width as fit, with spacing between them.
        let fitting = Int(((width + spacing) / (max(minimumCellWidth, 1) + spacing)).rounded(.down))
        // At least one, at most the fixed mode's maximum.
        return min(max(fitting, 1), HomeSettings.columnRange.upperBound)
    }

    /// Places cards in reading order: each card goes at the first free spot at or after the
    /// previous card's, so the grid reads in the user's order (no back-filling of earlier holes).
    /// - Parameters:
    ///   - items: Card IDs and sizes in order.
    ///   - columns: The grid's columns.
    static func pack(_ items: [(id: String, span: HomeCardSpan)], columns: Int) -> [HomeGridPlacement] {
        // At least one column.
        let columns = max(columns, 1)
        // Cells already taken, as row then column.
        var taken: Set<[Int]> = []
        // Where the search for the next card starts.
        var cursorRow = 0
        // The column within the cursor row.
        var cursorColumn = 0
        // Placements so far.
        var placements: [HomeGridPlacement] = []
        // Place each card.
        for item in items {
            // Never wider than the grid.
            let span = HomeCardSpan(columns: min(item.span.columns, columns), rows: item.span.rows)
            // Search from the cursor.
            var row = cursorRow
            // Starting column in the first row searched.
            var column = cursorColumn
            // Scan forward until the card fits.
            while true {
                // Past the last starting column: next row, first column.
                if column + span.columns > columns {
                    // Down a row.
                    row += 1
                    // Back to the left edge.
                    column = 0
                    // Try again.
                    continue
                }
                // Every cell the card would cover.
                let cells = (row..<row + span.rows).flatMap { r in (column..<column + span.columns).map { [r, $0] } }
                // Free if none is taken.
                if cells.allSatisfy({ !taken.contains($0) }) {
                    // Take them.
                    taken.formUnion(cells)
                    // Record the placement.
                    placements.append(HomeGridPlacement(id: item.id, column: column, row: row, span: span))
                    // The next card starts right after this one.
                    cursorRow = row
                    // On the same row.
                    cursorColumn = column + span.columns
                    // Done with this card.
                    break
                }
                // One step to the right.
                column += 1
            }
        }
        // Hand back every placement.
        return placements
    }

    /// How many rows the placements use.
    /// - Parameter placements: The packed cards.
    static func rowCount(_ placements: [HomeGridPlacement]) -> Int {
        // The lowest bottom edge.
        placements.map { $0.row + $0.span.rows }.max() ?? 0
    }

    /// Where in the order a dragged card belongs: the place whose slot is closest to where it's held.
    ///
    /// Looking only at where the card is, never at how it got there, keeps the others from swapping
    /// back and forth when sizes differ.
    /// - Parameters:
    ///   - item: The dragged card's ID and size.
    ///   - center: The middle of the card where it's held, in the grid.
    ///   - others: The other cards in order.
    ///   - current: Its place right now.
    ///   - metrics: Grid sizes.
    /// - Returns: How many of the others come before it.
    static func dropIndex(
        of item: (id: String, span: HomeCardSpan), at center: CGPoint, among others: [(id: String, span: HomeCardSpan)],
        current: Int, metrics: HomeGridMetrics
    ) -> Int {
        // How far its slot would be from where it's held, for each place in the order.
        let distances = (0...others.count).map { index -> CGFloat in
            // The order with the card there.
            var items = others
            // Put it in.
            items.insert(item, at: index)
            // Where it would sit.
            guard let slot = pack(items, columns: metrics.columns).first(where: { $0.id == item.id }) else {
                // Every card is placed, so this can't happen; never pick it.
                return .infinity
            }
            // That slot's frame.
            let frame = metrics.frame(of: slot)
            // Center to center.
            return hypot(frame.midX - center.x, frame.midY - center.y)
        }
        // The closest; the first one when several are equal.
        guard let best = distances.indices.min(by: { distances[$0] < distances[$1] }) else { return current }
        // Stay put unless the other place is clearly closer, so a wobbling hand changes nothing.
        guard distances.indices.contains(current), distances[current] - distances[best] <= switchMargin else {
            // Move there.
            return best
        }
        // Keep its place.
        return current
    }
}
