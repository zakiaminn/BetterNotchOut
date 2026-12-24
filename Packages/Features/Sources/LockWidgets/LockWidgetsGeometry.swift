// CoreGraphics provides sizes and rectangles.
import CoreGraphics

/// Where things go on a lock screen: under macOS's clock and above its password field. Pure numbers, so
/// it can be tested for every screen.
struct LockWidgetsGeometry: Equatable {
    /// The part of the screen's height the clock takes, measured on macOS 26 from the top.
    static let clockShare: CGFloat = 0.265
    /// The part of the height kept free for the picture, the name and the password field.
    static let loginShare: CGFloat = 0.28
    /// The room between two cards, in points.
    static let spacing: CGFloat = 12
    /// The room at the left and right edges, in points.
    static let margin: CGFloat = 40

    /// The screen, in points.
    let screen: CGSize

    /// The part of the screen that belongs to the widgets, from the screen's bottom left corner, the way
    /// AppKit places windows.
    var area: CGRect {
        // The whole width; under the clock and above the password field.
        CGRect(
            x: 0, y: (screen.height * Self.loginShare).rounded(), width: screen.width,
            height: (screen.height * (1 - Self.clockShare - Self.loginShare)).rounded())
    }

    /// The size of one card.
    /// - Parameter density: How much it says.
    static func cardSize(_ density: LockWidgetDensity) -> CGSize {
        // One line is lower.
        density == .compact ? CGSize(width: 250, height: 42) : CGSize(width: 270, height: 88)
    }

    /// How many cards go next to each other.
    ///
    /// In the middle they spread out, up to three in a row. At the sides they stack, and a second column
    /// only starts when the first is full. There are always enough columns for everything to fit the
    /// height, as long as the width allows it.
    /// - Parameters:
    ///   - count: How many cards there are.
    ///   - side: Where they are.
    ///   - density: How much they say.
    func columns(count: Int, side: LockWidgetSide, density: LockWidgetDensity) -> Int {
        // Nothing to place.
        guard count > 1 else { return 1 }
        // One card and the room after it.
        let card = Self.cardSize(density)
        // How many fit above each other.
        let rows = max(1, Int((area.height + Self.spacing) / (card.height + Self.spacing)))
        // How many fit next to each other.
        let widest = max(1, Int((screen.width - Self.margin * 2 + Self.spacing) / (card.width + Self.spacing)))
        // As few columns as the height allows.
        let needed = (count + rows - 1) / rows
        // Three across look best in the middle.
        let wanted = side == .center ? max(needed, min(3, count)) : needed
        // Never past the edges.
        return min(wanted, widest)
    }

    /// The cards in rows.
    /// - Parameters:
    ///   - items: The cards.
    ///   - columns: How many in a row.
    static func rows<Item>(_ items: [Item], columns: Int) -> [[Item]] {
        // At least one in a row.
        let width = max(1, columns)
        // Cut into pieces.
        return stride(from: 0, to: items.count, by: width).map { Array(items[$0..<min($0 + width, items.count)]) }
    }
}
