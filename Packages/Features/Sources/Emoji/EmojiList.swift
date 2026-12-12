// Foundation folds text.
import Foundation

/// One emoji and what it's found by.
struct EmojiEntry: Identifiable, Equatable, Sendable {
    /// The emoji, without a skin tone.
    let emoji: String
    /// Its name in the user's language.
    let name: String
    /// Every name, folded.
    let terms: [String]

    /// The emoji is the key.
    var id: String { emoji }
}

/// A skin tone for emoji that have one.
enum EmojiTone: String, CaseIterable, Sendable {
    /// The yellow everyone starts with.
    case standard
    /// Light.
    case light = "\u{1F3FB}"
    /// Medium light.
    case mediumLight = "\u{1F3FC}"
    /// Medium.
    case medium = "\u{1F3FD}"
    /// Medium dark.
    case mediumDark = "\u{1F3FE}"
    /// Dark.
    case dark = "\u{1F3FF}"

    /// An emoji in this tone; unchanged when it has no skin, or shows more than one person.
    /// - Parameter emoji: The emoji without a tone.
    func applied(to emoji: String) -> String {
        // As it is.
        guard self != .standard else { return emoji }
        // Its characters.
        let scalars = Array(emoji.unicodeScalars)
        // Exactly one that can have a tone: couples and families need one each.
        let bases = scalars.indices.filter { scalars[$0].properties.isEmojiModifierBase }
        // Only one.
        guard bases.count == 1, let base = bases.first, let tone = rawValue.unicodeScalars.first else { return emoji }
        // The tone goes right after it.
        var toned = scalars
        // In place of the mark that asks for color, if there's one.
        if base + 1 < toned.count, toned[base + 1] == "\u{FE0F}" { toned.remove(at: base + 1) }
        // Added.
        toned.insert(tone, at: base + 1)
        // Together again.
        return String(String.UnicodeScalarView(toned))
    }
}

/// Every emoji in a sensible order, searchable off the main thread. Pure, so it's unit-tested.
struct EmojiList: Sendable {
    /// Every emoji: faces first, flags last.
    let entries: [EmojiEntry]

    /// Sorts the system's emoji and prepares them for searching.
    /// - Parameter names: The names by emoji.
    init(_ names: [String: [String]]) {
        // Each with its place.
        entries = names.map { emoji, names in
            // What it's found by: its names and what people really type.
            (
                place: Self.place(of: emoji),
                entry: EmojiEntry(
                    emoji: emoji, name: names.first ?? "",
                    terms: (names + (Self.nicknames[emoji] ?? [])).map(Self.folded))
            )
        }
        // In order.
        .sorted { $0.place.lexicographicallyPrecedes($1.place) }
        // Without the places.
        .map(\.entry)
    }

