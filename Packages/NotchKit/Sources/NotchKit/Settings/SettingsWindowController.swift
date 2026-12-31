// AppKit provides NSWindow and NSHostingController's host.
import AppKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides NSHostingController.
import SwiftUI

/// Which page is showing, the way back from it, and what's typed in the search field.
@MainActor
@Observable
public final class SettingsNavigation {
    /// The page that shows, which doesn't have to be one in the sidebar.
    public private(set) var selectedPageID: String?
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
    /// The pages that clicks on their rows led away from, the latest one last.
    private(set) var trail: [String] = []
    /// The page that Back just left. The one it leads to scrolls to its row, so that a long list is where it was.
    var leftPageID: String?

    /// Creates the navigation state.
    /// - Parameter selectedPageID: The page shown first.
    public init(selectedPageID: String? = nil) {
        // Start on the given page.
        self.selectedPageID = selectedPageID
    }

    /// Shows a page, and one of its rows if there's one after a "#". From the sidebar, the search or somewhere outside
    /// the window, so nothing is left to go back to but the page that lists it.
    /// - Parameter place: "general", or "island#hoverOpenDelay".
    public func go(to place: String) {
        // Another beginning.
        trail = []
        // Nothing was left with Back.
        leftPageID = nil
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

    /// Shows a page because a row on this one was clicked. Back leads here again.
    /// - Parameter place: As for `go(to:)`.
    func follow(_ place: String) {
        // How it got here, and here.
        let steps = trail + [selectedPageID].compactMap { $0 }
        // There.
        go(to: place)
        // The way back.
        trail = steps
    }

    /// Where Back leads: to the page that was clicked on, or else to the one that lists this page.
    /// - Parameter catalog: The pages.
    /// - Returns: nil on a page of the sidebar that nobody was led to.
    func backPage(in catalog: SettingsCatalog) -> SettingsPage? {
        // One step.
        trail.last.flatMap(catalog.page(id:)) ?? selectedPageID.flatMap(catalog.parent(of:))
    }

    /// Goes one step back.
    /// - Parameter catalog: The pages.
    func goBack(in catalog: SettingsCatalog) {
        // Nowhere to go.
        guard let page = backPage(in: catalog) else { return }
        // Here, and the steps before.
        let (left, steps) = (selectedPageID, trail.dropLast())
        // There.
        go(to: page.id)
        // The rest of the way.
        trail = Array(steps)
        // Its row is what to look for.
        leftPageID = left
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
    /// How large the window is until somebody changes that: high enough for the whole sidebar.
    static let firstSize = NSSize(width: 800, height: 680)
    /// How large it was at first until 0.1.2, when the sidebar was too long for any window.
    static let oldFirstSize = NSSize(width: 780, height: 540)
    /// How small it can get: room for the sidebar plus a form.
    static let smallestSize = NSSize(width: 640, height: 420)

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
        self.navigation = SettingsNavigation(selectedPageID: catalog.sidebar.first?.pages.first?.id)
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
        if navigation.selectedPageID == nil, let first = catalog.sidebar.first?.pages.first {
            // First page.
            navigation.go(to: first.id)
        }
        // Let the app refresh live states.
        onOpen()
        // Reuse the window if it's already open, otherwise build it.
        let window = self.window ?? makeWindow()
        // Remember it.
        self.window = window
        // In front of the other apps' windows and ready for typing, wherever it was before.
        WindowFront.shared.bring(window, as: "Settings")
    }

    /// Releases the window and its views once it closes.
    public func windowWillClose(_ notification: Notification) {
        // Dropping the reference frees the window and the SwiftUI tree.
        window = nil
    }

    /// The frame for a window that opens. One that still has the old first size gets the new one, with its top edge where
    /// it was, and either has to fit on the display. Any other size was chosen by hand and stays as it is.
    /// - Parameters:
    ///   - frame: As macOS remembers it.
    ///   - space: What the display has between the menu bar and the Dock, if that's known.
    static func fitted(_ frame: NSRect, on space: NSRect?) -> NSRect {
        // Somebody's own choice.
        guard frame.size == oldFirstSize || frame.size == firstSize else { return frame }
        // The new size, from the same top edge downwards.
        var fitted = NSRect(
            x: frame.minX, y: frame.maxY - firstSize.height, width: firstSize.width, height: firstSize.height)
        // Without a display there's nothing to fit into.
        guard let space else { return fitted }
        // No larger than that.
        fitted.size = NSSize(width: min(fitted.width, space.width), height: min(fitted.height, space.height))
        // Nothing beyond the left and the right edge.
        fitted.origin.x = min(max(fitted.minX, space.minX), space.maxX - fitted.width)
        // Nor above and below.
        fitted.origin.y = min(max(fitted.minY, space.minY), space.maxY - fitted.height)
        // Ready.
        return fitted
    }

    /// Builds the window.
    private func makeWindow() -> NSWindow {
        // The SwiftUI content.
        let root = SettingsRootView(catalog: catalog, navigation: navigation, settings: settings)
        // Hosted in a controller so the toolbar and sidebar behave like a standard Settings window.
        let controller = NSHostingController(rootView: root)
        // A standard titled window.
        let window = NSWindow(contentViewController: controller)
        // The page's name, as in System Settings. The view changes it for every other page, but not for the first one.
        window.title =
            navigation.selectedPageID.flatMap(catalog.page(id:))?.title
            ?? String(localized: "BetterNotchOut Settings", bundle: .texts)
        // Close, minimize and resize, with the sidebar running full height.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // A compact unified toolbar suits a sidebar window.
        window.toolbarStyle = .unified
        // We release the window ourselves in windowWillClose.
        window.isReleasedWhenClosed = false
        // Get windowWillClose.
        window.delegate = self
        // A comfortable starting size.
        window.setContentSize(Self.firstSize)
        // Don't let it get too small for the sidebar plus a form.
        window.contentMinSize = Self.smallestSize
        // Remember size and position between openings.
        window.setFrameAutosaveName("BetterNotchOutSettings")
        // First opening: center it.
        if !window.setFrameUsingName("BetterNotchOutSettings") {
            // Center on the active screen.
            window.center()
        }
        // High enough for the sidebar, unless somebody chose another size.
        window.setFrame(Self.fitted(window.frame, on: window.screen?.visibleFrame), display: false)
        // Hand it back.
        return window
    }
}
