// Foundation provides regular expressions and files.
import Foundation
// NotchUI provides the motion the island's services carry.
import NotchUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The umbrella, which knows every feature.
@testable import Features
// The settings window's catalog.
@testable import NotchKit

/// Checks that apply to every page in the settings window (APP-01).
@MainActor
@Suite("Settings pages")
struct SettingsPagesTests {
    /// The real pages of every feature and of the app itself, over throwaway settings.
    /// - Returns: The catalog the window would show.
    private func makeCatalog() -> SettingsCatalog {
        // Throwaway settings.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // Nothing granted.
        let permissions = PermissionsCenter()
        // An empty tab bar.
        let tabs = TabRegistry()
        // Every feature, none of them running.
        let registry = FeatureRegistry(
            featureTypes: BuiltInFeatures.all(), settings: settings, permissions: permissions, tabs: tabs)
        // The island's services.
        let island = IslandServices(
            settings: settings, motion: MotionSystem(), tabs: tabs, buttons: HeaderButtonRegistry(),
            status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // Everything the pages read.
        let services = CoreSettingsServices(
            settings: settings, features: registry, permissions: permissions, loginItem: LoginItemController(),
            island: island, displays: DisplayDirectory())
        // An empty catalog.
        let catalog = SettingsCatalog()
        // The app's pages.
        CoreSettingsPages.register(in: catalog, services: services)
        // The features' pages.
        FeatureSettingsPages.register(in: catalog, services: services)
        // Ready.
        return catalog
    }

    /// A link to "page#row" has to mean one row.
    @Test func everyRowHasItsOwnPlace() {
        // The real pages.
        let pages = makeCatalog().pages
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

    /// Every setting a feature has can be put back by a page, or is something the user made.
    @Test func everySettingCanBeRestored() throws {
        // How the names on all pages begin.
        let prefixes = makeCatalog().pages.flatMap(\.settingPrefixes)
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
