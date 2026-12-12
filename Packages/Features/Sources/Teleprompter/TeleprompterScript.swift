import Foundation

/// One block of a script: a heading, a bullet or a paragraph.
struct ScriptParagraph: Identifiable, Equatable, Sendable {
    /// What kind of block.
    enum Kind: Equatable, Sendable {
        /// A "#" heading.
        case heading
        /// A "-", "*" or "1." item.
        case bullet
        /// Running text.
        case text
    }

    /// Its position in the script.
    let id: Int
    /// Its kind.
    let kind: Kind
    /// Its text, with inline Markdown (bold, italics, links) still in it.
    let markdown: String
    /// The index of its first spoken word in the script's word list.
    let firstWord: Int
    /// How many spoken words it has.
    let wordCount: Int

    /// Whether a word index falls in this block.
    /// - Parameter word: The index.
    func contains(word: Int) -> Bool {
        // Within its range.
        word >= firstWord && word < firstWord + wordCount
    }
}

/// A Markdown script split into blocks and words.
struct TeleprompterScript: Equatable, Sendable {
    /// The blocks, top to bottom.
    let paragraphs: [ScriptParagraph]
    /// Every spoken word, normalized for matching, in order.
    let words: [String]

    /// Parses a script. Blank lines separate paragraphs; "#" lines are headings; "-", "*" and "1." lines are bullets.
    /// - Parameter text: The Markdown.
    init(_ text: String) {
        // Blocks found so far.
        var blocks: [(ScriptParagraph.Kind, String)] = []
        // Lines of the paragraph being gathered.
        var pending: [String] = []
        // Ends the paragraph being gathered.
        func flush() {
            // Something gathered.
            if !pending.isEmpty { blocks.append((.text, pending.joined(separator: " "))) }
            // Fresh.
            pending = []
        }
        // Each line.
        for raw in text.components(separatedBy: .newlines) {
            // Without surrounding spaces.
            let line = raw.trimmingCharacters(in: .whitespaces)
            // A blank line ends a paragraph.
            if line.isEmpty {
                // Ended.
                flush()
            } else if let heading = Self.strip(heading: line) {
                // A heading stands alone.
                flush()
                // Added.
                blocks.append((.heading, heading))
            } else if let item = Self.strip(bullet: line) {
                // A bullet stands alone.
                flush()
                // Added.
                blocks.append((.bullet, item))
            } else {
                // Part of a paragraph.
                pending.append(line)
            }
        }
        // The last paragraph.
        flush()
        // Words so far.
        var words: [String] = []
        // Blocks with their word ranges.
        var paragraphs: [ScriptParagraph] = []
        // Each block.
        for (index, block) in blocks.enumerated() {
            // Its spoken words.
            let blockWords = Self.words(in: Self.plain(block.1))
            // Recorded.
            paragraphs.append(
                ScriptParagraph(
                    id: index, kind: block.0, markdown: block.1, firstWord: words.count, wordCount: blockWords.count))
            // Added to the list.
            words += blockWords
        }
        // Kept.
        self.paragraphs = paragraphs
        // Kept.
        self.words = words
    }

    /// The paragraph holding a word.
    /// - Parameter word: The word's index.
    func paragraph(containing word: Int) -> ScriptParagraph? {
        // The first that holds it.
        paragraphs.first { $0.contains(word: word) }
    }

    /// A heading's text without its hashes, or nil if the line isn't one.
    /// - Parameter line: The line.
    static func strip(heading line: String) -> String? {
        // Leading hashes.
        let hashes = line.prefix { $0 == "#" }.count
        // One to six, then a space.
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        // The rest.
        return line.dropFirst(hashes + 1).trimmingCharacters(in: .whitespaces)
    }

