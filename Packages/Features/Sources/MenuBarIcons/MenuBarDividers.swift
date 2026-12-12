// AppKit provides menu bar items.
import AppKit

/// How much of the menu bar is shown.
enum MenuBarReveal: Equatable, Sendable {
    /// Only what's right of the line.
    case hidden
    /// What's left of the line too, but not what's always hidden.
    case shown
    /// Everything.
    case everything
}

/// The arrow and the two lines in the menu bar. Everything left of a line disappears when the line
/// grows wider than the screen: macOS then has no room for it.
@MainActor
protocol MenuBarDividing: AnyObject {
    /// The arrow was clicked; true with ⌥ held.
    var onClick: (@MainActor (Bool) -> Void)? { get set }
    /// The pointer came onto the arrow.
    var onHover: (@MainActor () -> Void)? { get set }
    /// Where the arrow is, in global points from the top left; nil while it isn't shown.
    var arrowFrame: CGRect? { get }
    /// Whether the line is left of the arrow. Hiding with the line on the right would hide the
    /// arrow too.
    var isInOrder: Bool { get }
    /// Puts the items in the menu bar.
    /// - Parameter alwaysHidden: Whether there's a second line for icons that stay hidden.
    func install(alwaysHidden: Bool)
    /// Shows or hides.
    /// - Parameter reveal: How much is shown.
    func show(_ reveal: MenuBarReveal)
    /// Takes the items out again; everything they hid is back.
    func remove()
}

/// The real items in the menu bar.
@MainActor
final class MenuBarDividers: NSObject, MenuBarDividing {
    /// Wider than any screen, so nothing left of it fits.
    static let hidingLength: CGFloat = 10_000
    /// A line's own width.
    static let lineLength: CGFloat = 10

    /// The arrow was clicked; true with ⌥ held.
    var onClick: (@MainActor (Bool) -> Void)?
    /// The pointer came onto the arrow.
    var onHover: (@MainActor () -> Void)?
    /// The arrow.
    private var arrow: NSStatusItem?
    /// The line between what's shown and what's hidden.
    private var line: NSStatusItem?
    /// The line left of which icons are always hidden, when wanted.
    private var alwaysLine: NSStatusItem?

    /// The items, or nothing outside an app: command-line tools have no place in the menu bar.
    static func inMenuBar() -> any MenuBarDividing {
        // Only an app's menu bar is touched.
        Bundle.main.bundleURL.pathExtension == "app" ? MenuBarDividers() : MemoryDividers()
    }

