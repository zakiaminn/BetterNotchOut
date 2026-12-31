// AppKit provides windows that are never shown.
import AppKit
// The settings' store, in memory.
import NotchTestSupport
// SwiftUI provides Text for row content.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Tests for the short sidebar, the pages that aren't in it, and the way back from them.
@MainActor
@Suite("Settings groups")
struct SettingsGroupsTests {
    /// General with a page below it, and a group with a feature.
    private func makeCatalog() -> SettingsCatalog {
        // An empty catalog.
        let catalog = SettingsCatalog()
        // Listed on General.
        var about = SettingsPage(
            id: "about", title: "About", systemImage: "info", order: 90,
            rows: [SettingsRow(id: "version", title: "Version") { Text("1") }])
        // There.
        about.parentID = "general"
        // General, with a row that leads to it.
        let general = SettingsPage(
            id: "general", title: "General", systemImage: "gear", order: 0,
            rows: [
                // Its own row.
                SettingsRow(id: "login", title: "Open at login") { Text("2") },
                // The way to the other page.
                .link(to: about, section: "More"),
            ])
        // A feature's page.
        var weather = SettingsPage(
            id: "feature.weather", title: "Weather", systemImage: "cloud", order: 45,
            rows: [SettingsRow(id: "enabled", title: "Weather") { Text("3") }])
        // In a group.
        weather.parentID = "group.calendar"
        // The group.
        var group = SettingsPage(
            id: "group.calendar", title: "Calendar", systemImage: "calendar", order: 41,
            rows: [.link(to: weather, section: "")])
        // Under a heading.
        group.heading = "Features"
        // All of them, in no order.
        for page in [weather, about, group, general] { catalog.register(page) }
        // Hand it back.
        return catalog
    }

    /// The sidebar has the pages that no other page lists, under their headings.
    @Test func sidebarIsShort() {
        // Four pages.
        let catalog = makeCatalog()
        // Two of them.
        #expect(catalog.sidebar.map { $0.pages.map(\.id) } == [["general"], ["group.calendar"]])
        // The second one has a heading.
        #expect(catalog.sidebar.map(\.heading) == [nil, "Features"])
        // The others mark the one that leads to them.
        #expect(catalog.sidebarPage(for: "feature.weather")?.id == "group.calendar")
        // Themselves.
        #expect(catalog.sidebarPage(for: "general")?.id == "general")
        // Not a page.
        #expect(catalog.sidebarPage(for: "nothing") == nil)
        // One whose parent isn't there.
        var lost = SettingsPage(id: "lost", title: "Lost", systemImage: "x", order: 99, rows: [])
        // Never registered.
        lost.parentID = "gone"
        // Added.
        catalog.register(lost)
        // It isn't lost.
        #expect(catalog.sidebar.flatMap(\.pages).map(\.id) == ["general", "group.calendar", "lost"])
    }

    /// Two pages that name each other don't stop the app.
    @Test func circlesEnd() {
        // An empty catalog.
        let catalog = SettingsCatalog()
        // Each below the other.
        for (id, parent) in [("a", "b"), ("b", "a")] {
            // The page.
            var page = SettingsPage(id: id, title: id, systemImage: "x", order: 0, rows: [])
            // The other one.
            page.parentID = parent
            // Added.
            catalog.register(page)
        }
        // Some page, and no endless search for it.
        #expect(catalog.sidebarPage(for: "a") != nil)
    }

    /// A row that only leads to a page isn't found beside that page.
    @Test func linksAreFoundOnce() {
        // Four pages.
        let catalog = makeCatalog()
        // The feature's switch, not its line in the group.
        #expect(catalog.search("weather").map(\.id) == ["feature.weather#enabled"])
        // The page, and what's on it.
        #expect(catalog.search("about").map(\.id) == ["about", "about#version"])
        // The group itself.
        #expect(catalog.search("calendar").map(\.id) == ["group.calendar"])
    }

    /// Back leads to the page that was clicked on, step by step.
    @Test func backFollowsTheClicks() {
        // Four pages.
        let catalog = makeCatalog()
        // On General.
        let navigation = SettingsNavigation(selectedPageID: "general")
        // Nowhere to go back to.
        #expect(navigation.backPage(in: catalog) == nil)
        // A click on a row, on one there, and on one there.
        for place in ["about", "group.calendar", "feature.weather#enabled"] { navigation.follow(place) }
        // The page.
        #expect(navigation.selectedPageID == "feature.weather")
        // Its row.
        #expect(navigation.targetRowID == "enabled")
        // One step at a time.
        for expected in ["group.calendar", "about", "general"] {
            // Where it says it leads.
            #expect(navigation.backPage(in: catalog)?.id == expected)
            // The page that's left.
            let left = navigation.selectedPageID
            // Back.
            navigation.goBack(in: catalog)
            // There.
            #expect(navigation.selectedPageID == expected)
            // It knows which row to look for.
            #expect(navigation.leftPageID == left)
            // Nothing lights up.
            #expect(navigation.targetRowID == nil)
        }
        // At the beginning.
        #expect(navigation.backPage(in: catalog) == nil)
        // One too many.
        navigation.goBack(in: catalog)
        // Nothing happens.
        #expect(navigation.selectedPageID == "general")
    }

