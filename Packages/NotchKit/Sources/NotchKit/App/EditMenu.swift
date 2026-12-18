// AppKit provides NSMenu.
import AppKit

/// The menu behind ⌘Z, ⌘X, ⌘C, ⌘V and ⌘A.
///
/// macOS sends these keys through the app's menu, even in an app that never shows one. Without it
/// they do nothing in the island's and Settings' text fields. There's no Quit item: ⌘Q in the
/// island would otherwise quit BetterNotchOut instead of the app in front.
@MainActor
public enum EditMenu {
    /// Gives the app its menu.
    public static func install() {
        // Never drawn: the app has no menu bar of its own.
        NSApp.mainMenu = make()
    }

    /// The menu: an empty app menu, which macOS expects first, then Edit.
    static func make() -> NSMenu {
        // The bar.
        let bar = NSMenu()
        // The app menu's place.
        bar.addItem(NSMenuItem())
        // Edit's title.
        let title = String(localized: "Edit", bundle: .module)
        // Edit's place.
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        // Its items.
        let edit = NSMenu(title: title)
        // Undo; the text field being edited answers it.
        edit.addItem(
            withTitle: String(localized: "Undo", bundle: .module), action: Selector(("undo:")), keyEquivalent: "z")
        // Redo; the capital letter means ⇧⌘Z.
        edit.addItem(
            withTitle: String(localized: "Redo", bundle: .module), action: Selector(("redo:")), keyEquivalent: "Z")
        // Cut.
        edit.addItem(
            withTitle: String(localized: "Cut", bundle: .module), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        // Copy.
        edit.addItem(
            withTitle: String(localized: "Copy", bundle: .module), action: #selector(NSText.copy(_:)),
            keyEquivalent: "c")
        // Paste.
        edit.addItem(
            withTitle: String(localized: "Paste", bundle: .module), action: #selector(NSText.paste(_:)),
            keyEquivalent: "v")
        // Select all.
        edit.addItem(
            withTitle: String(localized: "Select All", bundle: .module), action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a")
        // In the bar.
        item.submenu = edit
        // After the app menu.
        bar.addItem(item)
        // Done.
        return bar
    }
}