    /// Where the arrow is, in global points from the top left.
    var arrowFrame: CGRect? {
        // Its window is as big as the item.
        guard let frame = arrow?.button?.window?.frame, let top = NSScreen.screens.first?.frame.maxY else { return nil }
        // From the top left, as Accessibility counts.
        return CGRect(x: frame.minX, y: top - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Whether the line is left of the arrow.
    var isInOrder: Bool {
        // Both places.
        guard let arrow = arrow?.button?.window?.frame, let line = line?.button?.window?.frame else { return false }
        // A hidden line's left end is far away, so its right end counts.
        return line.maxX <= arrow.maxX
    }

    /// Puts the items in the menu bar.
    /// - Parameter alwaysHidden: Whether there's a second line.
    func install(alwaysHidden: Bool) {
        // Once.
        if arrow == nil {
            // The arrow, as far right as apps may go the first time.
            let item = make(name: "arrow", place: 0, length: NSStatusItem.squareLength)
            // Clicks.
            item.button?.target = self
            // The handler.
            item.button?.action = #selector(clicked)
            // Either button.
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // Told when the pointer comes; the area follows the button's size.
            item.button?.addTrackingArea(
                NSTrackingArea(
                    rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
            // Kept.
            arrow = item
            // The line next to it.
            line = makeLine(name: "line", place: 1)
        }
        // The second line, when wanted.
        if alwaysHidden, alwaysLine == nil {
            // Left of everything.
            alwaysLine = makeLine(name: "alwaysLine", place: 2)
        } else if !alwaysHidden, let item = alwaysLine {
            // Gone.
            take(item)
            // Forgotten.
            alwaysLine = nil
        }
    }

    /// Shows or hides.
    /// - Parameter reveal: How much is shown.
    func show(_ reveal: MenuBarReveal) {
        // Wide hides.
        line?.length = reveal == .hidden ? Self.hidingLength : Self.lineLength
        // The second line only gives way for everything.
        alwaysLine?.length = reveal == .everything ? Self.lineLength : Self.hidingLength
        // The arrow points to where icons come from or go.
        let symbol = reveal == .hidden ? "chevron.left" : "chevron.right"
        // With words for VoiceOver.
        arrow?.button?.image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: reveal == .hidden
                ? String(localized: "Show hidden icons", bundle: .module)
                : String(localized: "Hide icons", bundle: .module))
    }

    /// Takes the items out again.
    func remove() {
        // Each one.
        for item in [arrow, line, alwaysLine] {
            // If it's there.
            if let item { take(item) }
        }
        // Forgotten.
        (arrow, line, alwaysLine) = (nil, nil, nil)
    }

    /// Puts an item in the menu bar, where the user last left it.
    /// - Parameters:
    ///   - name: Its name, which macOS remembers its place by.
    ///   - place: Its place from the right, the first time.
    ///   - length: Its width.
    private func make(name: String, place: Int, length: CGFloat) -> NSStatusItem {
        // Where macOS keeps the place.
        let key = Self.placeKey(for: name)
        // The first time: next to the system's own icons, the line left of the arrow.
        if UserDefaults.standard.object(forKey: key) == nil { UserDefaults.standard.set(place, forKey: key) }
        // Made.
        let item = NSStatusBar.system.statusItem(withLength: length)
        // Remembered by name.
        item.autosaveName = Self.saveName(for: name)
        // Done.
        return item
    }

    /// Puts a line in the menu bar.
    /// - Parameters:
    ///   - name: Its name.
    ///   - place: Its place from the right, the first time.
    private func makeLine(name: String, place: Int) -> NSStatusItem {
        // As wide as a line.
        let item = make(name: name, place: place, length: Self.lineLength)
        // A thin line, at the end next to the arrow even while it's wide.
        item.button?.title = "|"
        // To the right.
        item.button?.alignment = .right
        // Dim: it isn't a button.
        item.button?.appearsDisabled = true
        // Done.
        return item
    }

    /// Takes an item out without losing its place, which macOS forgets with the item.
    /// - Parameter item: The item.
    private func take(_ item: NSStatusItem) {
        // Where macOS keeps it.
        let key = "NSStatusItem Preferred Position \(item.autosaveName ?? "")"
        // As it is now.
        let place = UserDefaults.standard.object(forKey: key)
        // Out.
        NSStatusBar.system.removeStatusItem(item)
        // For next time.
        UserDefaults.standard.set(place, forKey: key)
    }

    /// The name macOS remembers an item by.
    /// - Parameter name: Our name.
    private static func saveName(for name: String) -> String {
        // Like the other items.
        "BetterNotchOut.menuBarIcons.\(name)"
    }

    /// Where macOS keeps an item's place.
    /// - Parameter name: Our name.
    private static func placeKey(for name: String) -> String {
        // AppKit's own key.
        "NSStatusItem Preferred Position \(saveName(for: name))"
    }

    /// The arrow was clicked.
    @objc private func clicked() {
        // With ⌥, or the other button, everything.
        let event = NSApp.currentEvent
        // Told.
        onClick?(event?.modifierFlags.contains(.option) == true || event?.type == .rightMouseUp)
    }

    /// The pointer came onto the arrow.
    /// - Parameter event: Unused.
    @objc(mouseEntered:) func mouseEntered(with event: NSEvent) {
        // Told.
        onHover?()
    }

    /// The pointer left the arrow; hiding again has its own clock.
    /// - Parameter event: Unused.
    @objc(mouseExited:) func mouseExited(with event: NSEvent) {}
}

/// Items that only remember what they were told, for tests and command-line tools.
@MainActor
final class MemoryDividers: MenuBarDividing {
    /// The arrow was clicked.
    var onClick: (@MainActor (Bool) -> Void)?
    /// The pointer came onto the arrow.
    var onHover: (@MainActor () -> Void)?
    /// Where the arrow is.
    var arrowFrame: CGRect? = CGRect(x: 1000, y: 0, width: 24, height: 24)
    /// Whether the line is left of the arrow.
    var isInOrder = true
    /// Whether the items are in the menu bar.
    private(set) var isInstalled = false
    /// Whether the second line is.
    private(set) var hasAlwaysHidden = false
    /// How much is shown.
    private(set) var reveal: MenuBarReveal?

    /// Remembers it.
    /// - Parameter alwaysHidden: Whether there's a second line.
    func install(alwaysHidden: Bool) {
        // Both.
        (isInstalled, hasAlwaysHidden) = (true, alwaysHidden)
    }

    /// Remembers it.
    /// - Parameter reveal: How much is shown.
    func show(_ reveal: MenuBarReveal) {
        // Kept.
        self.reveal = reveal
    }

    /// Remembers it.
    func remove() {
        // Gone.
        (isInstalled, hasAlwaysHidden, reveal) = (false, false, nil)
    }
}