    /// Whoever comes from the search, the island or a link goes back to the page that lists this one.
    @Test func backKnowsTheGroup() {
        // Four pages.
        let catalog = makeCatalog()
        // On General.
        let navigation = SettingsNavigation(selectedPageID: "general")
        // Some clicks before that.
        navigation.follow("about")
        // From somewhere else.
        navigation.go(to: "feature.weather")
        // Its group, not where somebody happened to be.
        #expect(navigation.backPage(in: catalog)?.id == "group.calendar")
        // Back.
        navigation.goBack(in: catalog)
        // There.
        #expect(navigation.selectedPageID == "group.calendar")
        // That's in the sidebar.
        #expect(navigation.backPage(in: catalog) == nil)
        // A click in the sidebar.
        navigation.go(to: "general")
        // Nothing to look for.
        #expect(navigation.leftPageID == nil)
    }

    /// A window that nobody resized grows to the new size, and stays on the display.
    @Test func untouchedWindowGrows() {
        // A 14-inch MacBook Pro, without the menu bar and the Dock.
        let space = NSRect(x: 0, y: 80, width: 1512, height: 869)
        // The old size, somewhere.
        let old = NSRect(origin: NSPoint(x: 300, y: 300), size: SettingsWindowController.oldFirstSize)
        // Now.
        let grown = SettingsWindowController.fitted(old, on: space)
        // The new size.
        #expect(grown.size == SettingsWindowController.firstSize)
        // The top edge didn't move.
        #expect(grown.maxY == old.maxY)
        // Chosen by hand, also half beyond the edge.
        let own = NSRect(x: 1200, y: -100, width: 900, height: 500)
        // It stays.
        #expect(SettingsWindowController.fitted(own, on: space) == own)
        // Near the bottom.
        let low = NSRect(origin: NSPoint(x: 1000, y: 90), size: SettingsWindowController.oldFirstSize)
        // It moves up as far as it has to.
        #expect(space.contains(SettingsWindowController.fitted(low, on: space)))
        // A small display.
        let small = NSRect(x: 0, y: 40, width: 1024, height: 600)
        // As high as that.
        #expect(SettingsWindowController.fitted(old, on: small).height == 600)
        // No display at all.
        #expect(SettingsWindowController.fitted(old, on: nil).size == SettingsWindowController.firstSize)
    }

    /// The listener behind a row hears clicks on it and no others.
    @Test func clicksAreHeard() throws {
        // Never shown.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered,
            defer: false)
        // Ours to release.
        window.isReleasedWhenClosed = false
        // Closed at the end.
        defer { window.close() }
        // In a corner.
        let listener = ClickListenerView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        // How often it heard something.
        var count = 0
        // Counted.
        listener.action = { count += 1 }
        // In the window.
        window.contentView?.addSubview(listener)
        /// Clicks in the window.
        /// - Parameter point: Where.
        func click(_ point: NSPoint) throws {
            // As macOS sends it.
            let event = try #require(
                NSEvent.mouseEvent(
                    with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            // Heard or not.
            listener.hear(event)
        }
        // On it.
        try click(NSPoint(x: 50, y: 15))
        // Once.
        #expect(count == 1)
        // Beside it.
        try click(NSPoint(x: 150, y: 15))
        // Not for it.
        #expect(count == 1)
        // Gone from the window.
        listener.removeFromSuperview()
        // The same place.
        try click(NSPoint(x: 50, y: 15))
        // Nobody listens.
        #expect(count == 1)
    }

    /// The groups have different names, symbols and IDs.
    @Test func groupsDiffer() {
        // All of them.
        let groups = FeatureGroup.allCases
        // About as many as fit into the sidebar.
        #expect(groups.count <= 11)
        // Each name once.
        #expect(Set(groups.map(\.title)).count == groups.count)
        // Each symbol once.
        #expect(Set(groups.map(\.systemImage)).count == groups.count)
        // Each ID once.
        #expect(Set(groups.map(\.pageID)).count == groups.count)
        // Every symbol exists.
        for group in groups {
            // macOS knows it.
            #expect(NSImage(systemSymbolName: group.systemImage, accessibilityDescription: nil) != nil, "\(group)")
        }
    }
}
