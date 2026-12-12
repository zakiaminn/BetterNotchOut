// Foundation provides Date, UUID, URL and JSON.
import Foundation

/// One identified song.
struct SongMatch: Identifiable, Equatable, Codable, Sendable {
    /// Where the answer came from.
    enum Source: String, Codable, Sendable {
        /// The user's Shortcut (the system's music recognition).
        case shortcut
        /// An AcoustID lookup.
        case acoustID
    }

    /// A stable key.
    let id: UUID
    /// The song's title.
    let title: String
    /// Its artist, if known.
    let artist: String?
    /// Its album, if known.
    let album: String?
    /// When it was identified.
    let date: Date
    /// How.
    let source: Source

    /// Creates a match.
    /// - Parameters:
    ///   - id: A key (new by default).
    ///   - title: The title.
    ///   - artist: The artist.
    ///   - album: The album.
    ///   - date: When.
    ///   - source: How.
    init(id: UUID = UUID(), title: String, artist: String?, album: String? = nil, date: Date, source: Source) {
        // Each field.
        self.id = id
        // Title.
        self.title = title
        // Artist.
        self.artist = artist
        // Album.
        self.album = album
        // Date.
        self.date = date
        // Source.
        self.source = source
    }

    /// "Title — Artist", or just the title.
    var line: String {
        // With the artist when known.
        artist.map { "\(title) — \($0)" } ?? title
    }
}

/// The listening history (newest first, at most 500) and the bookmarked songs (kept until
/// removed). Stored as JSON on this Mac only.
struct SongLibrary: Equatable, Codable, Sendable {
    /// History's cap.
    static let historyLimit = 500

    /// Identified songs, newest first.
    private(set) var history: [SongMatch] = []
    /// Bookmarked songs, newest first.
    private(set) var bookmarks: [SongMatch] = []

    /// Adds a song to the top of the history, trimming the oldest past the cap.
    /// - Parameter match: The song.
    mutating func add(_ match: SongMatch) {
        // On top.
        history.insert(match, at: 0)
        // Trim.
        if history.count > Self.historyLimit { history.removeLast(history.count - Self.historyLimit) }
    }

    /// Whether a song is bookmarked.
    /// - Parameter id: The song.
    func isBookmarked(_ id: UUID) -> Bool {
        // In the list.
        bookmarks.contains { $0.id == id }
    }

    /// Bookmarks a song from the history, or removes its bookmark.
    /// - Parameter id: The song.
    mutating func toggleBookmark(_ id: UUID) {
        // Bookmarked: remove.
        if isBookmarked(id) {
            // Gone.
            bookmarks.removeAll { $0.id == id }
        } else if let match = history.first(where: { $0.id == id }) {
            // Added on top.
            bookmarks.insert(match, at: 0)
        }
    }

    /// Empties the history; bookmarks stay.
    mutating func clearHistory() {
        // Empty.
        history = []
    }
}

/// Reads a song from what the user's Shortcut outputs: JSON with title and artist, two lines,
/// or one line joined by " — ", " - " or " by ".
enum ShortcutOutput {
    /// The title and artist, or nil when nothing usable came out.
    /// - Parameter text: The Shortcut's output.
    static func parse(_ text: String) -> (title: String, artist: String?)? {
        // Trimmed.
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing.
        guard !trimmed.isEmpty else { return nil }
        // JSON first.
        if let data = trimmed.data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let title = (object["title"] ?? object["Title"]) as? String, !title.isEmpty
        {
            // With the artist when present.
            return (title, ((object["artist"] ?? object["Artist"]) as? String).flatMap { $0.isEmpty ? nil : $0 })
        }
        // Lines.
        let lines = trimmed.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter {
            !$0.isEmpty
        }
        // Title then artist.
        if lines.count >= 2 { return (lines[0], lines[1]) }
        // One line: try each separator.
        for separator in [" — ", " – ", " - ", " by "] {
            // Split once.
            if let range = trimmed.range(of: separator) {
                // Before and after.
                let title = trimmed[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                // After.
                let artist = trimmed[range.upperBound...].trimmingCharacters(in: .whitespaces)
                // Both present.
                if !title.isEmpty, !artist.isEmpty { return (title, artist) }
            }
        }
        // Words the system says when nothing matched aren't titles.
        let lower = trimmed.lowercased()
        // Common "no match" answers.
        if lower.contains("no match") || lower.contains("couldn't") || lower.contains("not found") { return nil }
        // A bare title.
        return (trimmed, nil)
    }
}

/// AcoustID's lookup: the request and the answer.
enum AcoustID {
    /// The lookup endpoint.
    static let endpoint = URL(string: "https://api.acoustid.org/v2/lookup")
    /// Matches below this score are ignored.
    static let minimumScore = 0.5

