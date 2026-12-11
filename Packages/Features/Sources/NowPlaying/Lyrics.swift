// Foundation provides URL, URLSession and JSONSerialization.
import Foundation

/// One timed line of lyrics.
struct LyricLine: Equatable, Sendable {
    /// When the line starts, in seconds from the start of the song.
    let time: TimeInterval
    /// The words; empty for an instrumental gap.
    let text: String
}

/// Reads LRC text ("[01:23.45] words") into timed lines (MUS-04). Pure, so every rule is tested.
enum LyricsParser {
    /// Parses LRC text: several timestamps per line, `[offset:±ms]`, metadata tags skipped, lines
    /// sorted by time.
    /// - Parameter text: The LRC text.
    static func parse(_ text: String) -> [LyricLine] {
        // Milliseconds the file says to shift every line by.
        var offset: TimeInterval = 0
        // The lines found so far.
        var lines: [LyricLine] = []
        // Each line of the file.
        for rawLine in text.split(whereSeparator: \.isNewline) {
            // The line as a string, trimmed.
            var rest = Substring(rawLine).trimmingCharacters(in: .whitespaces)[...]
            // The timestamps at the start of this line.
            var times: [TimeInterval] = []
            // Read every leading [tag].
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                // The tag's contents.
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                // Move past it.
                rest = rest[rest.index(after: close)...]
                // A timestamp?
                if let time = timestamp(tag) {
                    // Keep it.
                    times.append(time)
                } else if tag.lowercased().hasPrefix("offset:"),
                    let value = Double(tag.dropFirst(7).trimmingCharacters(in: .whitespaces))
                {
                    // A positive offset makes lyrics come earlier, per the LRC convention.
                    offset = value / 1000
                }
                // Other tags (ar, ti, al, by…) are metadata: skipped.
            }
            // The words after the timestamps, without word-by-word "<mm:ss.xx>" marks.
            let words = rest.replacingOccurrences(
                of: #"<\d+:\d+(?:[.:]\d+)?>"#, with: "", options: .regularExpression
            ).trimmingCharacters(in: .whitespaces)
            // One line per timestamp.
            for time in times {
                // Store it.
                lines.append(LyricLine(time: time, text: words))
            }
        }
        // Apply the offset, never before zero, and sort by time (stable for equal times).
        return lines.map { LyricLine(time: max(0, $0.time - offset), text: $0.text) }
            .enumerated().sorted { ($0.element.time, $0.offset) < ($1.element.time, $1.offset) }.map(\.element)
    }

    /// Reads "mm:ss", "mm:ss.xx" or "mm:ss:xx" as seconds, or nil.
    /// - Parameter tag: The tag's contents.
    static func timestamp(_ tag: Substring) -> TimeInterval? {
        // Minutes, then the rest.
        let parts = tag.split(separator: ":", maxSplits: 1)
        // Both parts needed.
        guard parts.count == 2, let minutes = Int(parts[0]), minutes >= 0 else { return nil }
        // Some files use a colon before the hundredths.
        let secondsText = parts[1].replacingOccurrences(of: ":", with: ".")
        // Seconds with an optional fraction.
        guard let seconds = Double(secondsText), seconds >= 0, seconds < 60 else { return nil }
        // Combine.
        return TimeInterval(minutes) * 60 + seconds
    }

    /// The index of the line showing at `position`, or nil before the first line.
    /// - Parameters:
    ///   - position: Seconds into the song.
    ///   - lines: Lines sorted by time.
    static func index(at position: TimeInterval, in lines: [LyricLine]) -> Int? {
        // Binary search for the last line starting at or before the position.
        var low = 0
        // One past the end.
        var high = lines.count
        // Narrow down.
        while low < high {
            // The middle.
            let middle = (low + high) / 2
            // Started already: look right.
            if lines[middle].time <= position { low = middle + 1 } else { high = middle }
        }
        // `low` is the first line not started yet; the one before it is showing.
        return low == 0 ? nil : low - 1
    }
}

/// What identifies a song to the lyrics service.
struct LyricsQuery: Hashable, Sendable {
    /// The title.
    let title: String
    /// The artist.
    let artist: String
    /// The album; may be empty.
    let album: String
    /// The length in whole seconds, when known.
    let duration: Int?
}

