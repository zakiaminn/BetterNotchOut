// Foundation provides Data and URLComponents.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Tests for the NetEase lyrics provider (MUS-04): picking the song, credits, translations. The
/// words are made up, so no song's lyrics are copied here.
@Suite struct NetEaseLyricsTests {
    /// A made-up song.
    static let query = LyricsQuery(title: "Paper Lanterns", artist: "The Kites & Friends", album: "Sky", duration: 200)

    /// The search asks for title and artist together, songs only; the lyric request asks for the
    /// original and the translation.
    @Test func requests() throws {
        // The search.
        let search = try #require(LyricsClient.netEaseSearchRequest(for: Self.query)?.url)
        // Its parameters.
        let items = URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Title and artist.
        #expect(items.contains(URLQueryItem(name: "s", value: "Paper Lanterns The Kites & Friends")))
        // Songs.
        #expect(items.contains(URLQueryItem(name: "type", value: "1")))
        // Never the album or length.
        #expect(!search.absoluteString.contains("Sky"))
        // The lyrics.
        let lyric = try #require(LyricsClient.netEaseLyricRequest(songID: 42)?.url)
        // With the translation.
        #expect(lyric.absoluteString.contains("id=42") && lyric.absoluteString.contains("tv=-1"))
    }

    /// The match needs the same title (ignoring "(Remastered)"), a shared artist and a length
    /// within 3 seconds.
    @Test func picksTheSong() throws {
        // Three results: wrong length, wrong artist, then the one.
        let json = """
            {"result":{"songs":[
              {"id":1,"name":"Paper Lanterns","artists":[{"name":"The Kites"}],"duration":260000},
              {"id":2,"name":"Paper Lanterns","artists":[{"name":"Someone Else"}],"duration":200000},
              {"id":3,"name":"Paper Lanterns (Remastered)","artists":[{"name":"The Kites"}],"duration":201500}
            ]},"code":200}
            """
        // The third.
        #expect(LyricsClient.parseNetEaseSearch(Data(json.utf8), for: Self.query) == 3)
        // Nothing usable.
        #expect(LyricsClient.parseNetEaseSearch(Data(#"{"result":{}}"#.utf8), for: Self.query) == nil)
        // Brackets and dash tails don't count.
        #expect(LyricsClient.comparable("Paper Lanterns - 2009 Remaster") == "paper lanterns")
        // Full-width brackets too.
        #expect(LyricsClient.comparable("Paper Lanterns（Live）") == "paper lanterns")
    }

    /// Credit lines go; translations join the lines that start at the same moment.
    @Test func linesAndTranslations() {
        // Two credits, two lines, one translated.
        let json = """
            {"lrc":{"lyric":"[00:00.000] 作词 : Somebody\\n[00:01.000] Composed by : Somebody\\n[00:05.470]Lanterns rise over water\\n[00:09.100]Paper and light\\n"},
             "tlyric":{"lyric":"[by:someone]\\n[00:05.470]Laternen steigen\\n"},"code":200}
            """
        // Parsed.
        let lines = LyricsClient.parseNetEaseLyrics(Data(json.utf8))
        // The credits are gone.
        #expect(lines.map(\.text) == ["Lanterns rise over water", "Paper and light"])
        // The first has its translation.
        #expect(lines.first?.translation == "Laternen steigen")
        // The second has none.
        #expect(lines.last?.translation == nil)
        // An instrumental has nothing.
        #expect(LyricsClient.parseNetEaseLyrics(Data(#"{"nolyric":true,"code":200}"#.utf8)).isEmpty)
    }

    /// Each source asks the providers in its order.
    @Test func sources() {
        // LRCLIB only, the default.
        #expect(LyricsSource.lrclib.providers == [.lrclib])
        // LRCLIB first.
        #expect(LyricsSource.lrclibThenNetEase.providers == [.lrclib, .netEase])
        // NetEase first.
        #expect(LyricsSource.netEaseThenLrclib.providers == [.netEase, .lrclib])
        // Off by default.
        #expect(NowPlayingSettings.lyricsSource.defaultValue == .lrclib)
    }
}