    /// A list item's text without its marker, or nil if the line isn't one.
    /// - Parameter line: The line.
    static func strip(bullet line: String) -> String? {
        // "- " and "* ".
        if line.hasPrefix("- ") || line.hasPrefix("* ") { return String(line.dropFirst(2)) }
        // "1. " and the like.
        let digits = line.prefix { $0.isNumber }
        // Numbered.
        if !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") {
            return String(line.dropFirst(digits.count + 2))
        }
        // Not a list item.
        return nil
    }

    /// Inline Markdown reduced to its plain words.
    /// - Parameter markdown: The text.
    static func plain(_ markdown: String) -> String {
        // Parsed inline (links keep their words, markers go).
        guard
            let parsed = try? AttributedString(
                markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        else { return markdown }
        // The characters.
        return String(parsed.characters)
    }

    /// Words normalized for matching against speech: lowercase, no accents, letters and digits only.
    /// - Parameter text: Plain text.
    static func words(in text: String) -> [String] {
        // Split on spaces and dashes.
        text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—/")))
            // Each normalized.
            .map(normalize)
            // Empty ones dropped.
            .filter { !$0.isEmpty }
    }

    /// One word normalized.
    /// - Parameter word: The word.
    static func normalize(_ word: String) -> String {
        // Lowercase, without accents.
        let folded = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
        // Letters and digits only.
        return String(folded.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
}

/// Follows a speaker through a script from what speech recognition hears.
struct ScriptFollower: Sendable {
    /// The script's words.
    let words: [String]
    /// The index of the next word expected.
    private(set) var position = 0
    /// How far back a match may jump.
    static let lookBehind = 6
    /// How far ahead a match may jump.
    static let lookAhead = 40

    /// Creates a follower at the start of a script.
    /// - Parameter words: The script's words.
    init(words: [String]) {
        // Kept.
        self.words = words
    }

    /// Moves to the start.
    mutating func reset() {
        // The top.
        position = 0
    }

    /// Updates the position from the last words heard.
    /// - Parameter heard: The latest words recognized, oldest first (a few is enough).
    /// - Returns: The index of the last word matched, if the position moved.
    @discardableResult
    mutating func hear(_ heard: [String]) -> Int? {
        // Normalized, the last six.
        let spoken = Array(heard.map(TeleprompterScript.normalize).filter { !$0.isEmpty }.suffix(6))
        // Nothing to match.
        guard !spoken.isEmpty, !words.isEmpty else { return nil }
        // The best end word and its score.
        var best: (end: Int, score: Int, distance: Int)?
        // The window to search.
        let low = max(0, position - Self.lookBehind)
        // Its end.
        let high = min(words.count - 1, position + Self.lookAhead)
        // Nothing left to match.
        guard low <= high else { return nil }
        // Each candidate end word.
        for end in low...high {
            // Only ends that match the last word heard.
            guard words[end] == spoken[spoken.count - 1] else { continue }
            // How many heard words line up behind it.
            let score = Self.score(spoken: spoken, endingAt: end, in: words)
            // How far it is from where we were.
            let distance = abs(end - (position - 1))
            // Better score, or as good and nearer.
            if best == nil || score > best?.score ?? 0 || (score == best?.score && distance < best?.distance ?? .max) {
                // Kept.
                best = (end, score, distance)
            }
        }
        // A match that's believable: two words, or one right where we are.
        guard let best, best.score >= min(2, spoken.count) || best.distance <= 1 else { return nil }
        // Moved past it.
        position = best.end + 1
        // The word matched.
        return best.end
    }

    /// How many heard words, read backwards, match the script read backwards from a word (one skip allowed each way).
    /// - Parameters:
    ///   - spoken: The heard words.
    ///   - end: The script word aligned with the last heard word.
    ///   - words: The script.
    static func score(spoken: [String], endingAt end: Int, in words: [String]) -> Int {
        // Matches.
        var score = 0
        // The heard word.
        var heard = spoken.count - 1
        // The script word.
        var script = end
        // Until either runs out.
        while heard >= 0 && script >= 0 {
            // A match.
            if spoken[heard] == words[script] {
                // Counted.
                score += 1
                // Both step back.
                heard -= 1
                // Script too.
                script -= 1
            } else if script > 0 && spoken[heard] == words[script - 1] {
                // A script word was skipped by the speaker.
                script -= 1
            } else {
                // A heard word isn't in the script (a filler, a misrecognition).
                heard -= 1
            }
        }
        // Done.
        return score
    }
}
