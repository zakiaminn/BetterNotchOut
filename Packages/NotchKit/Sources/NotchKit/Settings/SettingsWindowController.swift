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
    public var query = "" {
        didSet {
            // The field sometimes hands over what's there already.
            guard query != oldValue else { return }
            // Other results, so the best one is chosen again.
            chosenHitID = nil
            // Whatever was going to happen, there's another text now.
            change?.cancel()
            // Something to look for, or nothing.
            let text = query.contains { !$0.isWhitespace } ? query : nil
            // Other results for the ones on screen, at once.
            guard (text == nil) != (searchText == nil) else {
                searchText = text
                return
            }
            // Taking a long page away, or building it again, takes a while. The letter shows before that; and whoever
            // deletes a word often types another, so the page waits a little longer.
            change = Task { [weak self] in
                // Hardly noticeable.
                try? await Task.sleep(for: .milliseconds(text == nil ? 200 : 20))
                // Still the same text.
                if !Task.isCancelled { self?.searchText = text }
            }
        }
    }
    /// What the results on screen are for; nil while the page shows.
    public private(set) var searchText: String?
    /// Puts the results in place of the page or the other way round, a moment after the letter.
    @ObservationIgnored private(set) var change: Task<Void, Never>?
    /// The result the arrow keys went to; nil while it's still the best one.
    var chosenHitID: String?
    /// The row to scroll to and light up for a moment, on the selected page.
    public var targetRowID: String?

    /// Creates the navigation state.
    /// - Parameter selectedPageID: The page shown first.
    public init(selectedPageID: String? = nil) {
        // Start on the given page.
        self.selectedPageID = selectedPageID
    }

    /// Shows a page, and one of its rows if there's one after a "#".
    /// - Parameter place: "general", or "island#hoverOpenDelay".
    public func go(to place: String) {
        // The page and the row.
        let parts = place.split(separator: "#", maxSplits: 1).map(String.init)
        // Leave the search.
        query = ""
        // Without waiting for another word.
        change?.cancel()
        // The page itself shows.
        searchText = nil
        // The page.
        selectedPageID = parts.first
        // The row, if any.
        targetRowID = parts.count > 1 ? parts[1] : nil
    }

    /// The result that Return opens.
    /// - Parameter hits: What was found.
    func chosen(in hits: [SettingsSearchHit]) -> SettingsSearchHit? {
        // Where the arrow keys went, or the best one.
        hits.first { $0.id == chosenHitID } ?? hits.first
    }

    /// Goes to another result, as far as there are any.
    /// - Parameters:
    ///   - step: One down, or minus one up.
    ///   - hits: What was found.
    func moveChoice(by step: Int, in hits: [SettingsSearchHit]) {
        // From here.
        guard let current = hits.firstIndex(where: { $0.id == chosen(in: hits)?.id }) else { return }
        // Not past the ends.
        chosenHitID = hits[min(max(current + step, 0), hits.count - 1)].id
    }

    /// Opens the chosen result, if anything was found.
    /// - Parameter hits: What was found.
    func open(_ hits: [SettingsSearchHit]) {
        // On its page.
        if let hit = chosen(in: hits) { go(to: hit.id) }
    }
}

/// Opens the Settings window on demand and releases it when closed.
///
/// Built on demand: the window and its SwiftUI tree exist only while it's open, so a
/// closed Settings window costs no memory.
@MainActor
public final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// The pages to show.
    private let catalog: SettingsCatalog
    /// The settings, for "Restore Defaults".
    private let settings: SettingsStore
    /// Runs every time the window opens (e.g. to refresh permission and login-item states).
    private let onOpen: @MainActor () -> Void
    /// The open window, or nil while closed.
    private var window: NSWindow?
    /// Navigation state, kept across openings so the window reopens where the user left it.
    private let navigation: SettingsNavigation

    /// Creates the controller.
    /// - Parameters:
    ///   - catalog: The pages to show.
    ///   - settings: The settings, for "Restore Defaults".
    ///   - onOpen: Runs every time the window opens.
    public init(catalog: SettingsCatalog, settings: SettingsStore, onOpen: @escaping @MainActor () -> Void = {}) {
        // Store the catalog.
        self.catalog = catalog
        // Store the settings.
        self.settings = settings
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
    /// - Parameter pageID: The page to show, with a row after a "#" if there's one to point at; nil keeps the
    ///   current page.
    public func show(pageID: String? = nil) {
        // Switch page if asked.
        if let pageID { navigation.go(to: pageID) }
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
        let root = SettingsRootView(catalog: catalog, navigation: navigation, settings: settings)
        // Hosted in a controller so the toolbar and sidebar behave like a standard Settings window.
        let controller = NSHostingController(rootView: root)
        // A standard titled window.
        let window = NSWindow(contentViewController: controller)
        // The window title.
        window.title = String(localized: "BetterNotchOut Settings", bundle: .texts)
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
