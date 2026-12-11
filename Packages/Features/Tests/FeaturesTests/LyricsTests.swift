// Foundation provides Date, Data and URLComponents.
import Foundation
// SystemBridge provides the Now Playing types.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Tests for synced lyrics (MUS-04): the LRC parser, the request, the answers and the timing. The
/// words are made up, so no song's lyrics are copied here.
@MainActor
@Suite("Lyrics")
struct LyricsTests {
    /// A song with made-up lines at 5, 10 and 15 seconds.
    static let lrc = """
        [ar:Band]
        [ti:Song]
        [00:05.00] first line
        [00:10.50]second line
        [00:15.00][00:30.00] chorus
        [00:20.00]
        """

    /// Timestamps, metadata, repeated lines and gaps.
    @Test func parsesLRC() {
        // Parse.
        let lines = LyricsParser.parse(Self.lrc)
        // Five timed lines: metadata is skipped, the chorus appears twice.
        #expect(lines.count == 5)
        // In time order.
        #expect(lines.map(\.time) == [5, 10.5, 15, 20, 30])
        // Words trimmed.
        #expect(lines[0].text == "first line")
        // No space after the tag.
        #expect(lines[1].text == "second line")
        // The repeat.
        #expect(lines[4].text == "chorus")
        // An empty line is a gap.
        #expect(lines[3].text.isEmpty)
    }

    /// Different timestamp shapes.
    @Test func timestamps() {
        // Minutes and seconds.
        #expect(LyricsParser.timestamp("01:02") == 62)
        // With hundredths.
        #expect(LyricsParser.timestamp("01:02.50") == 62.5)
        // With a colon before the hundredths.
        #expect(LyricsParser.timestamp("00:03:25") == 3.25)
        // Not a time.
        #expect(LyricsParser.timestamp("ar:Band") == nil)
        // Seconds out of range.
        #expect(LyricsParser.timestamp("00:75") == nil)
    }

    /// The offset tag shifts every line; word marks are removed.
    @Test func offsetAndWordMarks() {
        // Half a second earlier, with word-by-word marks.
        let lines = LyricsParser.parse("[offset:+500]\n[00:02.00]<00:02.00>one <00:02.40>two\n[00:00.20]start")
        // Shifted, never before zero, sorted.
        #expect(lines.map(\.time) == [0, 1.5])
        // Marks gone.
        #expect(lines[1].text == "one two")
    }

    /// The line showing at a position.
    @Test func lineAtPosition() {
        // The lines.
        let lines = LyricsParser.parse(Self.lrc)
        // Before the first line.
        #expect(LyricsParser.index(at: 4.9, in: lines) == nil)
        // Exactly at a line.
        #expect(LyricsParser.index(at: 5, in: lines) == 0)
        // Between lines.
        #expect(LyricsParser.index(at: 12, in: lines) == 1)
        // After the last.
        #expect(LyricsParser.index(at: 100, in: lines) == 4)
        // No lines.
        #expect(LyricsParser.index(at: 5, in: []) == nil)
    }

