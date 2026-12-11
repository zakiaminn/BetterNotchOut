// AppKit provides NSWorkspace.
import AppKit
// NotchKit provides the settings store.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Quick search settings (HOME-09).
enum QuickSearchSettings {
    /// The engine used when no keyword is typed.
    static let defaultEngine = SettingKey<String>("quicksearch.defaultEngine", default: SearchEngines.defaultEngineID)
    /// The user's own engines as JSON (`[SearchEngine]`).
    static let customEngines = SettingKey<String>("quicksearch.customEngines", default: "")
}

/// Opens URLs. The app uses the workspace; tests record instead, so they never open anything.
@MainActor
protocol URLOpening {
    /// Opens a URL in its default app.
    /// - Parameter url: The URL.
    /// - Returns: Whether macOS accepted it.
    @discardableResult
    func open(_ url: URL) -> Bool
}

/// Opens URLs with NSWorkspace: web pages in the default browser, app links in their app.
struct WorkspaceURLOpener: URLOpening {
    /// Hands the URL to macOS.
    /// - Parameter url: The URL.
    @discardableResult
    func open(_ url: URL) -> Bool {
        // The default browser or the app that owns the scheme.
        NSWorkspace.shared.open(url)
    }
}

/// The quick search tab's state: the field and what Return will do (HOME-09).
@MainActor
@Observable
final class QuickSearchModel {
    /// What's in the field.
    var input = ""
    /// Where the default and custom engines live.
    @ObservationIgnored let settings: SettingsStore
    /// Opens the search; a recorder in tests.
    @ObservationIgnored var opener: any URLOpening
    /// The Wikipedia edition the built-in engine searches.
    @ObservationIgnored let wikipediaLanguage: String

    /// Creates the model.
    /// - Parameters:
    ///   - settings: Where the engines live.
    ///   - opener: Opens URLs.
    ///   - wikipediaLanguage: The Wikipedia edition to search.
    init(
        settings: SettingsStore, opener: any URLOpening = WorkspaceURLOpener(),
        wikipediaLanguage: String = SearchEngines.currentWikipediaLanguage
    ) {
        // Keep the store.
        self.settings = settings
        // Keep the opener.
        self.opener = opener
        // Keep the edition.
        self.wikipediaLanguage = wikipediaLanguage
    }

    /// The user's engines.
    var customEngines: [SearchEngine] {
        // Decoded from settings.
        SearchEngines.decodeCustom(settings[QuickSearchSettings.customEngines])
    }

    /// Every engine, custom first.
    var engines: [SearchEngine] {
        // Custom, then built-in.
        SearchEngines.all(
            custom: customEngines, builtIn: SearchEngines.builtIn(wikipediaLanguage: wikipediaLanguage))
    }

    /// The engine used without a keyword.
    var defaultEngine: SearchEngine? {
        // The chosen one, or DuckDuckGo if it was deleted.
        SearchEngines.engine(id: settings[QuickSearchSettings.defaultEngine], in: engines)
    }

    /// What Return will do with the field as it stands; nil while it's blank.
    var plan: SearchPlan? {
        // Every engine.
        let engines = engines
        // There's always a default while built-ins exist.
        guard let fallback = SearchEngines.engine(id: settings[QuickSearchSettings.defaultEngine], in: engines)
        else { return nil }
        // Keyword or default.
        return SearchEngines.plan(for: input, engines: engines, defaultEngine: fallback)
    }

    /// The URL Return will open, or nil while there's nothing to search.
    var url: URL? {
        // A plan with a query.
        guard let plan else { return nil }
        // Built from its template.
        return SearchEngines.url(for: plan.query, template: plan.engine.template)
    }

    /// Return: opens the search and empties the field.
    /// - Returns: Whether something was opened.
    @discardableResult
    func submit() -> Bool {
        // Only with something to search.
        guard let url else { return false }
        // Open it.
        let opened = opener.open(url)
        // Ready for the next search once it's gone.
        if opened { input = "" }
        // Report.
        return opened
    }

    /// Starts the field with an engine's keyword, so the next words search it.
    /// - Parameter engine: The engine.
    func choose(_ engine: SearchEngine) {
        // What was typed after any keyword stays.
        let query = plan?.query ?? ""
        // The keyword, a space, then the query.
        input = engine.keyword + " " + query
    }
}
