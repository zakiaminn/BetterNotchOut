import AppKit
import Foundation
import NotchKit
import NotchUI
import SystemBridge
import Testing

@testable import CursorEffects

/// Cursor effects: the scene, the inbox, and the feature with a fake pointer and hand-driven frames.
@MainActor
@Suite("Cursor effects")
struct CursorEffectsTests {
    /// Ripples and trail points expire; the trail is capped.
    @Test func sceneExpires() {
        // A scene.
        let scene = CursorScene()
        // A click at time 0.
        scene.clicked(at: CGPoint(x: 5, y: 5), isSecondary: false, at: 0)
        // Moves with a trail.
        for step in 0..<60 { scene.moved(to: CGPoint(x: step, y: 0), at: Double(step) * 0.001, keepsTrail: true) }
        // Capped.
        #expect(scene.snapshot.trail.count == CursorScene.maxTrail)
        // Most of the way through the ripple.
        scene.advance(to: 0.4)
        // Ripple still there; trail gone (older than its life).
        #expect(scene.snapshot.ripples.count == 1 && scene.snapshot.trail.isEmpty && scene.isAnimating)
        // Later.
        scene.advance(to: 1)
        // Nothing left to animate.
        #expect(!scene.isAnimating && scene.snapshot.pointer == CGPoint(x: 59, y: 0))
    }

