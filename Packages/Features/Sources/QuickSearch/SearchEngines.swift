// Foundation provides URL, CharacterSet and JSON coding.
import Foundation

/// A search engine: a name, the keyword that picks it and a URL template (HOME-09).
struct SearchEngine: Codable, Equatable, Identifiable, Sendable {
    /// Stable key: a fixed word for built-in engines, "custom-" and a UUID for the user's own.
    var id: String
    /// The name shown in the tab and in Settings.
    var name: String
    /// The word typed before a query to pick this engine, lowercase, such as "yt".
    var keyword: String
    /// The search URL, with "%s" where the query goes.
    var template: String

    /// Whether the user added it in Settings.
    var isCustom: Bool {
        // Custom IDs carry a prefix.
        id.hasPrefix(SearchEngines.customPrefix)
    }
}

/// What Return will do: which engine, and what it searches for.
struct SearchPlan: Equatable, Sendable {
    /// The engine that will be used.
    var engine: SearchEngine
    /// The query, without the keyword; may be empty right after "yt ".
    var query: String
    /// Whether a keyword picked the engine (rather than the default).
    var usedKeyword: Bool
}

/// Why a custom engine can't be added.
enum SearchEngineProblem: Error, Equatable, Sendable {
    /// No name.
    case missingName
    /// No keyword.
    case missingKeyword
    /// A keyword with a space in it, or starting with "!".
    case invalidKeyword
    /// The keyword already picks another engine.
    case keywordTaken(String)
    /// The template has no "%s".
    case missingPlaceholder
    /// The template isn't a URL that can be opened.
    case invalidURL

    /// A short sentence for Settings.
    var message: String {
        // One sentence per case.
        switch self {
        // No name.
        case .missingName: String(localized: "Give the engine a name.", bundle: .module)
        // No keyword.
        case .missingKeyword: String(localized: "Give the engine a keyword.", bundle: .module)
        // Bad keyword.
        case .invalidKeyword:
            String(localized: "A keyword is one word, without spaces or a leading “!”.", bundle: .module)
        // Taken.
        case .keywordTaken(let name):
            String(localized: "That keyword already searches \(name).", bundle: .module)
        // No placeholder; the placeholder itself is passed in, so the key has no "%".
        case .missingPlaceholder:
            String(localized: "Put \(SearchEngines.placeholder) in the URL where the search goes.", bundle: .module)
        // Not a URL.
        case .invalidURL:
            String(localized: "The URL should start with https:// or an app's scheme.", bundle: .module)
        }
    }
}

/// The built-in engines and the rules for keywords, templates and custom engines.
enum SearchEngines {
    /// Where the query goes in a template.
    static let placeholder = "%s"
    /// The prefix of custom engine IDs.
    static let customPrefix = "custom-"
    /// The default engine: DuckDuckGo, which doesn't profile searches.
    static let defaultEngineID = "duckduckgo"

