import Foundation
import Testing
import os

@testable import SystemBridge

/// The multitouch bridge's checks, without starting a real trackpad.
@Suite("Multitouch bridge")
struct MultitouchBridgeTests {
    /// The kill switch turns the bridge off, and a killed bridge never starts.
    @Test func killSwitch() async {
        // A private defaults suite.
        let suite = "touch-\(UUID().uuidString)"
        // Engaged.
        MultitouchBridge.killSwitch.setEngaged(true, in: UserDefaults(suiteName: suite) ?? .standard)
        // A bridge reading it.
        let bridge = MultitouchBridge(defaultsSuiteName: suite)
        // Off.
        #expect(await bridge.availability() == .killed)
        // Never starts.
        #expect(await bridge.start { _ in } == false)
    }

    /// The real symbols resolve on this Mac (looked up, never called).
    @Test func symbolsResolve() async {
        // A bridge with its own (empty) suite.
        let bridge = MultitouchBridge(defaultsSuiteName: "touch-\(UUID().uuidString)")
        // Every symbol found.
        #expect(await bridge.availability() == .available)
    }

    /// The fake delivers frames only while started.
    @Test func memorySource() async {
        // A fake.
        let source = MemoryTouchSource()
        // Frames seen.
        let seen = Counter()
        // Started.
        await source.start { _ in seen.bump() }
        // One frame.
        source.send([TouchPoint(id: 1, x: 0.5, y: 0.5)])
        // Stopped.
        await source.stop()
        // Ignored.
        source.send([])
        // Only the first.
        #expect(seen.value == 1 && !source.isStarted)
    }
}

/// Counts from any thread.
private final class Counter: Sendable {
    /// The count.
    private let count = OSAllocatedUnfairLock(initialState: 0)
    /// The current value.
    var value: Int { count.withLock { $0 } }
    /// Adds one.
    func bump() { count.withLock { $0 += 1 } }
}
