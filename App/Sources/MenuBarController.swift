// AppKit provides NSStatusItem and NSMenu.
import AppKit
// The core services.
import NotchKit

/// The menu bar item and its menu (CORE-11): open the island, Settings, open at login,
/// restart, force quit and quit.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    /// Reads and changes open at login.
    private let loginItem: LoginItemController
    /// Opens or closes the island under the pointer.
    private let onToggleIsland: @MainActor () -> Void
    /// Hides every island, or shows them again.
    private let onToggleHidden: @MainActor () -> Void
    /// Whether the user hid the islands.
    private let isHidden: @MainActor () -> Bool
    /// The "Hide Island" / "Show Island" item, whose title follows the state.
    private var hideMenuItem: NSMenuItem?
    /// Opens Settings.
    private let onOpenSettings: @MainActor () -> Void
    /// The status item, present after install().
    private var statusItem: NSStatusItem?
    /// The "Open at Login" item, whose checkmark is refreshed each time the menu opens.
    private var loginMenuItem: NSMenuItem?

    /// Creates the controller.
    /// - Parameters:
    ///   - loginItem: Open at login.
    ///   - onToggleIsland: Opens or closes the island.
    ///   - onToggleHidden: Hides or shows every island.
    ///   - isHidden: Whether the islands are hidden.
    ///   - onOpenSettings: Opens Settings.
    init(
        loginItem: LoginItemController,
        onToggleIsland: @escaping @MainActor () -> Void,
        onToggleHidden: @escaping @MainActor () -> Void,
        isHidden: @escaping @MainActor () -> Bool,
        onOpenSettings: @escaping @MainActor () -> Void
    ) {
        // Store the login item.
        self.loginItem = loginItem
        // Store the toggle action.
        self.onToggleIsland = onToggleIsland
        // Store the hide action.
        self.onToggleHidden = onToggleHidden
        // Store the hidden check.
        self.isHidden = isHidden
        // Store the Settings action.
        self.onOpenSettings = onOpenSettings
        // NSObject's initializer.
        super.init()
    }

    /// Adds the item to the menu bar.
    func install() {
        // Only once.
        guard statusItem == nil else { return }
        // A square item sized for an icon.
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        // Our own glyph: a bar with a small island hanging from its middle.
        let image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled", accessibilityDescription: nil)
        // Template images follow the menu bar's light/dark appearance.
        image?.isTemplate = true
        // VoiceOver label.
        image?.accessibilityDescription = String(localized: "BetterNotchOut")
        // Show it.
        item.button?.image = image
        // Attach the menu.
        item.menu = makeMenu()
        // Keep the item alive.
        statusItem = item
    }

    /// Builds the menu.
    private func makeMenu() -> NSMenu {
        // An empty menu.
        let menu = NSMenu()
        // Refresh checkmarks each time it opens.
        menu.delegate = self
        // Open or close the island.
        let toggle = addItem(
            to: menu, title: String(localized: "Open or Close Island"), action: #selector(toggleIsland))
        // Show the user's shortcut (⌃⌥N by default) beside it.
        ShortcutCenter.showToggleShortcut(on: toggle)
        // Hide or show every island; the title follows the state.
        let hide = addItem(to: menu, title: String(localized: "Hide Island"), action: #selector(toggleHidden))
        // Show the user's shortcut (⌥Space by default) beside it.
        ShortcutCenter.showHideShortcut(on: hide)
        // Keep it to retitle.
        hideMenuItem = hide
        // Settings, with the standard ⌘, shortcut.
        addItem(to: menu, title: String(localized: "Settings…"), action: #selector(openSettings), key: ",")
        // A divider.
        menu.addItem(.separator())
        // Open at login, with a checkmark.
        loginMenuItem = addItem(to: menu, title: String(localized: "Open at Login"), action: #selector(toggleLogin))
        // A divider.
        menu.addItem(.separator())
        // Restart.
        addItem(to: menu, title: String(localized: "Restart BetterNotchOut"), action: #selector(restart))
        // Force quit, for when things go wrong.
        addItem(to: menu, title: String(localized: "Force Quit BetterNotchOut"), action: #selector(forceQuit))
        // Quit normally, with ⌘Q.
        addItem(to: menu, title: String(localized: "Quit BetterNotchOut"), action: #selector(quit), key: "q")
        // Hand it back.
        return menu
    }

    /// Adds one item targeting this controller.
    /// - Parameters:
    ///   - menu: The menu to add to.
    ///   - title: The item's text.
    ///   - action: The selector to call.
    ///   - key: The key equivalent, if any.
    @discardableResult
    private func addItem(to menu: NSMenu, title: String, action: Selector, key: String = "") -> NSMenuItem {
        // Make the item.
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        // Send its action here.
        item.target = self
        // Add it.
        menu.addItem(item)
        // Hand it back.
        return item
    }

    /// Updates the login checkmark just before the menu shows.
    func menuNeedsUpdate(_ menu: NSMenu) {
        // macOS may have changed it in System Settings.
        loginItem.refresh()
        // Checked when on (or waiting for approval).
        loginMenuItem?.state = loginItem.isEnabled || loginItem.needsApproval ? .on : .off
        // Offer the opposite of the current state.
        hideMenuItem?.title = isHidden() ? String(localized: "Show Island") : String(localized: "Hide Island")
    }

    /// Menu action: open or close the island.
    @objc private func toggleIsland() {
        // Forward.
        onToggleIsland()
    }

    /// Menu action: hide or show every island.
    @objc private func toggleHidden() {
        // Forward.
        onToggleHidden()
    }

    /// Menu action: open Settings.
    @objc private func openSettings() {
        // Forward.
        onOpenSettings()
    }

    /// Menu action: flip open at login.
    @objc private func toggleLogin() {
        // Flip the current state.
        loginItem.setEnabled(!(loginItem.isEnabled || loginItem.needsApproval))
    }

    /// Menu action: restart.
    @objc private func restart() {
        // Quit and reopen.
        AppLifecycle.restart()
    }

    /// Menu action: force quit.
    @objc private func forceQuit() {
        // End now.
        AppLifecycle.forceQuit()
    }

    /// Menu action: quit.
    @objc private func quit() {
        // Quit with cleanup.
        AppLifecycle.quit()
    }
}