    /// The engines that come with the app.
    /// - Parameter wikipediaLanguage: The Wikipedia edition to search, such as "en" or "fr".
    static func builtIn(wikipediaLanguage: String = "en") -> [SearchEngine] {
        // Only letters and hyphens in the edition, so a strange locale can't break the URL.
        let language =
            wikipediaLanguage.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "-") } ? wikipediaLanguage : "en"
        // In the order Settings lists them.
        return [
            // Google.
            SearchEngine(
                id: "google", name: String(localized: "Google", bundle: .module), keyword: "g",
                template: "https://www.google.com/search?q=%s"),
            // DuckDuckGo.
            SearchEngine(
                id: "duckduckgo", name: String(localized: "DuckDuckGo", bundle: .module), keyword: "d",
                template: "https://duckduckgo.com/?q=%s"),
            // Bing.
            SearchEngine(
                id: "bing", name: String(localized: "Bing", bundle: .module), keyword: "b",
                template: "https://www.bing.com/search?q=%s"),
            // Wikipedia in the user's language.
            SearchEngine(
                id: "wikipedia", name: String(localized: "Wikipedia", bundle: .module), keyword: "w",
                template: "https://\(language).wikipedia.org/wiki/Special:Search?search=%s"),
            // YouTube.
            SearchEngine(
                id: "youtube", name: String(localized: "YouTube", bundle: .module), keyword: "yt",
                template: "https://www.youtube.com/results?search_query=%s"),
            // GitHub.
            SearchEngine(
                id: "github", name: String(localized: "GitHub", bundle: .module), keyword: "gh",
                template: "https://github.com/search?q=%s"),
            // Stack Overflow.
            SearchEngine(
                id: "stackoverflow", name: String(localized: "Stack Overflow", bundle: .module), keyword: "so",
                template: "https://stackoverflow.com/search?q=%s"),
            // Apple Maps; on a Mac this link opens the Maps app.
            SearchEngine(
                id: "maps", name: String(localized: "Apple Maps", bundle: .module), keyword: "m",
                template: "https://maps.apple.com/?q=%s"),
            // Amazon.
            SearchEngine(
                id: "amazon", name: String(localized: "Amazon", bundle: .module), keyword: "a",
                template: "https://www.amazon.com/s?k=%s"),
        ]
    }

    /// The Wikipedia edition for the user's language.
    static var currentWikipediaLanguage: String {
        // The language code of the current locale, English when there's none.
        Locale.current.language.languageCode?.identifier ?? "en"
    }

    /// Reads custom engines from their stored JSON; damaged or empty JSON is no engines.
    /// - Parameter json: The stored text.
    static func decodeCustom(_ json: String) -> [SearchEngine] {
        // Nothing stored yet.
        guard !json.isEmpty else { return [] }
        // Decode, treating damaged JSON as empty.
        return (try? JSONDecoder().decode([SearchEngine].self, from: Data(json.utf8))) ?? []
    }

    /// The JSON to store for custom engines.
    /// - Parameter engines: The user's engines.
    static func encodeCustom(_ engines: [SearchEngine]) -> String {
        // None stores nothing.
        guard !engines.isEmpty else { return "" }
        // Encode; plain strings can't fail, but failing stores nothing.
        guard let data = try? JSONEncoder().encode(engines) else { return "" }
        // As text.
        return String(decoding: data, as: UTF8.self)
    }

    /// Every engine: the user's own first, so a custom keyword wins, then the built-ins.
    /// - Parameters:
    ///   - custom: The user's engines.
    ///   - builtIn: The built-in engines.
    static func all(custom: [SearchEngine], builtIn: [SearchEngine]) -> [SearchEngine] {
        // Custom first.
        custom + builtIn
    }

    /// The engine with an ID, or DuckDuckGo when it's gone (a deleted custom default).
    /// - Parameters:
    ///   - id: The engine's ID.
    ///   - engines: Every engine.
    static func engine(id: String, in engines: [SearchEngine]) -> SearchEngine? {
        // The asked-for engine, else the built-in default, else the first engine.
        engines.first { $0.id == id } ?? engines.first { $0.id == defaultEngineID } ?? engines.first
    }

    /// Works out which engine a line of input uses and what it searches for.
    ///
    /// "yt cats" searches YouTube for "cats"; "!yt cats" too. A first word that isn't a keyword,
    /// or a keyword with nothing after it, is part of the query for the default engine, except
    /// "yt " with a trailing space, which picks YouTube and waits for the query.
    /// - Parameters:
    ///   - input: What the user typed.
    ///   - engines: Every engine, custom first.
    ///   - defaultEngine: The engine for input without a keyword.
    /// - Returns: The plan, or nil for blank input.
    static func plan(for input: String, engines: [SearchEngine], defaultEngine: SearchEngine) -> SearchPlan? {
        // Leading spaces don't count.
        let text = input.drop { $0.isWhitespace }
        // Blank input has no plan.
        guard !text.isEmpty else { return nil }
        // The first space, if there is one, ends the possible keyword.
        if let space = text.firstIndex(where: \.isWhitespace) {
            // The first word, lowercased, with a "!" in front allowed.
            let word = text[..<space].lowercased()
            // Without the "!".
            let keyword = word.hasPrefix("!") ? String(word.dropFirst()) : word
            // An engine with that keyword.
            if let engine = engines.first(where: { $0.keyword == keyword }) {
                // The rest, trimmed.
                let query = text[space...].trimmingCharacters(in: .whitespacesAndNewlines)
                // That engine with that query.
                return SearchPlan(engine: engine, query: query, usedKeyword: true)
            }
        } else if text.hasPrefix("!") {
            // "!yt" on its own picks YouTube and waits for the query.
            let keyword = text.dropFirst().lowercased()
            // An engine with that keyword.
            if let engine = engines.first(where: { $0.keyword == keyword }) {
                // Nothing to search yet.
                return SearchPlan(engine: engine, query: "", usedKeyword: true)
            }
        }
        // Everything is the query for the default engine.
        return SearchPlan(
            engine: defaultEngine, query: text.trimmingCharacters(in: .whitespacesAndNewlines), usedKeyword: false)
    }

    /// The characters a query keeps as they are: RFC 3986's unreserved set. Everything else,
    /// spaces, "&", "+", "#" and non-ASCII letters included, is percent-encoded as UTF-8.
    static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// Percent-encodes a query so it can't change the URL's structure.
    /// - Parameter query: The query.
    static func encode(_ query: String) -> String? {
        // Every reserved and non-ASCII character is encoded.
        query.addingPercentEncoding(withAllowedCharacters: unreserved)
    }

    /// The URL that searches an engine for a query.
    /// - Parameters:
    ///   - query: The query; empty gives nil.
    ///   - template: The engine's template.
    static func url(for query: String, template: String) -> URL? {
        // Nothing to search.
        guard !query.isEmpty else { return nil }
        // The template must say where the query goes.
        guard template.contains(placeholder) else { return nil }
        // Encode the query.
        guard let encoded = encode(query) else { return nil }
        // Put it in every placeholder.
        let text = template.replacingOccurrences(of: placeholder, with: encoded)
        // A URL with a scheme, or nothing.
        guard let url = URL(string: text), let scheme = url.scheme, !scheme.isEmpty else { return nil }
        // Ready to open.
        return url
    }

    /// Checks a custom engine before it's added, and returns it cleaned up.
    /// - Parameters:
    ///   - name: Its name.
    ///   - keyword: Its keyword.
    ///   - template: Its URL template.
    ///   - existing: Every engine already known, built-in and custom.
    static func validate(
        name: String, keyword: String, template: String, existing: [SearchEngine]
    ) -> Result<SearchEngine, SearchEngineProblem> {
        // Trim the name.
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // Keywords are matched lowercased.
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Trim the template.
        let template = template.trimmingCharacters(in: .whitespacesAndNewlines)
        // A name is needed.
        guard !name.isEmpty else { return .failure(.missingName) }
        // So is a keyword.
        guard !keyword.isEmpty else { return .failure(.missingKeyword) }
        // One word, not starting with the "!" that's stripped when typing.
        guard !keyword.contains(where: \.isWhitespace), !keyword.hasPrefix("!") else {
            // Explain.
            return .failure(.invalidKeyword)
        }
        // Not already used.
        if let other = existing.first(where: { $0.keyword == keyword }) { return .failure(.keywordTaken(other.name)) }
        // The template must say where the query goes.
        guard template.contains(placeholder) else { return .failure(.missingPlaceholder) }
        // It must make a URL with a scheme; local files aren't searches.
        guard let url = url(for: "test", template: template), url.scheme?.lowercased() != "file" else {
            // Explain.
            return .failure(.invalidURL)
        }
        // The engine, with a fresh ID.
        return .success(
            SearchEngine(id: customPrefix + UUID().uuidString, name: name, keyword: keyword, template: template))
    }
}
