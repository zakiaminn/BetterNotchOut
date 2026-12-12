// Foundation provides Date, Data and UserDefaults.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import SystemBridge

/// Tests for the Now Playing adapter's protocol and the bridge's checks (MUS-01).
@Suite("Now Playing bridge")
struct NowPlayingBridgeTests {
    /// A line like the adapter writes for a browser video, artwork included.
    static let stateLine = """
        {"playing":true,"artwork":"AQID","info":{"elapsed":242.5,"artist":"Some Channel","rate":1,\
        "title":"A Video","duration":611.4,"album":"","timestamp":1796974077,"artworkID":"0fd1"},\
        "type":"state","pid":54302,"bundleID":"com.example.browser"}
        """

    /// Ready, error and unknown lines.
    @Test func parsesControlMessages() {
        // Ready.
        #expect(NowPlayingProtocol.parse(#"{"type":"ready","version":1}"#) == .ready)
        // An error keeps its message.
        #expect(NowPlayingProtocol.parse(#"{"type":"error","message":"gone"}"#) == .error("gone"))
        // Unknown types are skipped.
        #expect(NowPlayingProtocol.parse(#"{"type":"later"}"#) == nil)
        // So is garbage.
        #expect(NowPlayingProtocol.parse("not json") == nil)
        // And an object without a type.
        #expect(NowPlayingProtocol.parse(#"{"playing":true}"#) == nil)
    }

    /// A full state decodes every field.
    @Test func parsesState() throws {
        // Decode.
        guard case .state(let state) = NowPlayingProtocol.parse(Self.stateLine) else {
            // Wrong kind of message.
            Issue.record("expected a state")
            // Stop here.
            return
        }
        // Playing.
        #expect(state.isPlaying)
        // The process.
        #expect(state.processID == 54302)
        // The bundle ID.
        #expect(state.bundleID == "com.example.browser")
        // No parent given.
        #expect(state.parentBundleID == nil)
        // The artwork bytes.
        #expect(state.artwork == Data([1, 2, 3]))
        // The details.
        let info = try #require(state.info)
        // Title.
        #expect(info.title == "A Video")
        // Artist.
        #expect(info.artist == "Some Channel")
        // Empty album stays empty.
        #expect(info.album.isEmpty)
        // Length.
        #expect(info.duration == 611.4)
        // Position.
        #expect(info.elapsed == 242.5)
        // When.
        #expect(info.timestamp == Date(timeIntervalSince1970: 1_796_974_077))
        // Speed.
        #expect(info.playbackRate == 1)
        // Artwork identity.
        #expect(info.artworkID == "0fd1")
    }

    /// Nothing playing: no details.
    @Test func parsesEmptyState() {
        // Decode.
        let message = NowPlayingProtocol.parse(#"{"type":"state","playing":false}"#)
        // Not playing, no details, no artwork.
        #expect(message == .state(NowPlayingState(isPlaying: false)))
    }

    /// Position moves at the playback speed while playing, stays put while paused, and stays
    /// within the item.
    @Test func positionExtrapolates() {
        // Reported at 10 s, at time zero, normal speed, 60 s long.
        let info = NowPlayingInfo(
            duration: 60, elapsed: 10, timestamp: Date(timeIntervalSince1970: 0), playbackRate: 1)
        // Five seconds later, playing.
        #expect(info.position(at: Date(timeIntervalSince1970: 5), isPlaying: true) == 15)
        // Paused: no movement.
        #expect(info.position(at: Date(timeIntervalSince1970: 5), isPlaying: false) == 10)
        // Long after: clamped to the end.
        #expect(info.position(at: Date(timeIntervalSince1970: 500), isPlaying: true) == 60)
        // Double speed.
        let fast = NowPlayingInfo(
            duration: 60, elapsed: 10, timestamp: Date(timeIntervalSince1970: 0), playbackRate: 2)
        // Twice as far.
        #expect(fast.position(at: Date(timeIntervalSince1970: 5), isPlaying: true) == 20)
        // No reported position, nothing to compute.
        #expect(NowPlayingInfo().position(at: Date(), isPlaying: true) == nil)
    }

    /// Items are the same when title, artist, album and length match, whatever the position.
    @Test func sameItem() {
        // An item.
        let one = NowPlayingInfo(title: "Song", artist: "Band", duration: 200.2, elapsed: 3)
        // The same item later on.
        let later = NowPlayingInfo(title: "Song", artist: "Band", duration: 200.6, elapsed: 90)
        // Same.
        #expect(one.isSameItem(as: later))
        // A different song.
        #expect(!one.isSameItem(as: NowPlayingInfo(title: "Other", artist: "Band", duration: 200.2)))
        // A length only one of them has.
        #expect(!one.isSameItem(as: NowPlayingInfo(title: "Song", artist: "Band")))
        // Three seconds shorter.
        let trimmed = NowPlayingInfo(title: "Song", artist: "Band", duration: 197.2)
        // Another item, unless the app is known to trim.
        #expect(!one.isSameItem(as: trimmed))
        // Then it's the same one.
        #expect(one.isSameItem(as: trimmed, trim: 13))
        // Never with another name.
        #expect(!one.isSameItem(as: NowPlayingInfo(title: "Other", artist: "Band", duration: 197.2), trim: 13))
    }

    /// Commands become the adapter's words.
    @Test func commandLines() {
        // Play or pause.
        #expect(NowPlayingCommand.togglePlayPause.line == "toggle")
        // Skips.
        #expect(NowPlayingCommand.skipForward.line == "forward15")
        // Seek carries its position.
        #expect(NowPlayingCommand.seek(42.5).line == "seek 42.5")
        // Never negative.
        #expect(NowPlayingCommand.seek(-3).line == "seek 0.0")
        // Never infinite.
        #expect(NowPlayingCommand.seek(.infinity).line == "seek 0.0")
        // Speed carries its rate.
        #expect(NowPlayingCommand.rate(1.5).line == "rate 1.5")
        // A broken rate falls back to normal speed.
        #expect(NowPlayingCommand.rate(.nan).line == "rate 1.0")
    }

    /// The bridge reports why it can't run.
    @Test func availability() throws {
        // A private defaults suite.
        let defaults = try #require(UserDefaults(suiteName: "NowPlayingBridgeTests.\(UUID().uuidString)"))
        // No library: missing.
        let missing = NowPlayingBridge.availability(
            adapterURL: URL(fileURLWithPath: "/nonexistent/lib.dylib"), defaults: defaults)
        // Names the path.
        #expect(missing == .frameworkMissing(path: "/nonexistent/lib.dylib"))
        // Any existing file stands in for the library.
        let present = NowPlayingBridge.availability(
            adapterURL: URL(fileURLWithPath: "/usr/bin/true"), defaults: defaults)
        // Available, as long as the system perl exists.
        #expect(present == .available)
        // Switched off.
        NowPlayingBridge.killSwitch.setEngaged(true, in: defaults)
        // Killed wins.
        #expect(
            NowPlayingBridge.availability(adapterURL: URL(fileURLWithPath: "/usr/bin/true"), defaults: defaults)
                == .killed)
    }
}
