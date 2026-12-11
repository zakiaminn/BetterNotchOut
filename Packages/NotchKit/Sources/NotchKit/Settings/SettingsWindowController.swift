// AppKit provides NSWindow and NSHostingController's host.
import AppKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides NSHostingController.
import SwiftUI

/// Which page is showing and what's typed in the search field.
@MainActor
@Observable
public final class SettingsNavigation {
    /// The selected sidebar page.
    public var selectedPageID: String?
    /// The search field's text.
    public var query = ""

    /// Creates the navigation state.
    /// - Parameter selectedPageID: The page shown first.
    public init(selectedPageID: String? = nil) {
        // Start on the given page.
        self.selectedPageID = selectedPageID
    }
}

/// Opens the Settings window on demand and releases it when closed.
///
/// PRD rule 6 (lazy everything): the window and its SwiftUI tree exist only while it's open, so a
/// closed Settings window costs no memory.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// The pages to show.
    private let catalog: SettingsCatalog
    /// Runs every time the window opens (e.g. to refresh permission and login-item states).
    private let onOpen: @MainActor () -> Void
    /// The open window, or nil while closed.
    private var window: NSWindow?
    /// Navigation state, kept across openings so the window reopens where the user left it.
    private let navigation: SettingsNavigation

    /// Creates the controller.
    /// - Parameters:
    ///   - catalog: The pages to show.
    ///   - onOpen: Runs every time the window opens.
    public init(catalog: SettingsCatalog, onOpen: @escaping @MainActor () -> Void = {}) {
        // Store the catalog.
        self.catalog = catalog
        // Store the hook.
        self.onOpen = onOpen
        // Start on the first page.
        self.navigation = SettingsNavigation(selectedPageID: catalog.pages.first?.id)
        // NSObject's initializer.
        super.init()
    }

    /// Whether the window is on screen.
    public var isOpen: Bool {
        // A live window means open.
        window != nil
    }

    /// Opens the window (creating it if needed), optionally on a given page.
    /// - Parameter pageID: The page to show; nil keeps the current one.
    public func show(pageID: String? = nil) {
        // Switch page if asked.
        if let pageID {
            // Clear the search so the page itself shows.
            navigation.query = ""
            // Select it.
            navigation.selectedPageID = pageID
        }
        // Fall back to the first page if nothing is selected.
        if navigation.selectedPageID == nil {
            // First page.
            navigation.selectedPageID = catalog.pages.first?.id
        }
        // Let the app refresh live states.
        onOpen()
        // Reuse the window if it's already open, otherwise build it.
        let window = self.window ?? makeWindow()
        // Remember it.
        self.window = window
        // An agent app must activate before its window can come to the front.
        NSApp.activate()
        // Show and focus it.
        window.makeKeyAndOrderFront(nil)
    }

    /// Releases the window and its views once it closes.
    public func windowWillClose(_ notification: Notification) {
        // Dropping the reference frees the window and the SwiftUI tree.
        window = nil
    }

    /// Builds the window.
    private func makeWindow() -> NSWindow {
        // The SwiftUI content.
        let root = SettingsRootView(catalog: catalog, navigation: navigation)
        // Hosted in a controller so the toolbar and sidebar behave like a standard Settings window.
        let controller = NSHostingController(rootView: root)
        // A standard titled window.
        let window = NSWindow(contentViewController: controller)
        // The window title.
        window.title = String(localized: "BetterNotchOut Settings", bundle: .module)
        // Close, minimize and resize, with the sidebar running full height.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // A compact unified toolbar suits a sidebar window.
        window.toolbarStyle = .unified
        // We release the window ourselves in windowWillClose.
        window.isReleasedWhenClosed = false
        // Get windowWillClose.
        window.delegate = self
        // A comfortable starting size.
        window.setContentSize(NSSize(width: 780, height: 540))
        // Don't let it get too small for the sidebar plus a form.
        window.contentMinSize = NSSize(width: 640, height: 420)
        // Remember size and position between openings.
        window.setFrameAutosaveName("BetterNotchOutSettings")
        // First opening: center it.
        if !window.setFrameUsingName("BetterNotchOutSettings") {
            // Center on the active screen.
            window.center()
        }
        // Hand it back.
        return window
    }
}
