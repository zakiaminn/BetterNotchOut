// AppKit provides NSImage and NSBitmapImageRep.
import AppKit
// Foundation provides Date and Data.
import Foundation
// SystemBridge provides the Now Playing types.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Tests for the Now Playing feature's rules (MUS-01, MUS-10, MUS-15).
@MainActor
@Suite("Now Playing")
struct NowPlayingTests {
    /// A playing state for a song.
    /// - Parameters:
    ///   - title: The song.
    ///   - playing: Whether it's playing.
    ///   - elapsed: Its position.
    static func song(_ title: String, playing: Bool = true, elapsed: Double = 0) -> NowPlayingState {
        // A plain song from a music app.
        NowPlayingState(
            isPlaying: playing, bundleID: "com.apple.Music",
            info: NowPlayingInfo(
                title: title, artist: "Band", album: "Album", duration: 200, elapsed: elapsed, timestamp: Date(),
                playbackRate: playing ? 1 : 0))
    }

    /// Calls never show; browsers only when wanted; the user's list always wins.
    @Test func ignoredApps() {
        // Zoom is a call app.
        #expect(NowPlayingModel.isIgnored(bundleIDs: ["us.zoom.xos"], includeBrowsers: true, ignoredApps: []))
        // Music isn't.
        #expect(!NowPlayingModel.isIgnored(bundleIDs: ["com.apple.Music"], includeBrowsers: true, ignoredApps: []))
        // A browser with browsers on.
        #expect(!NowPlayingModel.isIgnored(bundleIDs: ["com.brave.Browser"], includeBrowsers: true, ignoredApps: []))
        // A browser with browsers off.
        #expect(NowPlayingModel.isIgnored(bundleIDs: ["com.brave.Browser"], includeBrowsers: false, ignoredApps: []))
        // The user's own list, matched on the parent too.
        #expect(
            NowPlayingModel.isIgnored(
                bundleIDs: [nil, "com.spotify.client"], includeBrowsers: true, ignoredApps: ["com.spotify.client"]))
    }

    /// Podcasts are found by app or by media type.
    @Test func spokenWord() {
        // The Podcasts app.
        #expect(NowPlayingModel.isSpokenWord(bundleID: "com.apple.podcasts", mediaType: nil))
        // A media type that says podcast.
        #expect(
            NowPlayingModel.isSpokenWord(bundleID: "com.example.player", mediaType: "MRMediaRemoteMediaTypePodcast"))
        // Music isn't.
        #expect(!NowPlayingModel.isSpokenWord(bundleID: "com.apple.Music", mediaType: "MRMediaRemoteMediaTypeMusic"))
    }

    /// The model reports new items, playback changes and clearing, and ignores position updates.
    @Test func changes() {
        // A fresh model.
        let model = NowPlayingModel()
        // The first song.
        #expect(model.apply(Self.song("One"), ignored: false, spokenWordSkips: true) == .newItem)
        // The same song further on: nothing new.
        #expect(model.apply(Self.song("One", elapsed: 30), ignored: false, spokenWordSkips: true) == .none)
        // Paused.
        #expect(model.apply(Self.song("One", playing: false), ignored: false, spokenWordSkips: true) == .playback)
        // A different song.
        #expect(model.apply(Self.song("Two"), ignored: false, spokenWordSkips: true) == .newItem)
        // The title shows.
        #expect(model.displayTitle == "Two")
        // Artist and album together.
        #expect(model.displaySubtitle == "Band — Album")
        // Nothing playing any more.
        #expect(model.apply(NowPlayingState(isPlaying: false), ignored: false, spokenWordSkips: true) == .cleared)
        // Empty.
        #expect(!model.hasItem)
        // Clearing again changes nothing.
        #expect(model.apply(NowPlayingState(isPlaying: false), ignored: false, spokenWordSkips: true) == .none)
        // An ignored app's song never shows.
        #expect(model.apply(Self.song("Three"), ignored: true, spokenWordSkips: true) == .none)
        // Still empty.
        #expect(!model.hasItem)
    }

    /// Artwork is decoded small and gives a color bright enough for black.
    @Test func artworkAndAccent() throws {
        // The sRGB color space.
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        // A dark red 64 × 64 picture, drawn with Core Graphics.
        let context = try #require(
            CGContext(
                data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // Dark red.
        context.setFillColor(CGColor(srgbRed: 0.4, green: 0.05, blue: 0.05, alpha: 1))
        // Fill it all.
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        // The picture.
        let picture = try #require(context.makeImage())
        // Wrapped for PNG encoding.
        let bitmap = NSBitmapImageRep(cgImage: picture)
        // As PNG bytes, like artwork data.
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        // Decoded at most 32 px.
        let image = try #require(NowPlayingModel.downsample(data, maxPixels: 32))
        // Downsampled.
        #expect(image.width <= 32)
        // Its color.
        let accent = try #require(NowPlayingModel.accentColor(of: image))
        // Still red.
        #expect(accent.red > accent.green && accent.red > accent.blue, "\(accent)")
        // Brightened for the black island.
        #expect(accent.red >= 0.7)
    }

    /// Times read as m:ss, or h:mm:ss past an hour.
    @Test func timeFormat() {
        // Seconds.
        #expect(NowPlayingTabView.format(5) == "0:05")
        // Minutes.
        #expect(NowPlayingTabView.format(125.9) == "2:05")
        // Hours.
        #expect(NowPlayingTabView.format(3725) == "1:02:05")
        // Never negative.
        #expect(NowPlayingTabView.format(-4) == "0:00")
    }
}
