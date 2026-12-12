// Foundation provides defaults suites.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import SystemBridge

/// The motion sensor's checks and report format. The sensor is never opened.
@Suite("Motion bridge")
struct MotionBridgeTests {
    /// The kill switch turns the bridge off, and a killed bridge never starts.
    @Test func killSwitch() async {
        // A suite of its own.
        let suite = "motion-\(UUID().uuidString)"
        // Off.
        MotionBridge.killSwitch.setEngaged(true, in: UserDefaults(suiteName: suite) ?? .standard)
        // The bridge.
        let bridge = MotionBridge(defaultsSuiteName: suite)
        // It says so.
        #expect(await bridge.availability() == .killed)
        // And doesn't start.
        #expect(await bridge.start { _ in } == false)
    }

    /// Looking the sensor up gives some answer on every Mac.
    @Test func lookup() async {
        // With the switch off.
        let bridge = MotionBridge(defaultsSuiteName: "motion-\(UUID().uuidString)")
        // Whatever this Mac has.
        #expect(await bridge.availability() != .killed)
    }

    /// Three little-endian numbers after a six-byte header, 65,536 to the g.
    @Test func reports() {
        // The header.
        var report = [UInt8](repeating: 0, count: 6)
        // Half a g, none, and one g down.
        for value in [Int32(32_768), 0, -65_536] { withUnsafeBytes(of: value.littleEndian) { report += Array($0) } }
        // The rest.
        report += [0, 0, 0, 0]
        // Read.
        #expect(MotionBridge.sample(from: report, at: 1) == MotionSample(time: 1, x: 0.5, y: 0, z: -1))
        // Something else.
        #expect(MotionBridge.sample(from: [1, 2, 3], at: 1) == nil)
    }
}