    /// Builds the lookup request (a form POST, so the fingerprint never sits in a URL).
    /// - Parameters:
    ///   - fingerprint: Chromaprint's fingerprint.
    ///   - duration: The clip's length in whole seconds.
    ///   - key: The user's application key.
    static func request(fingerprint: String, duration: Int, key: String) -> URLRequest? {
        // The endpoint.
        guard let endpoint else { return nil }
        // A POST.
        var request = URLRequest(url: endpoint)
        // Form method.
        request.httpMethod = "POST"
        // Form encoding.
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // The fields.
        var form = URLComponents()
        // Each one.
        form.queryItems = [
            // The key.
            URLQueryItem(name: "client", value: key),
            // Titles, artists and albums.
            URLQueryItem(name: "meta", value: "recordings releasegroups"),
            // The length.
            URLQueryItem(name: "duration", value: String(duration)),
            // The fingerprint.
            URLQueryItem(name: "fingerprint", value: fingerprint),
        ]
        // As the body.
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)
        // Done.
        return request
    }

    /// The answer's shape.
    private struct Answer: Decodable {
        /// "ok" or "error".
        let status: String
        /// The candidates.
        let results: [Result]?

        /// One candidate.
        struct Result: Decodable {
            /// How sure (0–1).
            let score: Double
            /// The recordings it matches.
            let recordings: [Recording]?
        }

        /// One recording.
        struct Recording: Decodable {
            /// Its title.
            let title: String?
            /// Its artists.
            let artists: [Artist]?
            /// Its albums.
            let releasegroups: [Group]?
        }

        /// An artist.
        struct Artist: Decodable {
            /// The name.
            let name: String
        }

        /// An album.
        struct Group: Decodable {
            /// Its title.
            let title: String?
        }
    }

    /// The best match in an answer, or nil when nothing scored well enough.
    /// - Parameters:
    ///   - data: The answer's body.
    ///   - date: When it was identified.
    static func parse(_ data: Data, date: Date) throws -> SongMatch? {
        // Decode.
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        // Errors (a bad key, mostly).
        guard answer.status == "ok" else { throw AcoustIDError.rejected }
        // Best first.
        let ranked = (answer.results ?? []).filter { $0.score >= minimumScore }.sorted { $0.score > $1.score }
        // The first with a titled recording.
        for result in ranked {
            // Its recordings.
            for recording in result.recordings ?? [] {
                // Titled.
                guard let title = recording.title, !title.isEmpty else { continue }
                // The artists, joined.
                let artist = recording.artists.map { $0.map(\.name).joined(separator: ", ") }
                // The first album.
                let album = recording.releasegroups?.first?.title
                // Found.
                return SongMatch(title: title, artist: artist, album: album, date: date, source: .acoustID)
            }
        }
        // None.
        return nil
    }
}

/// Why AcoustID gave no answer.
enum AcoustIDError: Error, Equatable {
    /// It answered with an error (usually the key).
    case rejected
}

/// Reads `fpcalc -json`'s output.
enum ChromaprintOutput {
    /// The fingerprint and duration, or nil.
    /// - Parameter data: The JSON.
    static func parse(_ data: Data) -> (fingerprint: String, duration: Int)? {
        // An object.
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let fingerprint = object["fingerprint"] as? String, !fingerprint.isEmpty,
            let duration = (object["duration"] as? NSNumber)?.doubleValue
        else { return nil }
        // Whole seconds.
        return (fingerprint, Int(duration.rounded()))
    }
}