    /// The exact lookup sends title, artist, album and length; nothing else.
    @Test func request() throws {
        // A song.
        let query = LyricsQuery(title: "Song & Co", artist: "Band", album: "Album", duration: 200)
        // The request.
        let request = try #require(LyricsClient.request(for: query))
        // Its address.
        let url = try #require(request.url)
        // Split up.
        let components = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        // LRCLIB over HTTPS.
        #expect(components.scheme == "https" && components.host == "lrclib.net" && components.path == "/api/get")
        // Exactly these fields.
        #expect(
            components.queryItems == [
                URLQueryItem(name: "track_name", value: "Song & Co"),
                URLQueryItem(name: "artist_name", value: "Band"),
                URLQueryItem(name: "album_name", value: "Album"),
                URLQueryItem(name: "duration", value: "200"),
            ])
        // The search sends less.
        let search = try #require(LyricsClient.searchRequest(for: query)?.url)
        // Title and artist only.
        #expect(URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems?.count == 2)
    }

    /// Answers: synced, plain only, instrumental, and search results by length.
    @Test func answers() throws {
        // Synced lyrics.
        let synced = try JSONSerialization.data(withJSONObject: ["syncedLyrics": "[00:01.00]hello"])
        // One line.
        #expect(LyricsClient.parseResponse(synced) == [LyricLine(time: 1, text: "hello")])
        // Plain text only.
        let plain = try JSONSerialization.data(withJSONObject: ["plainLyrics": "hello"])
        // Nothing timed.
        #expect(LyricsClient.parseResponse(plain).isEmpty)
        // An instrumental.
        let instrumental = try JSONSerialization.data(withJSONObject: ["instrumental": true])
        // Known as one.
        #expect(LyricsClient.isInstrumental(instrumental))
        // Search results: wrong length first, then a match.
        let results = try JSONSerialization.data(withJSONObject: [
            ["duration": 120.0, "syncedLyrics": "[00:01.00]wrong"],
            ["duration": 201.0, "syncedLyrics": "[00:01.00]right"],
        ])
        // The one within three seconds.
        #expect(LyricsClient.parseSearch(results, duration: 200).first?.text == "right")
        // Without a length, the first.
        #expect(LyricsClient.parseSearch(results, duration: nil).first?.text == "wrong")
    }

    /// Browsers, podcasts and adverts are never looked up; stale answers are dropped.
    @Test func whatIsLookedUp() {
        // A fresh model.
        let model = NowPlayingModel()
        // A song in Music.
        model.apply(NowPlayingTests.song("One"), ignored: false, spokenWordSkips: true)
        // Looked up by title, artist, album and length.
        #expect(model.lyricsQuery == LyricsQuery(title: "One", artist: "Band", album: "Album", duration: 200))
        // A video in a browser.
        let video = NowPlayingState(
            isPlaying: true, bundleID: "com.brave.Browser",
            info: NowPlayingInfo(title: "Clip", artist: "Channel", duration: 60, elapsed: 0, timestamp: Date()))
        // Applied.
        model.apply(video, ignored: false, spokenWordSkips: true)
        // Never sent anywhere.
        #expect(model.lyricsQuery == nil)
        // A podcast, even with skips off.
        let podcast = NowPlayingState(
            isPlaying: true, bundleID: "com.apple.podcasts",
            info: NowPlayingInfo(title: "Episode", artist: "Host", duration: 3000, elapsed: 0, timestamp: Date()))
        // Applied.
        model.apply(podcast, ignored: false, spokenWordSkips: false)
        // Not looked up.
        #expect(model.lyricsQuery == nil)
        // Back to a song.
        model.apply(NowPlayingTests.song("Two"), ignored: false, spokenWordSkips: true)
        // Lyrics for the previous song arrive late.
        let stale = LyricsQuery(title: "One", artist: "Band", album: "Album", duration: 200)
        // Dropped.
        #expect(!model.setLyrics([LyricLine(time: 1, text: "old")], for: stale))
        // Lyrics for this song.
        #expect(model.setLyrics([LyricLine(time: 1, text: "new")], for: model.lyricsQuery ?? stale))
        // Stored.
        #expect(model.lyrics.count == 1)
        // A new song forgets them.
        model.apply(NowPlayingTests.song("Three"), ignored: false, spokenWordSkips: true)
        // Gone.
        #expect(model.lyrics.isEmpty)
    }

    /// Browsers missing from the list are still browsers: helpers by prefix, others by opening
    /// web links.
    @Test func browsersBeyondTheList() {
        // A known one.
        #expect(NowPlayingModel.isBrowser("com.brave.Browser"))
        // A helper of a known one.
        #expect(NowPlayingModel.isBrowser("com.google.Chrome.helper"))
        // Music isn't.
        #expect(!NowPlayingModel.isBrowser("com.apple.Music"))
        // Safari opens web links on every Mac, so the handler lookup works here.
        #expect(NowPlayingModel.webLinkHandlers.contains("com.apple.Safari"))
    }

    /// The line at a moment and the redraw schedule follow the position, the offset and pausing.
    @Test func timing() throws {
        // A fresh model.
        let model = NowPlayingModel()
        // A moment to measure from.
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        // Playing, 4 seconds in, reported at `start`.
        let state = NowPlayingState(
            isPlaying: true, bundleID: "com.apple.Music",
            info: NowPlayingInfo(
                title: "One", artist: "Band", album: "Album", duration: 200, elapsed: 4, timestamp: start,
                playbackRate: 1))
        // Applied.
        model.apply(state, ignored: false, spokenWordSkips: true)
        // Lines at 5, 10.5, 15, 20 and 30 seconds.
        model.setLyrics(LyricsParser.parse(Self.lrc), for: try #require(model.lyricsQuery))
        // Before the first line.
        #expect(model.lyricIndex(at: start, offset: 0) == nil)
        // One second earlier shows the first line already.
        #expect(model.lyricIndex(at: start, offset: 1) == 0)
        // Redraws when each line starts: 1, 6.5, 11, 16 and 26 seconds from now.
        let dates = model.lyricDates(from: start, offset: 0).map { $0.timeIntervalSince(start) }
        // The gaps.
        #expect(dates == [1, 6.5, 11, 16, 26])
        // At the first redraw, the first line shows.
        #expect(model.lyricIndex(at: start.addingTimeInterval(1), offset: 0) == 0)
        // Paused: no schedule.
        model.apply(
            NowPlayingState(isPlaying: false, bundleID: "com.apple.Music", info: state.info), ignored: false,
            spokenWordSkips: true)
        // Nothing to redraw for.
        #expect(model.lyricDates(from: start, offset: 0).isEmpty)
    }

    /// The offset menu reads well.
    @Test func offsetLabels() {
        // No shift.
        #expect(NowPlayingFeature.lyricsOffsetLabel(0) == "On time")
        // Earlier.
        #expect(NowPlayingFeature.lyricsOffsetLabel(0.5) == "0.5 s earlier")
        // Later, whole seconds without decimals.
        #expect(NowPlayingFeature.lyricsOffsetLabel(-1) == "1 s later")
    }
}
