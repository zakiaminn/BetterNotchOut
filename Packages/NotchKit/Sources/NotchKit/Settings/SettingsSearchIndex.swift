// Foundation provides text folding and searching.
import Foundation

/// One line among the search's results: what a setting is called and where it is. Never the setting's control: with
/// a few hundred results, building those kept the app busy for seconds.
public struct SettingsSearchHit: Identifiable, Equatable, Sendable {
    /// Where it leads, as `SettingsNavigation.go(to:)` takes it: "island#hoverOpenDelay", or "island" for a page.
    public let id: String
    /// What it's called.
    public let title: String
    /// Its page and the heading it's under, if it has one; empty for a page itself.
    public let path: [String]
    /// The page's symbol.
    public let systemImage: String
}

/// Everything the settings can be found by, folded once, so that a letter in the search field costs next to nothing.
struct SettingsSearchIndex {
    /// Folded words that belong together, such as a title.
    private struct Words {
        /// All of it.
        let text: String
        /// What each word begins with: "wi-fi name" has "wi-fi", "wi", "fi" and "name".
        let words: [String]

        /// Folds words.
        /// - Parameter parts: The texts, which can have several words each.
        init(_ parts: [String]) {
            // One text, folded the way the typed one is; without a bridge to Foundation it compares much faster.
            var text = SettingsCatalog.fold(parts.joined(separator: " "))
            // In one piece.
            text.makeContiguousUTF8()
            // Kept.
            self.text = text
            // As they're typed.
            let spaced = text.split(whereSeparator: \.isWhitespace)
            // And the parts of "wi-fi" and "(beta)".
            let bare = text.split { !$0.isLetter && !$0.isNumber }
            // Each one once.
            words = Set(spaced + bare).map(String.init)
        }

        /// How well a word fits.
        /// - Parameter term: What was typed, folded.
        /// - Returns: 0 at the beginning of a word, 1 anywhere else, nil if it isn't in here.
        func distance(to term: String) -> Int? {
            // "del" in "hover delay".
            if words.contains(where: { $0.hasPrefix(term) }) { return 0 }
            // "elay" in it.
            return text.contains(term) ? 1 : nil
        }
    }

    /// One thing that can be found.
    private struct Entry {
        /// What's shown for it.
        let hit: SettingsSearchHit
        /// Its title.
        let title: Words
        /// Its heading and its keywords.
        let extras: Words
        /// Its page's title.
        let page: Words
        /// Whether it goes by the page's name: the page itself, or the switch of the page's feature.
        let isNamedLikePage: Bool

        /// How well it fits; lower is better.
        /// - Parameters:
        ///   - terms: The typed words, folded.
        ///   - phrase: All of them, separated by single spaces.
        /// - Returns: nil unless every word is in here somewhere.
        func rank(_ terms: [String], phrase: String) -> Int? {
            // Added up.
            var sum = 0
            // Each word.
            for term in terms {
                // The title counts most.
                if let distance = title.distance(to: term) {
                    // 0 or 1.
                    sum += distance
                } else if let distance = extras.distance(to: term) {
                    // 2 or 3.
                    sum += 2 + distance
                } else if let distance = page.distance(to: term) {
                    // 4 or 5: everything on that page fits as well.
                    sum += 4 + distance
                } else {
                    // Every word has to be somewhere.
                    return nil
                }
            }
            // Exactly what was typed comes before everything.
            if title.text == phrase { return -2 }
            // Then what begins with it.
            return title.text.hasPrefix(phrase) ? -1 : sum
        }
    }

    /// In the order of the pages and of each page's rows.
    private let entries: [Entry]

    /// Folds everything the pages can be found by.
    /// - Parameter pages: The pages, in their order.
    init(pages: [SettingsPage]) {
        // Page after page.
        entries = pages.flatMap { page in
            // The same for all of its rows.
            let pageWords = Words([page.title])
            // Its rows; one that only leads to another page would be there twice.
            let rows = page.rows.filter { !$0.isLink }.map { row in
                // Found by the title, the heading, the keywords and the page.
                Entry(
                    hit: SettingsSearchHit(
                        id: "\(page.id)#\(row.id)", title: row.title,
                        path: [page.title] + [row.section].compactMap { $0 }, systemImage: page.systemImage),
                    title: Words([row.title]), extras: Words([row.section].compactMap { $0 } + row.keywords),
                    page: pageWords, isNamedLikePage: row.title == page.title)
            }
            // A feature's page begins with a switch that has the page's name; a second line for it would only be in
            // the way.
            if rows.contains(where: \.isNamedLikePage) { return rows }
            // The page itself.
            let own = Entry(
                hit: SettingsSearchHit(id: page.id, title: page.title, path: [], systemImage: page.systemImage),
                title: pageWords, extras: Words([]), page: pageWords, isNamedLikePage: true)
            // Before its rows.
            return [own] + rows
        }
    }

    /// Everything that has all the typed words, the best first.
    /// - Parameter query: What was typed.
    func search(_ query: String) -> [SettingsSearchHit] {
        // Folded words.
        let terms = SettingsCatalog.fold(query).split(whereSeparator: \.isWhitespace).map { word in
            // Without a bridge to Foundation, like the texts.
            var term = String(word)
            // In one piece.
            term.makeContiguousUTF8()
            // Ready.
            return term
        }
        // Nothing typed, nothing found.
        guard !terms.isEmpty else { return [] }
        // As a title would have it.
        let phrase = terms.joined(separator: " ")
        // What fits, with how well and where it was.
        let found = entries.enumerated().compactMap { position, entry in
            // Between equals, what's named like its page comes first.
            entry.rank(terms, phrase: phrase).map {
                (hit: entry.hit, order: ($0, entry.isNamedLikePage ? 0 : 1, position))
            }
        }
        // The best first, and otherwise the order of the settings.
        return found.sorted { $0.order < $1.order }.map(\.hit)
    }
}
