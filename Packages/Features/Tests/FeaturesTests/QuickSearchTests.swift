// Foundation provides URL and UserDefaults.
import Foundation
// NotchKit provides the settings store.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import QuickSearch

/// Records URLs instead of opening them, so tests never open a browser.
@MainActor
final class QuickSearchRecordingOpener: URLOpening {
    /// Every URL asked for, in order.
    var opened: [URL] = []

    /// Records the URL and reports success.
    /// - Parameter url: The URL.
    @discardableResult
    func open(_ url: URL) -> Bool {
        // Remember it.
        opened.append(url)
        // Pretend macOS accepted it.
        return true
    }
}

/// Tests for quick search (HOME-09): keywords, encoding, templates and custom engines.
@MainActor
@Suite("Quick search")
struct QuickSearchTests {
    /// The built-in engines with English Wikipedia.
    let engines = SearchEngines.builtIn(wikipediaLanguage: "en")

    /// The built-in default engine.
    var duckDuckGo: SearchEngine {
        // Looked up by ID; the list always has it.
        engines.first { $0.id == "duckduckgo" } ?? engines[0]
    }

    /// The plan for some input with the built-in engines.
    /// - Parameter input: What the user typed.
    func plan(_ input: String) -> SearchPlan? {
        // DuckDuckGo is the default.
        SearchEngines.plan(for: input, engines: engines, defaultEngine: duckDuckGo)
    }

    /// A throwaway defaults domain, so tests never touch real settings.
    /// - Parameter name: A per-test suffix.
    func makeSettings(_ name: String) -> SettingsStore {
        // A unique suite name.
        let suiteName = "QuickSearchTests.\(name).\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // A store over it.
        return SettingsStore(defaults: defaults)
    }

    /// Every built-in engine has a unique keyword and a template with a placeholder.
    @Test func builtInsAreWellFormed() {
        // Nine engines.
        #expect(engines.count == 9)
        // Unique keywords.
        #expect(Set(engines.map(\.keyword)).count == engines.count)
        // Unique IDs.
        #expect(Set(engines.map(\.id)).count == engines.count)
        // The keywords from the PRD.
        #expect(engines.map(\.keyword) == ["g", "d", "b", "w", "yt", "gh", "so", "m", "a"])
        // Every template has "%s" and makes an https URL.
        for engine in engines {
            // The placeholder.
            #expect(engine.template.contains("%s"), "\(engine.id)")
            // A real URL.
            #expect(SearchEngines.url(for: "x", template: engine.template)?.scheme == "https", "\(engine.id)")
        }
        // None of them is custom.
        #expect(!engines.contains { $0.isCustom })
        // The default is DuckDuckGo.
        #expect(SearchEngines.defaultEngineID == "duckduckgo")
    }

    /// A keyword and a space pick the engine; the rest is the query.
    @Test func keywordParsing() {
        // YouTube.
        #expect(plan("yt cats")?.engine.id == "youtube")
        // Its query.
        #expect(plan("yt cats")?.query == "cats")
        // A keyword picked it.
        #expect(plan("yt cats")?.usedKeyword == true)
        // Keywords ignore case.
        #expect(plan("GH swift-format")?.engine.id == "github")
        // A "!" in front works too.
        #expect(plan("!w Ada Lovelace")?.engine.id == "wikipedia")
        // And keeps the query.
        #expect(plan("!w Ada Lovelace")?.query == "Ada Lovelace")
        // Spaces inside the query are kept; around it they're trimmed.
        #expect(plan("  so   swift  async  ")?.query == "swift  async")
        // A first word that isn't a keyword is part of the query.
        #expect(plan("swift async")?.engine.id == "duckduckgo")
        // All of it.
        #expect(plan("swift async")?.query == "swift async")
        // Not chosen by keyword.
        #expect(plan("swift async")?.usedKeyword == false)
        // A keyword alone, without a space, is a search for that word.
        #expect(plan("yt")?.engine.id == "duckduckgo")
        // With a space, it picks the engine and waits.
        #expect(plan("yt ")?.engine.id == "youtube")
        // With nothing to search yet.
        #expect(plan("yt ")?.query == "")
        // "!yt" alone also picks it.
        #expect(plan("!yt")?.engine.id == "youtube")
        // An unknown bang goes to the default engine as typed.
        #expect(plan("!zz cats")?.query == "!zz cats")
        // Blank input has no plan.
        #expect(plan("   ") == nil)
    }

