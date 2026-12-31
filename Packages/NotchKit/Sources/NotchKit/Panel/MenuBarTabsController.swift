// AppKit provides status items and popovers.
import AppKit
// NotchUI provides the theme.
import NotchUI
// SwiftUI provides the hosting controller.
import SwiftUI

/// Gives each tab the user moved to the menu bar its own status item, which opens the tab in a
/// popover (CORE-07). A right-click offers to move it back into the island.
///
/// Items follow the settings and the tab registry through change callbacks; nothing polls.
@MainActor
public final class MenuBarTabsController: NSObject {
    /// The shared services.
    private let services: IslandServices
    /// Status items by tab ID.
    private var items: [String: NSStatusItem] = [:]
    /// The popover showing, if any.
    private var popover: NSPopover?
    /// Follows the menu-bar list and the look.
    private var settingsSubscription: ChangeSubscription?
    /// Follows tabs coming and going.
    private var tabsSubscription: ChangeSubscription?

    /// Creates the controller; nothing shows until `start()`.
    /// - Parameter services: The shared services.
    public init(services: IslandServices) {
        // Store the services.
        self.services = services
        // NSObject's initializer.
        super.init()
    }

    /// Adds items for the tabs in the menu bar and starts following changes.
    public func start() {
        // Already started.
        guard settingsSubscription == nil else { return }
        // The list lives in settings.
        settingsSubscription = services.settings.onAnyChange { [weak self] in
            // Add or remove items.
            self?.sync()
        }
        // Tabs come and go with their features.
        tabsSubscription = services.tabs.onChange { [weak self] in
            // Add or remove items.
            self?.sync()
        }
        // Build the items for now.
        sync()
    }

    /// Removes every item.
    public func stop() {
        // Stop following settings.
        settingsSubscription?.cancel()
        // Forget it.
        settingsSubscription = nil
        // Stop following tabs.
        tabsSubscription?.cancel()
        // Forget it.
        tabsSubscription = nil
        // Close the popover.
        popover?.close()
        // Remove each item.
        for item in items.values {
            // Off the menu bar.
            NSStatusBar.system.removeStatusItem(item)
        }
        // Forget them.
        items.removeAll()
    }

    /// Adds items for new menu-bar tabs and removes items for tabs that left.
    private func sync() {
        // The tabs that belong in the menu bar now.
        let wanted = services.arrangement().menuBar
        // Their IDs.
        let wantedIDs = Set(wanted.map(\.id))
        // Remove items that aren't wanted any more.
        for (id, item) in items where !wantedIDs.contains(id) {
            // Off the menu bar.
            NSStatusBar.system.removeStatusItem(item)
            // Forget it.
            items[id] = nil
        }
        // Add items for new ones.
        for tab in wanted where items[tab.id] == nil {
            // A square item sized for an icon.
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
            // The tab's symbol.
            let image = NSImage(systemSymbolName: tab.systemImage, accessibilityDescription: tab.title)
            // Follow the menu bar's appearance.
            image?.isTemplate = true
            // Show it.
            item.button?.image = image
            // The tab's name on hover.
            item.button?.toolTip = tab.title
            // Clicks come here.
            item.button?.target = self
            // The click handler.
            item.button?.action = #selector(itemClicked(_:))
            // Both buttons, to tell left from right.
            item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
            // Which tab it is.
            item.button?.identifier = NSUserInterfaceItemIdentifier(tab.id)
            // Keep it.
            items[tab.id] = item
        }
    }

    /// A status item was clicked: left opens the tab, right offers to move it back.
    /// - Parameter sender: The item's button.
    @objc private func itemClicked(_ sender: NSStatusBarButton) {
        // The tab it stands for.
        guard let tabID = sender.identifier?.rawValue else { return }
        // A right-click (or a control-click) shows the menu.
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            // The menu.
            showMenu(for: tabID, from: sender)
        } else {
            // The popover.
            togglePopover(for: tabID, from: sender)
        }
    }

    /// Opens or closes the tab's popover.
    /// - Parameters:
    ///   - tabID: The tab.
    ///   - button: The status item's button.
    private func togglePopover(for tabID: String, from button: NSStatusBarButton) {
        // A popover already up for this item closes.
        if let popover, popover.isShown {
            // Close it.
            popover.close()
            // Forget it.
            self.popover = nil
            // Clicking the same item just closes.
            if (popover.contentViewController as? TabPopoverController)?.tabID == tabID { return }
        }
        // The tab must still exist.
        guard let tab = services.tabs.tab(id: tabID) else { return }
        // Its size: the one dragged out in the island, or a default.
        let width = services.settings[TabSettings.width(forTab: tabID)]
        // Its height, likewise.
        let height = services.settings[TabSettings.height(forTab: tabID)]
        // Default width.
        let size = CGSize(
            width: width > 0 ? width : 380,
            height: height > 0 ? height : (tab.preferredHeight ?? services.settings[AppearanceSettings.panelHeight]))
        // A new popover.
        let popover = NSPopover()
        // Closes when clicking elsewhere.
        popover.behavior = .transient
        // Dark, like the island.
        popover.appearance = NSAppearance(named: .darkAqua)
        // The tab's content, themed.
        popover.contentViewController = TabPopoverController(
            tab: tab, theme: services.theme, size: size, openSettings: services.actions.openSettings)
        // Its size.
        popover.contentSize = size
        // Show it under the item.
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Remember it.
        self.popover = popover
    }

    /// Shows the right-click menu.
    /// - Parameters:
    ///   - tabID: The tab.
    ///   - button: The status item's button.
    private func showMenu(for tabID: String, from button: NSStatusBarButton) {
        // An empty menu.
        let menu = NSMenu()
        // Move it back.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Move Back to Island", bundle: .texts)) { [services] in
                // Save; the item disappears on the next sync.
                services.setInMenuBar(tabID, false)
            })
        // Pop it up under the item.
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.height + 4), in: button)
    }
}

/// Hosts a tab's content in a popover.
@MainActor
final class TabPopoverController: NSHostingController<AnyView> {
    /// The tab shown.
    let tabID: String

    /// Creates the controller.
    /// - Parameters:
    ///   - tab: The tab.
    ///   - theme: The island's theme.
    ///   - size: The content size.
    ///   - openSettings: Opens Settings at a place.
    init(
        tab: IslandTab, theme: IslandTheme, size: CGSize, openSettings: @escaping @MainActor (_ place: String?) -> Void
    ) {
        // Remember which tab it is.
        tabID = tab.id
        // The tab's content with the island's look.
        let root = tab.content()
            // Room around it.
            .padding(14)
            // Its size.
            .frame(width: size.width, height: size.height)
            // White text, as in the island.
            .foregroundStyle(theme.primary)
            // Feature views read the theme.
            .environment(\.islandTheme, theme)
            // Their hints lead to the settings.
            .environment(\.openSettingsPlace, openSettings)
        // Host it.
        super.init(rootView: AnyView(root))
    }

    /// Not used: made in code.
    /// - Parameter coder: Unused.
    @available(*, unavailable)
    @MainActor required dynamic init?(coder: NSCoder) {
        // Refuse nib creation.
        fatalError("init(coder:) is not supported")
    }
}