    /// Text as it's compared.
    /// - Parameter text: The text.
    static func folded(_ text: String) -> String {
        // No case, no accents.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    /// The emoji that match, best first; every one when nothing is typed.
    /// - Parameter query: What was typed.
    func search(_ query: String) async -> [EmojiEntry] {
        // Each word typed.
        let words = Self.folded(query).split(whereSeparator: \.isWhitespace).map(String.init)
        // Nothing typed.
        guard !words.isEmpty else { return entries }
        // Those with every word, with how well.
        return entries.enumerated().compactMap { index, entry -> (entry: EmojiEntry, score: Int, index: Int)? in
            // Its best name.
            guard let score = entry.terms.compactMap({ Self.score(words, in: $0) }).max() else { return nil }
            // Matched.
            return (entry, score, index)
        }
        // Best first, then in order.
        .sorted { ($0.score, $1.index) > ($1.score, $0.index) }
        // Without the scores.
        .map(\.entry)
    }

    /// How well every word typed matches a name, or nil when one doesn't.
    /// - Parameters:
    ///   - query: The words typed.
    ///   - name: The name.
    private static func score(_ query: [String], in name: String) -> Int? {
        // Exactly it.
        if query.joined(separator: " ") == name { return 4 }
        // The name's words.
        let words = name.split { !$0.isLetter && !$0.isNumber }
        // Whole words.
        if query.allSatisfy({ part in words.contains { $0 == part } }) { return 3 }
        // Starts of words.
        if query.allSatisfy({ part in words.contains { $0.hasPrefix(part) } }) { return 2 }
        // Anywhere, for longer ones.
        return query.allSatisfy { $0.count > 2 && name.contains($0) } ? 1 : nil
    }

    /// Where an emoji goes: its group, then its place in Unicode.
    /// - Parameter emoji: The emoji.
    private static func place(of emoji: String) -> [UInt32] {
        // Its characters.
        let values = emoji.unicodeScalars.map(\.value)
        // Its first character decides the group.
        let first = values.first ?? 0
        // The first group that has it; objects and symbols otherwise.
        let group = groups.firstIndex { $0.contains { $0.contains(first) } } ?? groups.count
        // Flags come last.
        let isFlag = (0x1F1E6...0x1F1FF).contains(first) || first == 0x1F3F4 && values.count > 1
        // Group, then every character.
        return [isFlag ? 99 : UInt32(group)] + values
    }

    /// Unicode's neighborhoods in the order people look for them.
    private static let groups: [[ClosedRange<UInt32>]] = [
        // Faces.
        [
            0x1F600...0x1F64F, 0x1F910...0x1F917, 0x1F920...0x1F92F, 0x1F970...0x1F97A, 0x1FAE0...0x1FAEF,
            0x2639...0x263A,
        ],
        // Hearts.
        [0x2763...0x2764, 0x1F493...0x1F49F, 0x1F90D...0x1F90E, 0x1F9E1...0x1F9E1],
        // Hands.
        [
            0x1F440...0x1F450, 0x1F90C...0x1F90C, 0x1F90F...0x1F90F, 0x1F918...0x1F91F, 0x270A...0x270D,
            0x261D...0x261D, 0x1FAF0...0x1FAFF, 0x1F590...0x1F596,
        ],
        // People.
        [0x1F464...0x1F487, 0x1F9B0...0x1F9BF, 0x1F9CC...0x1F9DF, 0x1FAC0...0x1FAC6],
        // Animals and plants.
        [0x1F400...0x1F43F, 0x1F980...0x1F9AF, 0x1F330...0x1F344, 0x1FAB0...0x1FABF, 0x1FACE...0x1FACF],
        // Food.
        [0x1F345...0x1F37F, 0x1F950...0x1F96F, 0x1F9C0...0x1F9CB, 0x1FAD0...0x1FADF, 0x2615...0x2615],
        // Celebrations and sports.
        [0x1F380...0x1F3D3, 0x26BD...0x26BE, 0x1F93A...0x1F94F],
        // Places and travel.
        [0x1F680...0x1F6FF, 0x1F3D4...0x1F3F0, 0x1F5FA...0x1F5FF],
        // Weather and sky.
        [0x1F300...0x1F321, 0x2600...0x2604, 0x26C4...0x26C8, 0x2B50...0x2B50],
    ]

    /// What people type for some of the most used ones, when it isn't in their name.
    private static let nicknames: [String: [String]] = [
        "😂": ["lol", "laugh"], "🤣": ["lmao", "rofl", "laugh"], "😊": ["happy", "smile"], "😀": ["happy", "smile"],
        "😍": ["love"], "🥰": ["love"], "😘": ["love", "kiss"], "❤️": ["love"], "😢": ["sad"], "😭": ["sad", "sob"],
        "☹️": ["sad"], "😡": ["angry", "mad"], "😠": ["mad"], "👍": ["yes", "ok", "like", "+1"],
        "👎": ["no", "dislike", "-1"], "👌": ["ok", "perfect"], "🙏": ["thanks", "please", "pray"], "👏": ["bravo"],
        "🤷": ["shrug", "dunno"], "🤦": ["facepalm"], "🔥": ["lit", "hot"], "💯": ["100", "perfect"],
        "🎉": ["party", "congrats", "tada"], "✅": ["done", "yes", "check"], "❌": ["no", "wrong", "x"],
        "💩": ["poop", "shit"], "🤔": ["think", "hmm"], "😎": ["cool"], "😴": ["tired", "sleep"], "🤯": ["wow", "mind"],
        "👀": ["look", "watching"], "💪": ["strong", "muscle"], "🚀": ["launch", "ship"], "🙈": ["oops"],
        "🥺": ["puppy eyes", "please"], "💀": ["dead"], "☕️": ["coffee"], "🍺": ["beer"], "🤝": ["deal"],
    ]
}
