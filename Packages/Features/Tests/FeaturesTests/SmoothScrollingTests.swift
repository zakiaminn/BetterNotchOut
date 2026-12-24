import CoreGraphics
import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import SystemBridge
import Testing
import os

@testable import SmoothScrolling

/// Smooth scrolling: which events glide, how the glide eases out, and the feature's permission handling.
@MainActor
@Suite("Smooth scrolling")
struct SmoothScrollingTests {
    /// Only plain wheel notches for apps that aren't excluded glide.
    @Test func decidesWhatGlides() {
        // Game 7 excluded; app 3 in front.
        let policy = ScrollPolicy(pointsPerLine: 40, excluded: [7], frontmost: 3)
        // A notch down for app 5.
        let notch = TapEvent(type: .scrollWheel, targetProcessID: 5, scrollLines: -1)
        // Glides 40 points.
        #expect(policy.glide(for: notch).map { [$0.dy, $0.dx] } == [-40, 0])
        // Trackpad scrolls pass.
        #expect(policy.glide(for: TapEvent(type: .scrollWheel, scrollLines: -1, isContinuous: true)) == nil)
        // Our own steps pass.
        #expect(policy.glide(for: TapEvent(type: .scrollWheel, scrollLines: -1, userData: ScrollPoster.marker)) == nil)
        // ⌘-scroll (zoom) passes.
        #expect(policy.glide(for: TapEvent(type: .scrollWheel, flags: .maskCommand, scrollLines: 1)) == nil)
        // The game passes.
        #expect(policy.glide(for: TapEvent(type: .scrollWheel, targetProcessID: 7, scrollLines: 1)) == nil)
        // No target: the app in front decides, and it isn't excluded.
        #expect(policy.glide(for: TapEvent(type: .scrollWheel, scrollLines: 2))?.dy == 80)
        // Excluded app in front.
        #expect(
            ScrollPolicy(excluded: [3], frontmost: 3).glide(for: TapEvent(type: .scrollWheel, scrollLines: 2)) == nil)
        // Point-only wheels.
        #expect(policy.glide(for: TapEvent(type: .scrollWheel, scrollPoints: 10))?.dy == 40)
    }

    /// Games are recognised by their declared category.
    @Test func recognisesGames() {
        // The games category.
        #expect(SmoothScrollingFeature.isGameCategory("public.app-category.games"))
        // A games subcategory.
        #expect(SmoothScrollingFeature.isGameCategory("public.app-category.action-games"))
        // Not a game.
        #expect(!SmoothScrollingFeature.isGameCategory("public.app-category.productivity"))
        // None declared.
        #expect(!SmoothScrollingFeature.isGameCategory(nil))
    }

    /// A notch's distance is posted in whole points, largest first, and adds up exactly.
    @Test func easesOut() {
        // The posts.
        let posts = Posts()
        // A hand-stepped scroller.
        let scroller = SmoothScroller(usesTimer: false) { dy, dx in posts.add(dy, dx) }
        // A fifth each frame.
        scroller.setShare(0.2)
        // A notch.
        scroller.add(dy: 120, dx: 0)
        // Frames until done.
        var frames = 0
        // Stepped.
        while scroller.stepNow(), frames < 500 { frames += 1 }
        // One more to post the rest.
        scroller.stepNow()
        // The steps.
        let steps = posts.all.map(\.0)
        // All of it, no more.
        #expect(steps.reduce(0, +) == 120)
        // Easing out: never growing.
        #expect(zip(steps, steps.dropFirst()).allSatisfy { $0 >= $1 } && steps.first == 24)
        // Finished in a sensible number of frames.
        #expect(frames > 10 && frames < 60)
    }

    /// Turning the wheel the other way drops the old glide.
    @Test func reversesCleanly() {
        // The posts.
        let posts = Posts()
        // A hand-stepped scroller.
        let scroller = SmoothScroller(usesTimer: false) { dy, dx in posts.add(dy, dx) }
        // Half each frame.
        scroller.setShare(0.5)
        // Down.
        scroller.add(dy: 100, dx: 0)
        // One frame.
        scroller.stepNow()
        // Up.
        scroller.add(dy: -40, dx: 0)
        // To the end.
        for _ in 0..<100 { scroller.stepNow() }
        // 50 went down, then exactly 40 up (the other 50 were dropped).
        #expect(posts.all.map(\.0).reduce(0, +) == 10 && posts.all.first?.0 == 50)
    }

    /// Smooths only while Accessibility is allowed; swallows wheel notches and lets the rest through.
    @Test func featureFlow() async throws {
        // A tap that never installs.
        let tap = EventTapCenter.detached()
        // The posts.
        let posts = Posts()
        // Permissions with a stand-in Accessibility answer.
        let permissions = PermissionsCenter()
        // Whether allowed.
        let allowed = OSAllocatedUnfairLock(initialState: false)
        // Settings of their own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // The context.
        let context = FeatureContext(
            featureID: SmoothScrollingFeature.id, settings: settings, permissions: permissions, tabs: TabRegistry())
        // A game and a normal app.
        let apps = [
            ScrollApp(pid: 7, bundleID: "com.example.game", isGame: true),
            ScrollApp(pid: 5, bundleID: "com.example.notes", isGame: false),
        ]
        // The feature.
        let feature = SmoothScrollingFeature(
            context: context,
            environment: SmoothScrollingEnvironment(
                tapCenter: tap, post: { dy, dx in posts.add(dy, dx) }, usesTimer: false, runningApps: { apps },
                frontmost: { 5 }))
        // Started.
        try await feature.start()
        // The stand-in answer, registered after start.
        permissions.register(
            PermissionDescriptor(
                permission: .accessibility, title: "Test", reason: "Test", settingsURL: URL(fileURLWithPath: "/"),
                suggestsRestartAfterGrant: false, check: { allowed.withLock { $0 } ? .granted : .denied }, request: {}))
        // Read.
        await permissions.refresh()
        // Not allowed: nothing is filtered.
        #expect(!feature.isSmoothing && tap.wanted == nil)
        // Allowed.
        allowed.withLock { $0 = true }
        // Read again (fires the change).
        await permissions.refresh()
        // Applied.
        feature.updateTap()
        // Filtering wheel events.
        #expect(feature.isSmoothing && tap.wanted?.filters == true && tap.wanted?.mask.contains(.scrollWheel) == true)
        // A notch for the notes app is replaced.
        #expect(tap.deliver(TapEvent(type: .scrollWheel, targetProcessID: 5, scrollLines: -1)) == .swallow)
        // The glide runs.
        #expect(feature.scroller.stepNow())
        // Something was posted.
        #expect(posts.all.first?.0 == -8)
        // The game's notch passes.
        #expect(tap.deliver(TapEvent(type: .scrollWheel, targetProcessID: 7, scrollLines: -1)) == .pass)
        // Trackpad scrolls pass.
        #expect(
            tap.deliver(TapEvent(type: .scrollWheel, targetProcessID: 5, scrollLines: -1, isContinuous: true)) == .pass)
        // The notes app excluded by the user.
        settings.set(["com.example.notes"], for: SmoothScrollingSettings.excludedApps)
        // Now it passes too.
        #expect(tap.deliver(TapEvent(type: .scrollWheel, targetProcessID: 5, scrollLines: -1)) == .pass)
        // Taken away.
        allowed.withLock { $0 = false }
        // Read again.
        await permissions.refresh()
        // Applied.
        feature.updateTap()
        // No filter left.
        #expect(!feature.isSmoothing && tap.wanted == nil)
        // Stopped.
        await feature.stop()
    }
}

/// Collects posted steps from any thread.
private final class Posts: Sendable {
    /// The steps.
    private let steps = OSAllocatedUnfairLock(initialState: [(Double, Double)]())

    /// Every step so far.
    var all: [(Double, Double)] {
        // Copied out.
        steps.withLock { $0 }
    }

    /// Adds one.
    /// - Parameters:
    ///   - dy: Vertical.
    ///   - dx: Horizontal.
    func add(_ dy: Double, _ dx: Double) {
        // Appended.
        steps.withLock { $0.append((dy, dx)) }
    }
}
