import Foundation
import Testing

@testable import SystemBridge

/// The cursor bridge's checks, without ever changing the real pointer.
@Suite("Cursor bridge")
struct CursorBridgeTests {
    /// The kill switch turns the bridge off, and a killed bridge refuses every change.
    @Test func killSwitch() async {
        // A private defaults suite.
        let suite = "cursor-\(UUID().uuidString)"
        // Engaged.
        CursorBridge.killSwitch.setEngaged(true, in: UserDefaults(suiteName: suite) ?? .standard)
        // A bridge reading it.
        let bridge = CursorBridge(defaultsSuiteName: suite)
        // Off.
        #expect(await bridge.availability() == .killed)
        // No size.
        #expect(await bridge.scale() == nil)
        // No change.
        #expect(await bridge.setScale(2) == false)
        // No hiding.
        #expect(await bridge.setHidden(true) == false)
        // Showing what was never hidden is a no-op.
        #expect(await bridge.setHidden(false) == true)
    }

    /// The real symbols resolve on this Mac (looked up, never called).
    @Test func symbolsResolve() async {
        // A bridge with its own (empty) suite.
        let bridge = CursorBridge(defaultsSuiteName: "cursor-\(UUID().uuidString)")
        // Every symbol found.
        #expect(await bridge.availability() == .available)
    }

    /// The fake clamps sizes and refuses hiding when unavailable.
    @Test func memoryControl() async {
        // Available.
        let pointer = MemoryPointerControl(scale: 1.5)
        // Too big.
        await pointer.setScale(9)
        // Clamped.
        #expect(await pointer.scale() == 4)
        // Unavailable.
        let killed = MemoryPointerControl(availability: .killed)
        // Refused.
        #expect(await killed.setHidden(true) == false)
    }
}