    /// Queries are percent-encoded so they can't change the URL.
    @Test func percentEncoding() {
        // Spaces become %20, not "+".
        #expect(SearchEngines.encode("swift testing") == "swift%20testing")
        // Reserved characters are encoded.
        #expect(SearchEngines.encode("c++ & c#") == "c%2B%2B%20%26%20c%23")
        // So are "=", "?" and "/".
        #expect(SearchEngines.encode("a=b?c/d") == "a%3Db%3Fc%2Fd")
        // A percent sign itself.
        #expect(SearchEngines.encode("100%") == "100%25")
        // Non-ASCII letters as UTF-8.
        #expect(SearchEngines.encode("café") == "caf%C3%A9")
        // Other scripts too.
        #expect(SearchEngines.encode("日本") == "%E6%97%A5%E6%9C%AC")
        // Unreserved characters stay.
        #expect(SearchEngines.encode("a-b_c.d~e") == "a-b_c.d~e")
    }

    /// Templates put the encoded query wherever "%s" is.
    @Test func templates() {
        // A simple template.
        #expect(
            SearchEngines.url(for: "swift testing", template: "https://example.com/?q=%s")?.absoluteString
                == "https://example.com/?q=swift%20testing")
        // A query that tries to add a parameter stays inside its own.
        #expect(
            SearchEngines.url(for: "x&admin=1", template: "https://example.com/?q=%s")?.absoluteString
                == "https://example.com/?q=x%26admin%3D1")
        // Every placeholder is filled.
        #expect(
            SearchEngines.url(for: "a b", template: "https://example.com/%s?again=%s")?.absoluteString
                == "https://example.com/a%20b?again=a%20b")
        // An app scheme works.
        #expect(SearchEngines.url(for: "milk", template: "things:///search?query=%s")?.scheme == "things")
        // An empty query has no URL.
        #expect(SearchEngines.url(for: "", template: "https://example.com/?q=%s") == nil)
        // Nor does a template without a placeholder.
        #expect(SearchEngines.url(for: "x", template: "https://example.com/") == nil)
        // Nor one without a scheme.
        #expect(SearchEngines.url(for: "x", template: "example.com/?q=%s") == nil)
        // The YouTube engine's URL.
        let youtube = engines.first { $0.id == "youtube" }
        // Searches for cats.
        #expect(
            youtube.flatMap { SearchEngines.url(for: "cats", template: $0.template) }?.absoluteString
                == "https://www.youtube.com/results?search_query=cats")
        // Wikipedia follows the language it's given.
        let french = SearchEngines.builtIn(wikipediaLanguage: "fr").first { $0.id == "wikipedia" }
        // The French edition.
        #expect(french?.template.hasPrefix("https://fr.wikipedia.org/") == true)
        // A strange language code falls back to English.
        let odd = SearchEngines.builtIn(wikipediaLanguage: "x/y").first { $0.id == "wikipedia" }
        // English.
        #expect(odd?.template.hasPrefix("https://en.wikipedia.org/") == true)
    }

    /// Custom engines are checked before they're added.
    @Test func validation() {
        // A good one.
        let result = SearchEngines.validate(
            name: " Swift Forums ", keyword: "SF", template: "https://forums.swift.org/search?q=%s", existing: engines)
        // Accepted and cleaned up.
        if case .success(let engine) = result {
            // Trimmed name.
            #expect(engine.name == "Swift Forums")
            // Lowercased keyword.
            #expect(engine.keyword == "sf")
            // Marked custom.
            #expect(engine.isCustom)
        } else {
            // Should have worked.
            Issue.record("expected a valid engine, got \(result)")
        }
        // No name.
        #expect(failure(name: "", keyword: "x", template: "https://e.com/?q=%s") == .missingName)
        // No keyword.
        #expect(failure(name: "X", keyword: " ", template: "https://e.com/?q=%s") == .missingKeyword)
        // Two words.
        #expect(failure(name: "X", keyword: "a b", template: "https://e.com/?q=%s") == .invalidKeyword)
        // A leading "!".
        #expect(failure(name: "X", keyword: "!x", template: "https://e.com/?q=%s") == .invalidKeyword)
        // Taken by a built-in, whatever the case.
        #expect(failure(name: "X", keyword: "YT", template: "https://e.com/?q=%s") == .keywordTaken("YouTube"))
        // No placeholder.
        #expect(failure(name: "X", keyword: "x", template: "https://e.com/") == .missingPlaceholder)
        // No scheme.
        #expect(failure(name: "X", keyword: "x", template: "e.com/?q=%s") == .invalidURL)
        // Local files aren't searches.
        #expect(failure(name: "X", keyword: "x", template: "file:///tmp/%s") == .invalidURL)
    }

    /// The problem a custom engine has, or nil when it's fine.
    /// - Parameters:
    ///   - name: Its name.
    ///   - keyword: Its keyword.
    ///   - template: Its template.
    func failure(name: String, keyword: String, template: String) -> SearchEngineProblem? {
        // Validate against the built-ins.
        let result = SearchEngines.validate(name: name, keyword: keyword, template: template, existing: engines)
        // The problem.
        if case .failure(let problem) = result { return problem }
        // Fine.
        return nil
    }

    /// Custom engines round-trip through JSON and win over built-ins.
    @Test func customEngines() {
        // A custom engine.
        let mine = SearchEngine(
            id: "custom-1", name: "Mine", keyword: "mine", template: "https://example.com/?q=%s")
        // Through JSON and back.
        #expect(SearchEngines.decodeCustom(SearchEngines.encodeCustom([mine])) == [mine])
        // Nothing stores nothing.
        #expect(SearchEngines.encodeCustom([]).isEmpty)
        // Damaged JSON is no engines.
        #expect(SearchEngines.decodeCustom("[{").isEmpty)
        // A custom engine reusing "g" (say, from an older version) wins.
        let override = SearchEngine(id: "custom-2", name: "Mine", keyword: "g", template: "https://e.com/?q=%s")
        // Custom first.
        let all = SearchEngines.all(custom: [override], builtIn: engines)
        // "g" picks it.
        #expect(
            SearchEngines.plan(for: "g x", engines: all, defaultEngine: duckDuckGo)?.engine.id == "custom-2")
        // A deleted default falls back to DuckDuckGo.
        #expect(SearchEngines.engine(id: "custom-gone", in: all)?.id == "duckduckgo")
    }

    /// The model opens the right URL through the opener and empties the field.
    @Test func modelOpensThroughOpener() {
        // Fresh settings.
        let settings = makeSettings("model")
        // A recorder instead of the browser.
        let opener = QuickSearchRecordingOpener()
        // The model.
        let model = QuickSearchModel(settings: settings, opener: opener, wikipediaLanguage: "en")
        // Nothing typed: Return does nothing.
        #expect(!model.submit())
        // A keyword search.
        model.input = "gh swift format"
        // Return.
        #expect(model.submit())
        // GitHub was opened with the encoded query.
        #expect(opener.opened.map(\.absoluteString) == ["https://github.com/search?q=swift%20format"])
        // The field is empty again.
        #expect(model.input.isEmpty)
        // A keyword without a query doesn't open anything.
        model.input = "yt "
        // Nothing.
        #expect(!model.submit())
        // Still one URL.
        #expect(opener.opened.count == 1)
        // Google as the default.
        settings[QuickSearchSettings.defaultEngine] = "google"
        // A plain search.
        model.input = "weather"
        // Uses it.
        #expect(model.plan?.engine.id == "google")
        // Choosing an engine keeps the query and adds its keyword.
        if let wikipedia = model.engines.first(where: { $0.id == "wikipedia" }) {
            // Choose it.
            model.choose(wikipedia)
            // The keyword in front.
            #expect(model.input == "w weather")
        }
        // A custom engine saved in settings is used.
        settings[QuickSearchSettings.customEngines] = SearchEngines.encodeCustom([
            SearchEngine(id: "custom-1", name: "Docs", keyword: "doc", template: "https://docs.example.com/?q=%s")
        ])
        // With its keyword.
        model.input = "doc layout"
        // Return.
        model.submit()
        // Opened.
        #expect(opener.opened.last?.absoluteString == "https://docs.example.com/?q=layout")
    }
}
