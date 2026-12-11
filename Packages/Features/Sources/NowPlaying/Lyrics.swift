// Foundation provides URL, URLSession and JSONSerialization.
import Foundation

/// One timed line of lyrics.
struct LyricLine: Equatable, Sendable {
    /// When the line starts, in seconds from the start of the song.
    let time: TimeInterval
    /// The words; empty for an instrumental gap.
    let text: String
    /// The line in the user's language, when the provider has one (NetEase translations).
    var translation: String?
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

/// Where lyrics are looked up (MUS-04).
enum LyricsProvider: Hashable, Sendable {
    /// LRCLIB, an open lyrics database.
    case lrclib
    /// NetEase Cloud Music, which also has translations; optional and off by default, since it's an unofficial API that may change.
    case netEase
}

/// Fetches synced lyrics from LRCLIB, and from NetEase when the user turns it on (MUS-04). Sends
/// the title, artist, album and length, and nothing else; only runs while the user has lyrics
/// turned on.
actor LyricsClient {
    /// A cached answer's key: the song and where it was looked up.
    struct CacheKey: Hashable {
        /// The song.
        let query: LyricsQuery
        /// The providers, in the order asked.
        let providers: [LyricsProvider]
    }

    /// LRCLIB's lookup endpoint.
    static let endpoint = URL(string: "https://lrclib.net/api/get")
    /// LRCLIB's search endpoint, for when the exact lookup misses.
    static let searchEndpoint = URL(string: "https://lrclib.net/api/search")
    /// The most songs kept in memory.
    static let cacheLimit = 64

    /// A session that stores nothing on disk: no cookies, no cache.
    private let session = URLSession(configuration: .ephemeral)
    /// NetEase's search endpoint.
    static let netEaseSearchEndpoint = URL(string: "https://music.163.com/api/search/get")
    /// NetEase's lyrics endpoint.
    static let netEaseLyricEndpoint = URL(string: "https://music.163.com/api/song/lyric")

    /// Recent answers, including "no lyrics", so a song is looked up once.
    private var cache: [CacheKey: [LyricLine]] = [:]
    /// The order songs were cached in, oldest first, to evict.
    private var cacheOrder: [CacheKey] = []

    /// The lyrics for a song from the first provider that has them: timed lines, empty when none
    /// has any, or nil when a lookup failed and none had lines (try again later).
    /// - Parameters:
    ///   - query: The song.
    ///   - providers: Where to look, in order.
    func lyrics(for query: LyricsQuery, from providers: [LyricsProvider] = [.lrclib]) async -> [LyricLine]? {
        // The cache key.
        let key = CacheKey(query: query, providers: providers)
        // Answered before.
        if let cached = cache[key] { return cached }
        // Whether any provider failed rather than answering "none".
        var failed = false
        // Each provider in turn.
        for provider in providers {
            // Its answer.
            let lines: [LyricLine]?
            // Ask it.
            switch provider {
            // LRCLIB.
            case .lrclib: lines = await lrclibLyrics(for: query)
            // NetEase.
            case .netEase: lines = await netEaseLyrics(for: query)
            }
            // Found: remember and hand back.
            if let lines, !lines.isEmpty {
                // Remember it.
                store(lines, for: key)
                // Hand it back.
                return lines
            }
            // Note a failure.
            if lines == nil { failed = true }
        }
        // A failure may be temporary: don't remember it.
        if failed { return nil }
        // Every provider said none: remember that.
        store([], for: key)
        // None.
        return []
    }

    /// The lyrics for a song: timed lines, empty when LRCLIB has none or only plain text, or nil
    /// when the lookup failed (try again later). Asks for the exact song first, then searches by
    /// title and artist when the album or length didn't match (streaming apps name albums
    /// differently).
    /// - Parameter query: The song.
    private func lrclibLyrics(for query: LyricsQuery) async -> [LyricLine]? {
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
        // The best synced match, or none.
        return Self.parseSearch(data, duration: query.duration)
    }

    /// The lyrics for a song from NetEase, with translations where it has them; empty when it has
    /// none, nil when a lookup failed.
    /// - Parameter query: The song.
    private func netEaseLyrics(for query: LyricsQuery) async -> [LyricLine]? {
        // Search by title and artist.
        guard let search = Self.netEaseSearchRequest(for: query), let (data, status) = await fetch(search),
            status == 200
        else { return nil }
        // The best match, or none.
        guard let songID = Self.parseNetEaseSearch(data, for: query) else { return [] }
        // Its lyrics.
        guard let request = Self.netEaseLyricRequest(songID: songID),
            let (lyricData, lyricStatus) = await fetch(request), lyricStatus == 200
        else { return nil }
        // Timed lines with translations.
        return Self.parseNetEaseLyrics(lyricData)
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
    ///   - query: The song and where it was looked up.
    private func store(_ lines: [LyricLine], for query: CacheKey) {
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

    // MARK: NetEase

    /// NetEase's song search for a song's title and artist.
    /// - Parameter query: The song.
    static func netEaseSearchRequest(for query: LyricsQuery) -> URLRequest? {
        // The endpoint.
        guard let netEaseSearchEndpoint,
            var components = URLComponents(url: netEaseSearchEndpoint, resolvingAgainstBaseURL: false)
        else { return nil }
        // Title and artist as one search, songs only (type 1), a few results.
        components.queryItems = [
            URLQueryItem(name: "s", value: "\(query.title) \(query.artist)"),
            URLQueryItem(name: "type", value: "1"),
            URLQueryItem(name: "limit", value: "10"),
        ]
        // The URL.
        guard let url = components.url else { return nil }
        // Short timeout.
        var request = URLRequest(url: url, timeoutInterval: 10)
        // Say who's asking.
        request.setValue("BetterNotchOut (open source)", forHTTPHeaderField: "User-Agent")
        // Done.
        return request
    }

    /// NetEase's lyrics, with the translation, for a song.
    /// - Parameter songID: NetEase's song ID.
    static func netEaseLyricRequest(songID: Int) -> URLRequest? {
        // The endpoint.
        guard let netEaseLyricEndpoint,
            var components = URLComponents(url: netEaseLyricEndpoint, resolvingAgainstBaseURL: false)
        else { return nil }
        // The song, the original lyrics (lv) and the translation (tv).
        components.queryItems = [
            URLQueryItem(name: "id", value: String(songID)),
            URLQueryItem(name: "lv", value: "1"),
            URLQueryItem(name: "tv", value: "-1"),
        ]
        // The URL.
        guard let url = components.url else { return nil }
        // Short timeout.
        var request = URLRequest(url: url, timeoutInterval: 10)
        // Say who's asking.
        request.setValue("BetterNotchOut (open source)", forHTTPHeaderField: "User-Agent")
        // Done.
        return request
    }

    /// A title or artist reduced for comparing: lowercase, without bracketed parts such as
    /// "(Remastered)" or "[Live]", or a " - 2009 Remaster" tail.
    /// - Parameter text: The name.
    static func comparable(_ text: String) -> String {
        // Brackets and their contents out.
        var result = text.replacingOccurrences(
            of: #"\s*[\(\[（【][^\)\]）】]*[\)\]）】]"#, with: "", options: .regularExpression)
        // A " - ..." tail out.
        if let dash = result.range(of: " - ") { result = String(result[..<dash.lowerBound]) }
        // Lowercase, trimmed.
        return result.lowercased().trimmingCharacters(in: .whitespaces)
    }

    /// Picks the search result that is the song: same title and an artist in common, and within
    /// 3 seconds of its length when that's known.
    /// - Parameters:
    ///   - data: The search response.
    ///   - query: The song.
    /// - Returns: NetEase's song ID, or nil when nothing matches.
    static func parseNetEaseSearch(_ data: Data, for query: LyricsQuery) -> Int? {
        // The songs.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let result = object["result"] as? [String: Any], let songs = result["songs"] as? [[String: Any]]
        else { return nil }
        // What we're looking for.
        let title = comparable(query.title)
        // The artist, lowercase.
        let artist = query.artist.lowercased()
        // Each result in order.
        for song in songs {
            // Its ID.
            guard let id = song["id"] as? Int, let name = song["name"] as? String else { continue }
            // Same title.
            guard comparable(name) == title else { continue }
            // Its artists.
            let artists = (song["artists"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            // One of them in ours ("A & B" contains "A").
            guard artists.contains(where: { !$0.isEmpty && artist.contains($0.lowercased()) }) else { continue }
            // Within 3 seconds when both lengths are known (NetEase's are in milliseconds).
            if let duration = query.duration, let length = song["duration"] as? Double,
                abs(length / 1000 - Double(duration)) > 3
            {
                // A different recording.
                continue
            }
            // Found.
            return id
        }
        // Nothing matched.
        return nil
    }

    /// Credit lines NetEase puts before the lyrics ("作词 : …", "Composed by : …").
    static let creditPattern =
        #"^\s*(作词|作曲|编曲|制作人|监制|混音|母带|和声|录音|出品|发行|吉他|贝斯|鼓|弦乐|lyrics by|lyricist|composed by|composer|arranged by|arranger|produced by|producer|written by)\s*[:：]"#

    /// Reads NetEase's lyrics: the timed original without credit lines, each with the translation
    /// that starts at the same moment.
    /// - Parameter data: The lyrics response.
    static func parseNetEaseLyrics(_ data: Data) -> [LyricLine] {
        // The response.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return [] }
        // Instrumental or not yet collected: nothing.
        if object["nolyric"] as? Bool == true || object["uncollected"] as? Bool == true { return [] }
        // The original.
        let original = ((object["lrc"] as? [String: Any])?["lyric"] as? String).map(LyricsParser.parse) ?? []
        // The translation.
        let translated = ((object["tlyric"] as? [String: Any])?["lyric"] as? String).map(LyricsParser.parse) ?? []
        // Translations by start time, to the hundredth of a second.
        var translations: [Int: String] = [:]
        // Each translated line.
        for line in translated where !line.text.isEmpty {
            // Keyed by time.
            translations[Int((line.time * 100).rounded())] = line.text
        }
        // The original without credits, each with its translation.
        return original.compactMap { line in
            // A credit line.
            if line.text.range(of: creditPattern, options: [.regularExpression, .caseInsensitive]) != nil {
                // Skip it.
                return nil
            }
            // The translation starting at the same time.
            let translation = translations[Int((line.time * 100).rounded())]
            // Put together.
            return LyricLine(time: line.time, text: line.text, translation: translation)
        }
    }
}