    /// The inbox wakes once per burst and won't stop while events are waiting.
    @Test func inboxWakesOnce() {
        // An inbox.
        let inbox = PointerInbox()
        // The first move wakes.
        #expect(inbox.record(TapEvent(type: .mouseMoved, location: CGPoint(x: 1, y: 2))))
        // The next doesn't.
        #expect(!inbox.record(TapEvent(type: .rightMouseDown, location: CGPoint(x: 3, y: 4))))
        // Not quiet yet.
        #expect(!inbox.stopIfQuiet())
        // Drained.
        let contents = inbox.drain()
        // The last place and the click.
        #expect(
            contents.location == CGPoint(x: 3, y: 4)
                && contents.clicks == [.init(location: CGPoint(x: 3, y: 4), isSecondary: true)])
        // Quiet now.
        #expect(inbox.stopIfQuiet())
        // The next event wakes again.
        #expect(inbox.record(TapEvent(type: .mouseMoved)))
    }

    /// On: listens without keys, ripples, scales and hides the pointer; off: everything comes back.
    @Test func featureFlow() async throws {
        // A tap that never installs.
        let tap = EventTapCenter.detached()
        // A pointer at its usual size.
        let pointer = MemoryPointerControl(scale: 1.5)
        // Hand-driven frames.
        let frames = HandFrames()
        // Settings of their own.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // Twice the size.
        settings.set(2.0, for: CursorEffectsSettings.pointerScale)
        // Hide quickly when idle.
        settings.set(true, for: CursorEffectsSettings.hideWhenIdle)
        // A tenth of a second.
        settings.set(0.1, for: CursorEffectsSettings.idleSeconds)
        // The context.
        let context = FeatureContext(
            featureID: CursorEffectsFeature.id, settings: settings, permissions: PermissionsCenter(),
            tabs: TabRegistry())
        // The feature.
        let feature = CursorEffectsFeature(
            context: context,
            environment: CursorEffectsEnvironment(
                tapCenter: tap, pointer: pointer, makeFrames: { _ in frames }, modifiers: { [.control, .option] },
                showsWindows: false))
        // Started, off.
        try await feature.start()
        // No tap while off.
        #expect(tap.wanted == nil)
        // On.
        feature.turnOn()
        // Pointer events only: no keys, so no permission.
        #expect(tap.wanted?.mask.includesKeyboard == false && tap.wanted?.mask.contains(.leftMouseDown) == true)
        // A move and a click.
        tap.deliver(TapEvent(type: .mouseMoved, location: CGPoint(x: 100, y: 80)))
        // The click.
        tap.deliver(TapEvent(type: .leftMouseDown, location: CGPoint(x: 100, y: 80)))
        // Frames start.
        try await waitUntil { frames.isRunning }
        // One frame.
        frames.tick(10)
        // The halo's place, a ripple, and the spotlight (⌃⌥ held).
        #expect(
            feature.scene.snapshot.pointer == CGPoint(x: 100, y: 80) && feature.scene.snapshot.ripples.count == 1
                && feature.scene.snapshot.spotlight)
        // The pointer doubled.
        try await waitUntil { await pointer.scale() == 3 }
        // Frames keep running while the spotlight shows.
        frames.tick(12)
        // Still running.
        #expect(frames.isRunning)
        // Off.
        feature.turnOff()
        // Stopped (waits for the pointer work).
        await feature.stop()
        // The size afterwards.
        let scale = await pointer.scale()
        // Whether hidden afterwards.
        let hidden = await pointer.isHidden
        // Size back, pointer shown, no tap.
        #expect(scale == 1.5 && !hidden && tap.wanted == nil && !frames.isRunning)
    }

    /// A still pointer hides after the idle time and comes back on the next move.
    @Test func hidesWhenIdle() async throws {
        // A tap that never installs.
        let tap = EventTapCenter.detached()
        // A pointer.
        let pointer = MemoryPointerControl()
        // Hand-driven frames.
        let frames = HandFrames()
        // Settings of their own.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard)
        // Hide quickly when idle.
        settings.set(true, for: CursorEffectsSettings.hideWhenIdle)
        // A tenth of a second.
        settings.set(0.1, for: CursorEffectsSettings.idleSeconds)
        // The context.
        let context = FeatureContext(
            featureID: CursorEffectsFeature.id, settings: settings, permissions: PermissionsCenter(),
            tabs: TabRegistry())
        // The feature, with no modifiers held.
        let feature = CursorEffectsFeature(
            context: context,
            environment: CursorEffectsEnvironment(
                tapCenter: tap, pointer: pointer, makeFrames: { _ in frames }, modifiers: { [] }, showsWindows: false))
        // Started.
        try await feature.start()
        // On.
        feature.turnOn()
        // A move.
        tap.deliver(TapEvent(type: .mouseMoved, location: CGPoint(x: 10, y: 10)))
        // Frames start.
        try await waitUntil { frames.isRunning }
        // The move is drawn.
        frames.tick(1)
        // Settled and quiet: frames stop.
        frames.tick(2)
        // Stopped.
        #expect(!frames.isRunning)
        // Hidden after the idle time.
        try await waitUntil { await pointer.isHidden }
        // Moved again.
        tap.deliver(TapEvent(type: .mouseMoved, location: CGPoint(x: 20, y: 10)))
        // Frames again.
        try await waitUntil { frames.isRunning }
        // The move is drawn.
        frames.tick(3)
        // Shown again.
        try await waitUntil { await !pointer.isHidden }
        // Stopped.
        await feature.stop()
    }

    /// Waits up to two seconds for a condition.
    /// - Parameter condition: The condition.
    private func waitUntil(_ condition: @MainActor () async -> Bool) async throws {
        // Two hundred tries.
        for _ in 0..<200 where !(await condition()) { try await Task.sleep(for: .milliseconds(10)) }
        // Met.
        #expect(await condition())
    }
}

/// Frames that tick only when the test says.
@MainActor
private final class HandFrames: FrameSource {
    /// The tick, while running.
    private var handler: (@MainActor (TimeInterval) -> Void)?
    /// The last time given.
    private(set) var now: TimeInterval = 0
    /// Whether running.
    var isRunning: Bool { handler != nil }

    /// Starts.
    /// - Parameter tick: The tick.
    func start(_ tick: @escaping @MainActor (TimeInterval) -> Void) {
        // Kept.
        handler = tick
    }

    /// Stops.
    func stop() {
        // Dropped.
        handler = nil
    }

    /// One frame.
    /// - Parameter time: Its time.
    func tick(_ time: TimeInterval) {
        // Remembered.
        now = time
        // Called.
        handler?(time)
    }
}
