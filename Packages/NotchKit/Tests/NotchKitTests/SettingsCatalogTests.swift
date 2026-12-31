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

    /// One word finds every row that has it, and says where each one is.
    @Test func searchFiltersRows() {
        // Search for "delay".
        let hits = makeCatalog().search("delay")
        // Both rows of the Island page, and nothing else.
        #expect(hits.map(\.id) == ["island#hoverDelay", "island#closeDelay"])
        // What the first one is called.
        #expect(hits.first?.title == "Hover delay")
        // Where it is.
        #expect(hits.first?.path == ["Island"])
        // Its page's symbol.
        #expect(hits.first?.systemImage == "rectangle")
    }

    /// Every word must match; keywords and the page title count.
    @Test func searchUsesAllTermsAndKeywords() {
        // "peek" is only a keyword; "island" is only the page title.
        let hits = makeCatalog().search("island PEEK")
        // Exactly the hover row.
        #expect(hits.map(\.id) == ["island#hoverDelay"])
    }

    /// Case and accents don't matter; empty queries find nothing.
    @Test func searchFoldsAndIgnoresEmpty() {
        // The catalog.
        let catalog = makeCatalog()
        // "ouverture" without the accent and in capitals.
        #expect(catalog.search("OUVERTURE").map(\.id) == ["general#login"])
        // "a" with a grave accent typed plainly.
        #expect(catalog.search("a l'ouverture").count == 1)
        // Whitespace only.
        #expect(catalog.search("   ").isEmpty)
        // Not there.
        #expect(catalog.search("zebra").isEmpty)
    }

    /// The best match comes first, however late in the sidebar it is.
    @Test func bestMatchesComeFirst() {
        // An empty catalog.
        let catalog = SettingsCatalog()
        // One page.
        catalog.register(
            SettingsPage(
                id: "a", title: "Sounds", systemImage: "speaker", order: 0,
                rows: [
                    // Only in a keyword.
                    SettingsRow(id: "keyword", title: "Chime", keywords: ["timer"]) { Text("1") },
                    // A word of the title, after a hyphen.
                    SettingsRow(id: "inside", title: "Egg-o-timer") { Text("2") },
                    // Inside a word only.
                    SettingsRow(id: "within", title: "Multitimer") { Text("3") },
                ]))
        // A later one.
        catalog.register(
            SettingsPage(
                id: "b", title: "Timer", systemImage: "timer", order: 1,
                rows: [
                    // Only through its page.
                    SettingsRow(id: "page", title: "Color") { Text("4") },
                    // Through its heading.
                    SettingsRow(id: "heading", title: "Length", section: "Timer rings") { Text("5") },
                    // A word of the title.
                    SettingsRow(id: "word", title: "Pause the timer") { Text("6") },
                    // The beginning of the title.
                    SettingsRow(id: "start", title: "Timer length") { Text("7") },
                ]))
        // The last one.
        catalog.register(
            SettingsPage(
                id: "c", title: "Shortcuts", systemImage: "keyboard", order: 2,
                // Exactly the word.
                rows: [SettingsRow(id: "exact", title: "Timer") { Text("8") }]))
        // The page itself, the same title elsewhere, what begins with it, whole words, the heading and the keyword
        // in the order of the sidebar, parts of words, and what's merely on the page.
        #expect(
            catalog.search("timer").map(\.id) == [
                "b", "c#exact", "b#start", "a#inside", "b#word", "a#within", "a#keyword", "b#heading", "b#page",
            ])
        // More words make it narrower, and the page counts for them.
        #expect(catalog.search("tim col").map(\.id) == ["b#page"])
        // Half a word is enough, also after a hyphen.
        #expect(catalog.search("egg-o").map(\.id) == ["a#inside"])
    }

    /// A page is found by its name, once.
    @Test func pagesAreFoundOnce() {
        // Two small pages.
        let catalog = makeCatalog()
        // The page, then its rows.
        #expect(catalog.search("island").map(\.id) == ["island", "island#hoverDelay", "island#closeDelay"])
        // It says that it's a page.
        #expect(catalog.search("island").map(\.isPage) == [true, false, false])
        // A feature's page begins with a switch of the same name.
        catalog.register(
            SettingsPage(
                id: "feature.pet", title: "Pet", systemImage: "cat", order: 20,
                rows: [
                    // The switch.
                    SettingsRow(id: "enabled", title: "Pet") { Text("d") },
                    // Another row.
                    SettingsRow(id: "name", title: "Name") { Text("e") },
                ]))
        // The switch stands for the page.
        #expect(catalog.search("pet").map(\.id) == ["feature.pet#enabled", "feature.pet#name"])
        // Its name isn't said twice.
        #expect(catalog.search("pet").map(\.isPage) == [true, false])
        // The other one is somewhere.
        #expect(catalog.search("pet").last?.spoken == "Name, Pet")
    }

    /// Other languages are found by what's on screen, typed with or without accents.
    @Test func searchKnowsOtherLanguages() {
        // An empty catalog.
        let catalog = SettingsCatalog()
        // German and Arabic.
        catalog.register(
            SettingsPage(
                id: "p", title: "Töne", systemImage: "speaker", order: 0,
                rows: [
                    // An umlaut at the beginning.
                    SettingsRow(id: "de", title: "Über der Insel anzeigen", section: "Öffnen") { Text("1") },
                    // From the right.
                    SettingsRow(id: "ar", title: "إظهار في شريط القائمة") { Text("2") },
                ]))
        // Without the dots.
        #expect(catalog.search("uber").map(\.id) == ["p#de"])
        // With them.
        #expect(catalog.search("ÜBER öff").map(\.id) == ["p#de"])
        // The beginning of a word.
        #expect(catalog.search("شريط").map(\.id) == ["p#ar"])
        // The page.
        #expect(catalog.search("tone").first?.id == "p")
    }

    /// The texts are folded once, not at every letter.
    @Test func indexIsMadeOnce() {
        // Two small pages.
        let catalog = makeCatalog()
        // Nobody has searched.
        #expect(catalog.indexCount == 0)
        // Typed letter by letter, and deleted again.
        for query in ["d", "de", "del", "de", "d", "", "x"] { _ = catalog.search(query) }
        // Once.
        #expect(catalog.indexCount == 1)
        // Another page.
        catalog.register(
            SettingsPage(
                id: "late", title: "Late", systemImage: "clock", order: 5,
                rows: [SettingsRow(id: "delay", title: "Another delay") { Text("d") }]))
        // It's found too.
        #expect(catalog.search("another").map(\.id) == ["late#delay"])
        // Only that made it start over.
        #expect(catalog.indexCount == 2)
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
        #expect(SettingsPage.sections(of: page.rows).map(\.title) == [nil, "B"])
        // Row counts per group.
        #expect(SettingsPage.sections(of: page.rows).map(\.rows.count) == [1, 2])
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

    /// The arrow keys go through the results, and Return opens the chosen one.
    @Test func resultsCanBeChosen() async {
        // Somebody searches.
        let navigation = SettingsNavigation(selectedPageID: "general")
        // Two small pages.
        let catalog = makeCatalog()
        // Not yet.
        #expect(navigation.searchText == nil)
        // For this.
        navigation.query = "delay"
        // The letters come first.
        #expect(navigation.searchText == nil)
        // A moment later.
        await navigation.change?.value
        // The results show.
        #expect(navigation.searchText == "delay")
        // Both delays.
        let hits = catalog.search(navigation.query)
        // The best one is chosen.
        #expect(navigation.chosen(in: hits)?.id == "island#hoverDelay")
        // Nothing above it.
        navigation.moveChoice(by: -1, in: hits)
        // Still there.
        #expect(navigation.chosen(in: hits)?.id == "island#hoverDelay")
        // Down, and once more than there are.
        for _ in 0..<2 { navigation.moveChoice(by: 1, in: hits) }
        // The last one.
        #expect(navigation.chosen(in: hits)?.id == "island#closeDelay")
        // The same text once more.
        navigation.query = "delay"
        // That's not a new search.
        #expect(navigation.chosen(in: hits)?.id == "island#closeDelay")
        // Another letter.
        navigation.query = "dela"
        // The results on screen follow at once.
        #expect(navigation.searchText == "dela")
        // From the top.
        #expect(navigation.chosen(in: hits)?.id == "island#hoverDelay")
        // Down again.
        navigation.moveChoice(by: 1, in: hits)
        // Return.
        navigation.open(hits)
        // Its page.
        #expect(navigation.selectedPageID == "island")
        // Its row.
        #expect(navigation.targetRowID == "closeDelay")
        // The search is over, at once.
        #expect(navigation.searchText == nil)
        // Spaces aren't a search.
        navigation.query = "  "
        // The page stays.
        #expect(navigation.searchText == nil)
        // Return without results.
        navigation.open([])
        // Nothing happens.
        #expect(navigation.selectedPageID == "island")
    }

    /// Deleting the text brings the page back a moment later, but not if another word follows.
    @Test func pageWaitsForAnotherWord() async {
        // Somebody searches.
        let navigation = SettingsNavigation(selectedPageID: "general")
        // For this.
        navigation.query = "delay"
        // The results come up.
        await navigation.change?.value
        // Deleted.
        navigation.query = ""
        // They're still there.
        #expect(navigation.searchText == "delay")
        // What would bring the page back.
        let change = navigation.change
        // Another word.
        navigation.query = "hover"
        // However long that takes.
        await change?.value
        // It didn't.
        #expect(navigation.searchText == "hover")
        // Deleted, and that's it.
        navigation.query = ""
        // A moment later.
        await navigation.change?.value
        // The page.
        #expect(navigation.searchText == nil)
        // A letter, and gone again before its results came.
        navigation.query = "h"
        // What would show them.
        let results = navigation.change
        // Deleted.
        navigation.query = ""
        // However long that takes.
        await results?.value
        // The page stayed.
        #expect(navigation.searchText == nil)
    }
}
