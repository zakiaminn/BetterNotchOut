// SwiftUI provides Text for row content.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Tests for the Settings search (APP-01).
@MainActor
@Suite("Settings catalog")
struct SettingsCatalogTests {
    /// A catalog with two small pages.
    func makeCatalog() -> SettingsCatalog {
        // An empty catalog.
        let catalog = SettingsCatalog()
        // An "Island" page with two rows.
        catalog.register(
            SettingsPage(
                id: "island", title: "Island", systemImage: "rectangle", order: 10,
                rows: [
                    // Found by title and by its keyword "peek".
                    SettingsRow(id: "hoverDelay", title: "Hover delay", keywords: ["peek"]) { Text("a") },
                    // Found by title.
                    SettingsRow(id: "closeDelay", title: "Close delay") { Text("b") },
                ]))
        // A "General" page that sorts first.
        catalog.register(
            SettingsPage(
                id: "general", title: "General", systemImage: "gear", order: 0,
                rows: [
                    // Accented title to test folding.
                    SettingsRow(id: "login", title: "Ouvrir à l'ouverture de session") { Text("c") }
                ]))
        // Hand it back.
        return catalog
    }

    /// Pages sort by order.
    @Test func pagesSortByOrder() {
        // The sidebar order.
        #expect(makeCatalog().pages.map(\.id) == ["general", "island"])
    }

    /// One word finds every row containing it, grouped by page.
    @Test func searchFiltersRows() {
        // Search for "delay".
        let results = makeCatalog().search("delay")
        // Only the Island page matches.
        #expect(results.map(\.page.id) == ["island"])
        // Both of its rows match.
        #expect(results.first?.rows.map(\.id) == ["hoverDelay", "closeDelay"])
    }

    /// Every word must match; keywords and the page title count.
    @Test func searchUsesAllTermsAndKeywords() {
        // "peek" is only a keyword; "island" is only the page title.
        let results = makeCatalog().search("island PEEK")
        // Exactly the hover row.
        #expect(results.flatMap(\.rows).map(\.id) == ["hoverDelay"])
    }

    /// Case and accents don't matter; empty queries find nothing.
    @Test func searchFoldsAndIgnoresEmpty() {
        // The catalog.
        let catalog = makeCatalog()
        // "ouverture" without the accent and in capitals.
        #expect(catalog.search("OUVERTURE").flatMap(\.rows).map(\.id) == ["login"])
        // "a" with a grave accent typed plainly.
        #expect(catalog.search("a l'ouverture").count == 1)
        // Whitespace only.
        #expect(catalog.search("   ").isEmpty)
    }

    /// Rows group into sections in first-appearance order.
    @Test func sectionsGroupRows() {
        // A page with two sections.
        let page = SettingsPage(
            id: "p", title: "P", systemImage: "x", order: 0,
            rows: [
                // Untitled group.
                SettingsRow(id: "1", title: "One") { Text("1") },
                // "B" group.
                SettingsRow(id: "2", title: "Two", section: "B") { Text("2") },
                // Still "B".
                SettingsRow(id: "3", title: "Three", section: "B") { Text("3") },
            ])
        // Two groups: untitled with one row, "B" with two.
        #expect(page.sections.map(\.title) == [nil, "B"])
        // Row counts per group.
        #expect(page.sections.map(\.rows.count) == [1, 2])
    }

    /// A link can name a page, or a page and one of its rows.
    @Test func navigationGoesToRows() {
        // Somebody is searching.
        let navigation = SettingsNavigation(selectedPageID: "general")
        // For this.
        navigation.query = "delay"
        // Jump.
        navigation.go(to: "island#closeDelay")
        // The page.
        #expect(navigation.selectedPageID == "island")
        // The row.
        #expect(navigation.targetRowID == "closeDelay")
        // The search is over.
        #expect(navigation.query.isEmpty)
        // A page alone.
        navigation.go(to: "general")
        // There.
        #expect(navigation.selectedPageID == "general")
        // At its top.
        #expect(navigation.targetRowID == nil)
    }
}
