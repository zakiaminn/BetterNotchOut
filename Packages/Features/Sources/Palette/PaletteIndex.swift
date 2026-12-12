// Foundation provides dates and JSON.
import Foundation
// NotchKit describes commands.
import NotchKit

/// A command the user ran, so the ones used often come first.
struct PaletteUse: Codable, Equatable, Sendable {
    /// The command's ID.
    var id: String
    /// How many times.
    var count: Int
    /// The last time.
    var last: Date
}

/// Remembers what was run.
enum PaletteHistory {
    /// How many commands are remembered.
    static let limit = 60

    /// The history with one more run; the oldest is forgotten past the limit.
    /// - Parameters:
    ///   - id: The command's ID.
    ///   - uses: The history.
    ///   - date: Now.
    static func adding(_ id: String, to uses: [PaletteUse], at date: Date) -> [PaletteUse] {
        // The others.
        var others = uses.filter { $0.id != id }
        // One more.
        let count = (uses.first { $0.id == id }?.count ?? 0) + 1
        // First.
        others.insert(PaletteUse(id: id, count: count, last: date), at: 0)
        // Not forever.
        return Array(others.prefix(limit))
    }

    /// How much a command's past lifts it, from 0 to 0.2: often and lately is most.
    /// - Parameters:
    ///   - use: Its history, if any.
    ///   - date: Now.
    static func boost(for use: PaletteUse?, at date: Date) -> Double {
        // Never run.
        guard let use else { return 0 }
        // Halves every week.
        let age = max(0, date.timeIntervalSince(use.last)) / (7 * 86_400)
        // Ten runs are as good as a hundred.
        return 0.2 * min(1, 0.4 + Double(use.count) * 0.06) * pow(0.5, age)
    }
}

/// Every command's name, ready to be searched on another thread while typing.
struct PaletteIndex: Sendable {
    /// One command's searchable text.
    struct Entry: Sendable {
        /// The command's ID.
        let id: String
        /// Its title, folded.
        let title: String
        /// Its other words, folded.
        let words: [String]
        /// How likely this kind of thing is wanted.
        let weight: Double
        /// How much its past lifts it.
        let boost: Double
    }

    /// Every command, in the registry's order.
    let entries: [Entry]

    /// Prepares the commands.
    /// - Parameters:
    ///   - commands: Every command.
    ///   - uses: What was run before.
    ///   - date: Now.
    @MainActor init(_ commands: [IslandCommand], uses: [PaletteUse], at date: Date) {
        // By ID.
        let history = Dictionary(uses.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Each one.
        entries = commands.map { command in
            // Folded once, not on every key.
            Entry(
                id: command.id, title: FuzzyMatch.folded(command.title),
                words: command.keywords.map(FuzzyMatch.folded), weight: Self.weight(of: command.section),
                boost: PaletteHistory.boost(for: history[command.id], at: date))
        }
    }

    /// How likely a kind of thing is wanted when two names match equally well.
    /// - Parameter section: The kind.
    static func weight(of section: CommandSection) -> Double {
        // By kind.
        switch section {
        // What palettes are mostly for.
        case .apps: 1
        // The app's own actions and tabs.
        case .actions, .tabs: 0.98
        // The user's own things.
        case .links, .snippets: 0.95
        // Found by name in their own list.
        case .files: 0.85
        // Hundreds of rows, rarely the one meant.
        case .settings: 0.75
        }
    }

    /// The best commands for what was typed, best first.
    /// - Parameters:
    ///   - query: What was typed.
    ///   - limit: The most to give back.
    func search(_ query: String, limit: Int) async -> [String] {
        // Compared without case or accents.
        let query = FuzzyMatch.folded(query)
        // Each that matches.
        let scored = entries.enumerated().compactMap { index, entry -> (id: String, score: Double, index: Int)? in
            // By title, or a little less by its other words.
            let title = FuzzyMatch.score(query, in: entry.title)
            // The best other word.
            let word = entry.words.compactMap { FuzzyMatch.score(query, in: $0) }.max().map { $0 * 0.8 }
            // Neither.
            guard let best = [title, word].compactMap(\.self).max() else { return nil }
            // With its kind and past.
            return (entry.id, best * entry.weight + entry.boost, index)
        }
        // Best first; equal ones keep their order.
        return scored.sorted { ($0.score, $1.index) > ($1.score, $0.index) }.prefix(limit).map(\.id)
    }

    /// What to show before anything is typed: what was used most and latest.
    /// - Parameter limit: The most to give back.
    func favorites(limit: Int) -> [String] {
        // Only ones with a past.
        entries.filter { $0.boost > 0 }.sorted { $0.boost > $1.boost }.prefix(limit).map(\.id)
    }
}