/// Fetches synced lyrics from LRCLIB (MUS-04). Sends the title, artist, album and length, and
/// nothing else; only runs while the user has lyrics turned on, because nothing leaves the Mac
/// until the user turns on a feature that needs the network.
actor LyricsClient {
    /// LRCLIB's lookup endpoint.
    static let endpoint = URL(string: "https://lrclib.net/api/get")
    /// LRCLIB's search endpoint, for when the exact lookup misses.
    static let searchEndpoint = URL(string: "https://lrclib.net/api/search")
    /// The most songs kept in memory.
    static let cacheLimit = 64

    /// A session that stores nothing on disk: no cookies, no cache.
    private let session = URLSession(configuration: .ephemeral)
    /// Recent answers, including "no lyrics", so a song is looked up once.
    private var cache: [LyricsQuery: [LyricLine]] = [:]
    /// The order songs were cached in, oldest first, to evict.
    private var cacheOrder: [LyricsQuery] = []

    /// The lyrics for a song: timed lines, empty when LRCLIB has none or only plain text, or nil
    /// when the lookup failed (try again later). Asks for the exact song first, then searches by
    /// title and artist when the album or length didn't match (streaming apps name albums
    /// differently).
    /// - Parameter query: The song.
    func lyrics(for query: LyricsQuery) async -> [LyricLine]? {
        // Answered before.
        if let cached = cache[query] { return cached }
        // The exact lookup needs an album and a length; without them go straight to search.
        if !query.album.isEmpty, query.duration != nil, let request = Self.request(for: query) {
            // Ask.
            guard let (data, status) = await fetch(request) else { return nil }
            // Found with synced lines: done.
            if status == 200 {
                // The lines.
                let lines = Self.parseResponse(data)
                // Synced lyrics, or an instrumental: no need to search.
                if !lines.isEmpty || Self.isInstrumental(data) {
                    // Remember it.
                    store(lines, for: query)
                    // Hand it back.
                    return lines
                }
            } else if status != 404 {
                // A server problem: try another time.
                return nil
            }
        }
        // Search by title and artist.
        guard let request = Self.searchRequest(for: query), let (data, status) = await fetch(request), status == 200
        else { return nil }
        // The best synced match.
        let lines = Self.parseSearch(data, duration: query.duration)
        // Remember it, even when empty.
        store(lines, for: query)
        // Hand it back.
        return lines
    }

    /// Sends a request and returns the body and status, or nil when it failed.
    /// - Parameter request: The request.
    private func fetch(_ request: URLRequest) async -> (Data, Int)? {
        // Ask.
        guard let (data, response) = try? await session.data(for: request),
            let http = response as? HTTPURLResponse
        else { return nil }
        // The body and status.
        return (data, http.statusCode)
    }

    /// Adds an answer to the cache, dropping the oldest past the limit.
    /// - Parameters:
    ///   - lines: The answer.
    ///   - query: The song.
    private func store(_ lines: [LyricLine], for query: LyricsQuery) {
        // New songs go to the end of the order.
        if cache[query] == nil { cacheOrder.append(query) }
        // Store.
        cache[query] = lines
        // Over the limit: drop the oldest.
        while cacheOrder.count > Self.cacheLimit {
            // The oldest.
            let oldest = cacheOrder.removeFirst()
            // Gone.
            cache[oldest] = nil
        }
    }

    /// The lookup request for a song.
    /// - Parameter query: The song.
    static func request(for query: LyricsQuery) -> URLRequest? {
        // Start from the endpoint.
        guard let endpoint, var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            return nil
        }
        // The song's details.
        var items = [
            // Title.
            URLQueryItem(name: "track_name", value: query.title),
            // Artist.
            URLQueryItem(name: "artist_name", value: query.artist),
        ]
        // Album, when known.
        if !query.album.isEmpty { items.append(URLQueryItem(name: "album_name", value: query.album)) }
        // Length, when known.
        if let duration = query.duration { items.append(URLQueryItem(name: "duration", value: String(duration))) }
        // Attach.
        components.queryItems = items
        // Build the URL.
        guard let url = components.url else { return nil }
        // The request.
        var request = URLRequest(url: url, timeoutInterval: 10)
        // LRCLIB asks clients to name themselves.
        request.setValue("BetterNotchOut (open source)", forHTTPHeaderField: "User-Agent")
        // Done.
        return request
    }

    /// The search request for a song: title and artist only.
    /// - Parameter query: The song.
    static func searchRequest(for query: LyricsQuery) -> URLRequest? {
        // Start from the endpoint.
        guard let searchEndpoint,
            var components = URLComponents(url: searchEndpoint, resolvingAgainstBaseURL: false)
        else { return nil }
        // Title and artist.
        components.queryItems = [
            // Title.
            URLQueryItem(name: "track_name", value: query.title),
            // Artist.
            URLQueryItem(name: "artist_name", value: query.artist),
        ]
        // Build the URL.
        guard let url = components.url else { return nil }
        // The request.
        var request = URLRequest(url: url, timeoutInterval: 10)
        // LRCLIB asks clients to name themselves.
        request.setValue("BetterNotchOut (open source)", forHTTPHeaderField: "User-Agent")
        // Done.
        return request
    }

    /// The best synced lyrics in a search answer: the first result with synced lines whose length
    /// is within three seconds of the song's (any length when the song's is unknown).
    /// - Parameters:
    ///   - data: The response body, a JSON array.
    ///   - duration: The song's length in seconds, when known.
    static func parseSearch(_ data: Data, duration: Int?) -> [LyricLine] {
        // A JSON array of objects.
        guard let results = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] else { return [] }
        // Each result in LRCLIB's order.
        for result in results {
            // Skip results of the wrong length.
            if let duration, let length = result["duration"] as? Double, abs(length - Double(duration)) > 3 {
                // Not this one.
                continue
            }
            // Synced text?
            guard let synced = result["syncedLyrics"] as? String else { continue }
            // Parse it.
            let lines = LyricsParser.parse(synced)
            // Use the first that has lines.
            if !lines.isEmpty { return lines }
        }
        // Nothing usable.
        return []
    }

    /// Whether an LRCLIB answer marks the song as instrumental.
    /// - Parameter data: The response body.
    static func isInstrumental(_ data: Data) -> Bool {
        // A JSON object with the flag set.
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["instrumental"] as? Bool == true
    }

    /// The timed lines in an LRCLIB answer; empty for instrumentals or plain-text-only lyrics.
    /// - Parameter data: The response body.
    static func parseResponse(_ data: Data) -> [LyricLine] {
        // A JSON object.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        // Instrumentals have no words.
        if object["instrumental"] as? Bool == true { return [] }
        // The synced text, when there is any.
        guard let synced = object["syncedLyrics"] as? String else { return [] }
        // Parse it.
        return LyricsParser.parse(synced)
    }
}
