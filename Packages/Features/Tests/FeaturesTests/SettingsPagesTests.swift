// AppKit provides a window that's never shown.
import AppKit
// Foundation provides regular expressions and files.
import Foundation
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the motion the island's services carry.
import NotchUI
// SwiftUI provides the window's content.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The umbrella, which knows every feature.
@testable import Features
// The settings window's catalog.
@testable import NotchKit
// The tips, which lead to settings too.
@testable import Tips

/// A keychain without anything in it.
private struct NoSecrets: SecretSweeping {
    /// Nothing to delete.
    func removeAll(services: [String]) -> Bool {
        // Nothing is left.
        true
    }
}

/// Checks that apply to every page in the settings window (APP-01).
@MainActor
@Suite("Settings pages")
struct SettingsPagesTests {
    /// Everything the pages read, over throwaway settings.
    /// - Returns: The services, with none of the features running.
    static func makeServices() -> CoreSettingsServices {
        // Throwaway settings.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // Nothing granted.
        let permissions = PermissionsCenter()
        // An empty tab bar.
        let tabs = TabRegistry()
        // No buttons yet.
        let buttons = HeaderButtonRegistry()
        // Every feature, none of them running.
        let registry = FeatureRegistry(
            featureTypes: BuiltInFeatures.all(), settings: settings, permissions: permissions, tabs: tabs,
            buttons: buttons)
        // The island's services.
        let island = IslandServices(
            settings: settings, motion: MotionSystem(), tabs: tabs, buttons: buttons,
            status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // The login item, only read.
        let loginItem = LoginItemController()
        // Not set up.
        let updates = UpdateController(settings: settings)
        // Never started.
        let welcome = WelcomeController(
            settings: settings, features: registry, permissions: permissions, loginItem: loginItem, updates: updates,
            activities: ActivityCenter(), hadSettings: false, openSettings: { _ in })
        // A home folder that doesn't exist, and tools that do nothing: these tests only look at the page.
        let places = AppPlaces(
            home: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            identity: AppIdentity(bundleID: UUID().uuidString))
        // Would clear and uninstall.
        let housekeeper = Housekeeper(
            places: places, settings: settings, features: registry,
            tools: HousekeepingTools(
                secrets: NoSecrets(), removeLoginItem: { nil }, removeHelper: { nil }, forgetPermissions: { _ in true },
                trashApp: { false }, finishLater: { _ in }, leave: {}, relaunch: {}))
        // Together.
        return CoreSettingsServices(
            settings: settings, features: registry, permissions: permissions, loginItem: loginItem, island: island,
            displays: DisplayDirectory(),
            housekeeping: HousekeepingServices(
                housekeeper: housekeeper, sync: SettingsSync(settings: settings, places: places, onChange: {})),
            updates: updates, welcome: welcome,
            crashLogs: CrashLogs(
                folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
                settings: settings))
    }

    /// The real pages of every feature and of the app itself.
    /// - Parameter services: What they read.
    /// - Returns: The catalog the window would show.
    static func makeCatalog(_ services: CoreSettingsServices = makeServices()) -> SettingsCatalog {
        // An empty catalog.
        let catalog = SettingsCatalog()
        // The app's pages and the features'.
        CoreSettingsPages.register(in: catalog, services: services)
        // Ready.
        return catalog
    }

    /// A link to "page#row" has to mean one row.
    @Test func everyRowHasItsOwnPlace() {
        // The real pages.
        let pages = Self.makeCatalog().pages
        // There are many.
        #expect(pages.count > 60)
        // Each page once.
        #expect(Set(pages.map(\.id)).count == pages.count)
        // Each page's rows.
        for page in pages {
            // Each row once.
            #expect(Set(page.rows.map(\.id)).count == page.rows.count, "\(page.id)")
            // Found by its words.
            #expect(page.rows.allSatisfy { !$0.title.isEmpty }, "\(page.id)")
        }
    }

    /// The search finds exactly the rows whose title, heading, keywords and page have every typed word, on all real
    /// pages, and says where each one is.
    @Test func searchFindsWhatFits() {
        // The real pages.
        let catalog = Self.makeCatalog()
        // Every row with all of its words, looked at one by one and folded anew. Those that only lead to another page don't
        // count, because that page is found itself.
        let rows = catalog.pages.flatMap { page in
            // Each row.
            page.rows.filter { !$0.isLink }.map { row in
                // Its place and its words.
                (
                    place: "\(page.id)#\(row.id)",
                    words: SettingsCatalog.fold(
                        ([row.title, row.section ?? "", page.title] + row.keywords).joined(separator: " "))
                )
            }
        }
        // A letter, parts of words, keywords, pages, several words, capitals, an accent, and nothing.
        for query in [
            "e", "i", "is", "island", "camera", "wi-fi", "break remind", "hover delay", "weather unit", "SOUND",
            "délay", "key", "a b c", "zzz",
        ] {
            // What was found.
            let hits = catalog.search(query)
            // The typed words.
            let terms = SettingsCatalog.fold(query).split(separator: " ").map(String.init)
            // Every row with all of them.
            let expected = rows.filter { row in terms.allSatisfy { row.words.contains($0) } }.map(\.place)
            // The same rows; pages come on top.
            #expect(Set(hits.filter { !$0.path.isEmpty }.map(\.id)) == Set(expected), "\(query)")
            // Each one once.
            #expect(Set(hits.map(\.id)).count == hits.count, "\(query)")
            // Pages have every word in their name.
            for hit in hits where hit.path.isEmpty {
                // As typed.
                let title = SettingsCatalog.fold(hit.title)
                // All of them.
                #expect(terms.allSatisfy { title.contains($0) }, "\(hit.title)")
            }
        }
        // All of that with one index.
        #expect(catalog.indexCount == 1)
        // A feature's own page, and not its line on the page of its group.
        #expect(catalog.search("weather").first?.id == "feature.weather#enabled")
        // Also with a group that's called nearly the same.
        #expect(catalog.search("clipboard").first?.id == "feature.clipboard#enabled")
        // The setting that's called so.
        #expect(catalog.search("hover delay").first?.id == "island#hoverOpenDelay")
    }

    /// Every feature is on the page of its group, and on no other one.
    @Test func everyFeatureIsInOneGroup() {
        // The real pages.
        let catalog = Self.makeCatalog()
        // The groups' pages.
        let groups = catalog.pages.filter { page in FeatureGroup.allCases.contains { $0.pageID == page.id } }
        // None without a feature.
        #expect(groups.count == FeatureGroup.allCases.count)
        // None too long to look through.
        #expect(groups.allSatisfy { (1...16).contains($0.rows.count) })
        // Each feature.
        for type in BuiltInFeatures.all() {
            // Its row's ID, and its page's.
            let id = FeatureSettingsContext.pageID(for: type.id)
            // Where it's listed.
            let found = groups.filter { $0.rows.contains { $0.id == id } }.map(\.id)
            // Once, and where the feature says.
            #expect(found == [type.group.pageID], "\(type.id)")
            // Back leads there as well.
            if catalog.page(id: id) != nil { #expect(catalog.parent(of: id)?.id == type.group.pageID, "\(type.id)") }
        }
        // Nothing else is listed there.
        #expect(groups.map(\.rows.count).reduce(0, +) == BuiltInFeatures.all().count)
    }

    /// Every page is in the sidebar, or on a page that has a row for it.
    @Test func everyPageCanBeReached() {
        // The real pages.
        let catalog = Self.makeCatalog()
        // In the sidebar.
        let sidebar = catalog.sidebar.flatMap(\.pages).map(\.id)
        // The general ones, what's on, and the groups.
        #expect(
            sidebar == [CorePageID.general, CorePageID.appearance, CorePageID.island, CorePageID.tabs]
                + [CorePageID.features] + FeatureGroup.allCases.map(\.pageID))
        // The others.
        for page in catalog.pages where !sidebar.contains(page.id) {
            // Listed on a page of the sidebar.
            let parent = catalog.parent(of: page.id)
            // That one is there.
            #expect(sidebar.contains(parent?.id ?? ""), "\(page.id)")
            // With a row that leads to it.
            #expect(parent?.rows.contains { $0.id == page.id && $0.isLink } == true, "\(page.id)")
        }
        // And every row that leads somewhere has a page behind it.
        for row in catalog.pages.flatMap(\.rows) where row.isLink {
            // There.
            #expect(catalog.page(id: row.id) != nil, "\(row.id)")
        }
    }

    /// The whole sidebar shows at the window's first size, without scrolling.
    @Test func sidebarFits() async throws {
        // The services.
        let services = Self.makeServices()
        // The real pages.
        let root = SettingsRootView(
            catalog: Self.makeCatalog(services), navigation: SettingsNavigation(selectedPageID: CorePageID.about),
            settings: services.settings)
        // Never put on screen.
        let window = NSWindow(contentViewController: NSHostingController(rootView: root))
        // Ours to release.
        window.isReleasedWhenClosed = false
        // Closed at the end.
        defer { window.close() }
        // As the app makes it.
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        // With the same toolbar.
        window.toolbarStyle = .unified
        // And the same size.
        window.setContentSize(SettingsWindowController.firstSize)
        /// Finds the list.
        /// - Parameter view: Where to look.
        func list(in view: NSView?) -> NSTableView? {
            // This one, or the first one inside.
            (view as? NSTableView) ?? view?.subviews.lazy.compactMap { list(in: $0) }.first
        }
        // Until all rows are there.
        var table: NSTableView?
        // Looks, not seconds: a busy Mac only takes longer.
        for _ in 0..<500 {
            // Now.
            window.contentView?.layoutSubtreeIfNeeded()
            // The list.
            table = list(in: window.contentView)
            // The pages and a heading.
            if let table, table.numberOfRows >= 16 { break }
            // What SwiftUI does later.
            try await Task.sleep(for: .milliseconds(10))
        }
        // There.
        let found = try #require(table)
        // It scrolls in here.
        let scroll = try #require(found.enclosingScrollView)
        // What's left between the search field and the lower edge.
        let room = scroll.frame.height - scroll.contentInsets.top - scroll.contentInsets.bottom
        // Down to the last row.
        #expect(found.rect(ofRow: found.numberOfRows - 1).maxY <= room)
    }

    /// Every goal in the guide leads to a page and a row that exist, and the tour offers features that exist.
    @Test func guideLeadsSomewhere() {
        // The real pages.
        let pages = Self.makeCatalog().pages
        // Each goal, and each tip.
        for place in SettingsGuide.groups.flatMap(\.goals).map(\.place) + Tip.all.map(\.place) {
            // The page and the row.
            let parts = place.split(separator: "#").map(String.init)
            // The page.
            let page = pages.first { $0.id == parts[0] }
            // There.
            #expect(page != nil, "\(place)")
            // The row, if one's named.
            if parts.count > 1 { #expect(page?.rows.contains { $0.id == parts[1] } == true, "\(place)") }
        }
        // Every feature there is.
        let ids = Set(BuiltInFeatures.all().map { $0.id })
        // All suggestions are among them.
        #expect(Set(WelcomeTourView.suggestions + WelcomeTourView.extras).subtracting(ids).isEmpty)
        // Tips are only about features that are off until the user turns them on.
        let quiet = Set(BuiltInFeatures.all().filter { !$0.isEnabledByDefault }.map { $0.id.rawValue })
        // All of them.
        #expect(Set(Tip.all.compactMap(\.feature)).subtracting(quiet) == [])
    }

    /// Every setting a feature has can be put back by a page, or is something the user made.
    @Test func everySettingCanBeRestored() throws {
        // How the names on all pages begin.
        let prefixes = Self.makeCatalog().pages.flatMap(\.settingPrefixes)
        // Where the features are.
        let sources = URL(fileURLWithPath: #filePath)
            // Up from the test, its folder and the tests.
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            // Their code.
            .appendingPathComponent("Sources")
        // A setting's full name; those made from other names have a backslash in them.
        let expression = try NSRegularExpression(pattern: #"SettingKey(?:<[^(]*>)?\(\s*"([A-Za-z0-9.]+)""#)
        // The names.
        var names: Set<String> = []
        // Every file.
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)
        // Each of them.
        while let file = files?.nextObject() as? URL {
            // Swift only.
            guard file.pathExtension == "swift", let text = try? String(contentsOf: file, encoding: .utf8) else {
                // The next one.
                continue
            }
            // Each setting in it.
            for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                // Its name.
                if let range = Range(match.range(at: 1), in: text) { names.insert(String(text[range])) }
            }
        }
        // The search works.
        #expect(names.count > 150)
        // Without a page that would restore them.
        let forgotten = names.filter { name in
            // Content and notes about this moment stay on purpose.
            AppTraces.isRestorable(name) && !prefixes.contains { SettingsStore.matches(name, $0) }
        }
        // None.
        #expect(forgotten.sorted() == [])
    }
}
