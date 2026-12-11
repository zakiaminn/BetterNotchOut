// Foundation provides Date.
import Foundation
// SystemBridge provides the Now Playing types.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Tests for playback speed (MUS-11): the button's steps, what the model knows, and the scripts
/// sent to browsers.
@Suite @MainActor struct SpeedTests {
    /// The button steps 1× to 2× and wraps, and labels speeds without trailing zeros.
    @Test func steps() {
        // 1× goes to 1.25×.
        #expect(SpeedButton.next(after: 1) == 1.25)
        // 1.75× goes to 2×.
        #expect(SpeedButton.next(after: 1.75) == 2)
        // 2× wraps to 1×.
        #expect(SpeedButton.next(after: 2) == 1)
        // A speed set elsewhere goes to the next offered one.
        #expect(SpeedButton.next(after: 1.1) == 1.25)
        // Whole numbers.
        #expect(SpeedButton.label(1) == "1×")
        // Two decimals.
        #expect(SpeedButton.label(1.25) == "1.25×")
        // One decimal.
        #expect(SpeedButton.label(1.5) == "1.5×")
    }

    /// Apps report their speed; browsers keep the one we set until the item changes, and need
    /// the user's go-ahead.
    @Test func modelSpeed() {
        // A fresh model.
        let model = NowPlayingModel()
        // Nothing playing: no control.
        #expect(!model.canChangeSpeed)
        // A podcast at 1.5×.
        model.apply(
            NowPlayingState(
                isPlaying: true, bundleID: "com.apple.podcasts",
                info: NowPlayingInfo(
                    title: "Episode", artist: "Host", duration: 3000, elapsed: 0, timestamp: Date(),
                    playbackRate: 1.5)),
            ignored: false, spokenWordSkips: true)
        // Its speed.
        #expect(model.speed == 1.5)
        // Apps can always change.
        #expect(model.canChangeSpeed)
        // A video in a browser that reports 1×.
        let video = NowPlayingState(
            isPlaying: true, bundleID: "com.brave.Browser",
            info: NowPlayingInfo(
                title: "Clip", artist: "Channel", duration: 60, elapsed: 0, timestamp: Date(), playbackRate: 1))
        // Applied.
        model.apply(video, ignored: false, spokenWordSkips: true)
        // A new item starts at 1×.
        #expect(model.speed == 1)
        // Not without the user's go-ahead.
        #expect(!model.canChangeSpeed)
        // Opted in.
        model.browserSpeedApps = ["com.brave.Browser"]
        // Now it can.
        #expect(model.canChangeSpeed)
        // Set to 2× in the page.
        model.noteBrowserSpeed(2)
        // The browser still reports 1×.
        model.apply(video, ignored: false, spokenWordSkips: true)
        // What we set stays.
        #expect(model.speed == 2)
    }

    /// Each browser family gets its own AppleScript; Firefox gets none; speeds are clamped.
    @Test func scripts() throws {
        // Safari's form.
        let safari = try #require(BrowserSpeed.appleScript(bundleID: "com.apple.Safari", rate: 1.5))
        // Runs JavaScript in each tab.
        #expect(safari.contains("do JavaScript"))
        // Addressed by bundle ID.
        #expect(safari.contains("tell application id \"com.apple.Safari\""))
        // Chrome's form.
        let brave = try #require(BrowserSpeed.appleScript(bundleID: "com.brave.Browser", rate: 1.5))
        // Its command.
        #expect(brave.contains("execute t javascript"))
        // The speed goes in.
        #expect(brave.contains("playbackRate=1.5"))
        // Firefox can't run JavaScript from Apple Events.
        #expect(BrowserSpeed.appleScript(bundleID: "org.mozilla.firefox", rate: 1.5) == nil)
        // Too fast is clamped.
        #expect(BrowserSpeed.javaScript(rate: 9).contains("playbackRate=2.0"))
        // Not a number is normal speed.
        #expect(BrowserSpeed.javaScript(rate: .nan).contains("playbackRate=1.0"))
        // No double quotes inside, so the AppleScript string stays whole.
        #expect(!BrowserSpeed.javaScript(rate: 1).contains("\""))
    }
}
