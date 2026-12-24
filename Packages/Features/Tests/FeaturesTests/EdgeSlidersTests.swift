import CoreGraphics
import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import SystemBridge
import Testing

@testable import EdgeSliders

/// Trackpad edge sliders: recognizing slides, and the feature against fake levels (the real
/// volume, brightness and backlight are never touched).
@MainActor
@Suite("Edge sliders")
struct EdgeSlidersTests {
    /// A finger along the right edge from y to y, in small moves.
    static func slide(x: Float, from start: Float, to end: Float, id: Int32 = 1) -> [[TouchPoint]] {
        // Moves of 0.01.
        let count = Int((abs(end - start) / 0.01).rounded())
        // Each frame.
        return (0...count).map { index in
            [TouchPoint(id: id, x: x, y: start + (end - start) * Float(index) / Float(count))]
        }
    }

    /// Sliding up the right edge makes one step per 0.04 of travel.
    @Test func recognisesSlides() {
        // Both side edges.
        var recognizer = EdgeRecognizer(edges: [.left, .right])
        // Up the right edge from 0.3 to 0.62.
        let steps = Self.slide(x: 0.97, from: 0.3, to: 0.62).compactMap { recognizer.feed($0) }
        // All on the right edge, adding up to 8 steps.
        #expect(steps.allSatisfy { $0.edge == .right } && steps.map(\.count).reduce(0, +) == 8)
        // Lifted.
        #expect(recognizer.feed([]) == nil)
        // Down the left edge.
        let down = Self.slide(x: 0.02, from: 0.8, to: 0.6, id: 2).compactMap { recognizer.feed($0) }
        // Five steps down.
        #expect(down.map(\.count).reduce(0, +) == -5 && down.first?.edge == .left)
    }

    /// Pointer moves, two fingers, unused edges and the middle of the pad never make steps.
    @Test func ignoresOtherTouches() {
        // Only the right edge.
        var recognizer = EdgeRecognizer(edges: [.right])
        // Starting in the edge but moving inward first.
        let inward = (0...10).map { [TouchPoint(id: 1, x: 0.97 - Float($0) * 0.02, y: 0.5 + Float($0) * 0.005)] }
        // No steps.
        #expect(inward.compactMap { recognizer.feed($0) }.isEmpty)
        // Lifted.
        _ = recognizer.feed([])
        // The left edge isn't in use.
        #expect(Self.slide(x: 0.02, from: 0.2, to: 0.8).compactMap { recognizer.feed($0) }.isEmpty)
        // Lifted.
        _ = recognizer.feed([])
        // The middle of the pad.
        #expect(Self.slide(x: 0.5, from: 0.2, to: 0.8).compactMap { recognizer.feed($0) }.isEmpty)
        // Lifted.
        _ = recognizer.feed([])
        // Two fingers along the edge (a scroll).
        let twoFingers = Self.slide(x: 0.97, from: 0.2, to: 0.8).map { $0 + [TouchPoint(id: 9, x: 0.9, y: 0.5)] }
        // No steps.
        #expect(twoFingers.compactMap { recognizer.feed($0) }.isEmpty)
    }

    /// A slide that wanders off the edge stops stepping.
    @Test func stopsWhenLeavingTheEdge() {
        // The right edge.
        var recognizer = EdgeRecognizer(edges: [.right])
        // Up the edge a little.
        let first = Self.slide(x: 0.97, from: 0.3, to: 0.42).compactMap { recognizer.feed($0) }
        // Then far inward and on up.
        let later = (0...20).compactMap { recognizer.feed([TouchPoint(id: 1, x: 0.6, y: 0.42 + Float($0) * 0.02)]) }
        // Steps only from the first part.
        #expect(first.map(\.count).reduce(0, +) == 3 && later.isEmpty)
    }

    /// Slides change the fake volume and brightness, show a level, and the trackpad is read only while an edge is in use.
    @Test func featureFlow() async throws {
        // Fake touches.
        let touches = MemoryTouchSource()
        // Fake audio at half volume.
        let audio = MemoryAudioHardware(
            devices: [
                AudioDevice(id: 1, uid: "out", name: "Speakers", hasOutput: true, hasInput: false, transport: .builtIn)
            ],
            defaults: [.output: 1])
        // Half.
        audio.volumes[MemoryAudioHardware.Key(1, .output)] = 0.5
        // Fake display at 0.2.
        let display = MemoryDisplayBrightness(levels: [7: 0.2])
        // Fake backlight.
        let backlight = MemoryKeyboardBacklight(levels: [3: 0.5])
        // Popups shown.
        let popups = PopupRecorder()
        // Settings of their own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // The context.
        let context = FeatureContext(
            featureID: EdgeSlidersFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: popups.center())
        // The feature.
        let feature = EdgeSlidersFeature(
            context: context,
            environment: EdgeSlidersEnvironment(
                touches: touches, audio: audio, display: display, backlight: backlight, displayID: { 7 }))
        // Started.
        try await feature.start()
        // Reading the trackpad (left and right are in use by default).
        #expect(feature.isListening && touches.isStarted)
        // Up the right edge by 0.12: three steps of 4%.
        for frame in Self.slide(x: 0.97, from: 0.3, to: 0.42) { touches.send(frame) }
        // Lifted.
        touches.send([])
        // Louder.
        try await waitUntil { abs((audio.volumes[MemoryAudioHardware.Key(1, .output)] ?? 0) - 0.62) < 0.001 }
        // Down the left edge by 0.08: two steps.
        for frame in Self.slide(x: 0.02, from: 0.6, to: 0.52, id: 2) { touches.send(frame) }
        // Lifted.
        touches.send([])
        // Dimmer, not below zero.
        try await waitUntil { abs((await display.levels[7] ?? 1) - 0.12) < 0.001 }
        // A level was shown.
        #expect(popups.popups.last?.level != nil)
        // Every edge set to nothing.
        for edge in TrackpadEdge.allCases {
            settings.set(EdgeAction.none.rawValue, for: EdgeSlidersSettings.key(for: edge))
        }
        // The trackpad is no longer read.
        try await waitUntil { !feature.isListening && !touches.isStarted }
        // Stopped.
        await feature.stop()
        // The backlight was never touched.
        #expect(await backlight.levels[3] == 0.5)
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
