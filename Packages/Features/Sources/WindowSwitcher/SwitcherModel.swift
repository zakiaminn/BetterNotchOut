// CoreGraphics provides the pictures and sizes.
import CoreGraphics
// NotchKit describes the apps.
import NotchKit
// Observation redraws the panel.
import Observation
// SystemBridge describes the windows.
import SystemBridge

/// Which windows the switcher lists (WIN-04).
enum SwitcherScope: Equatable, Sendable {
    /// Every app's.
    case allApps
    /// The front app's.
    case currentApp
}

/// One window in the switcher.
struct SwitcherItem: Identifiable, Equatable {
    /// The window.
    let window: ControlledWindow
    /// Its app.
    let app: OtherApp

    /// The window identifies it.
    var id: Int {
        // The bridge's number.
        window.id
    }

    /// What to call it: the window's title, or the app's name when it has none.
    var title: String {
        // Some windows have no title.
        window.title.isEmpty ? app.name : window.title
    }
}

/// What the user did in the open switcher.
enum SwitcherInput: Equatable, Sendable {
    /// Next window.
    case next
    /// Previous window.
    case previous
    /// One row down (1) or up (-1).
    case row(Int)
    /// Switch to the selected window.
    case commit
    /// Close without switching.
    case cancel
    /// Switch to this window (a click).
    case choose(Int)
    /// The keys held to keep the switcher open were let go.
    case released
}

/// The switcher's windows, selection and pictures.
@MainActor
@Observable
final class SwitcherModel {
    /// The windows, most recent first.
    private(set) var items: [SwitcherItem] = []
    /// The selected one's place.
    private(set) var selection = 0
    /// Pictures by window number; empty without Screen Recording.
    var pictures: [CGWindowID: CGImage] = [:]
    /// How the panel is laid out.
    private(set) var layout = SwitcherLayout(count: 0, screen: .zero)

    /// The selected window.
    var selected: SwitcherItem? {
        // Nothing when the list is empty.
        items.indices.contains(selection) ? items[selection] : nil
    }

    /// Shows a list and selects the window to switch to.
    /// - Parameters:
    ///   - items: The windows, most recent first.
    ///   - steps: How many times the shortcut was pressed before the list was ready.
    ///   - screen: The usable size of the screen it opens on.
    func show(_ items: [SwitcherItem], steps: Int, screen: CGSize) {
        // The windows.
        self.items = items
        // Sized for them.
        layout = SwitcherLayout(count: items.count, screen: screen)
        // The first is the one in use, so one press goes to the next.
        selection = items.isEmpty ? 0 : steps % items.count
    }

    /// Moves the selection, wrapping around.
    /// - Parameter offset: How far.
    func move(by offset: Int) {
        // Nothing to select.
        guard !items.isEmpty else { return }
        // Around the ends.
        selection = ((selection + offset) % items.count + items.count) % items.count
    }

    /// Moves the selection a row up or down, staying put at the edges.
    /// - Parameter rows: Down (1) or up (-1).
    func moveRow(by rows: Int) {
        // Where that is.
        let target = selection + rows * layout.columns
        // Only if there's a window there.
        if items.indices.contains(target) { selection = target }
    }

    /// Selects a window.
    /// - Parameter id: The window.
    func select(_ id: Int) {
        // If it's listed.
        if let index = items.firstIndex(where: { $0.id == id }) { selection = index }
    }

    /// Forgets everything; pictures of other apps' windows are never kept.
    func clear() {
        // No windows.
        items = []
        // No selection.
        selection = 0
        // No pictures.
        pictures = [:]
    }
}

/// How big the switcher and its tiles are. Pure, so it's unit-tested.
struct SwitcherLayout: Equatable, Sendable {
    /// A tile at its full size.
    static let fullTile = CGSize(width: 208, height: 164)
    /// The smallest a tile gets before the list scrolls.
    static let smallestScale: CGFloat = 0.6
    /// The space between tiles and around them.
    static let spacing: CGFloat = 12
    /// How much of the screen the panel may cover.
    static let share: CGFloat = 0.85

    /// Tiles per row.
    let columns: Int
    /// Rows.
    let rows: Int
    /// One tile's size.
    let tile: CGSize
    /// The panel's size.
    let size: CGSize

    /// Finds the biggest tiles that fit.
    /// - Parameters:
    ///   - count: How many windows.
    ///   - screen: The screen's usable size.
    init(count: Int, screen: CGSize) {
        // Room for tiles.
        let room = CGSize(
            width: max(screen.width * Self.share, Self.fullTile.width + 2 * Self.spacing),
            height: max(screen.height * Self.share, Self.fullTile.height + 2 * Self.spacing))
        // Always something to show.
        let count = max(count, 1)
        // Tiles per row at a scale.
        func columns(at scale: CGFloat) -> Int {
            // As many as fit across.
            let fitting = Int((room.width - Self.spacing) / (Self.fullTile.width * scale + Self.spacing))
            // At least one, at most all.
            return min(max(fitting, 1), count)
        }
        // The height at a scale.
        func height(at scale: CGFloat) -> CGFloat {
            // Whole rows.
            let rows = CGFloat((count + columns(at: scale) - 1) / columns(at: scale))
            // With spaces around them.
            return rows * (Self.fullTile.height * scale + Self.spacing) + Self.spacing
        }
        // Full size first.
        var scale: CGFloat = 1
        // Smaller until it fits.
        while height(at: scale) > room.height, scale > Self.smallestScale { scale -= 0.05 }
        // The result.
        self.columns = columns(at: scale)
        // Whole rows.
        self.rows = (count + self.columns - 1) / self.columns
        // One tile.
        tile = CGSize(
            width: (Self.fullTile.width * scale).rounded(), height: (Self.fullTile.height * scale).rounded())
        // The panel; a list that's still too tall scrolls.
        size = CGSize(
            width: CGFloat(self.columns) * (tile.width + Self.spacing) + Self.spacing,
            height: min(CGFloat(self.rows) * (tile.height + Self.spacing) + Self.spacing, room.height))
    }
}
