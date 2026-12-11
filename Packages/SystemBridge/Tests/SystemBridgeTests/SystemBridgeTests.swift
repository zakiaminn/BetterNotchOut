// Foundation provides UserDefaults and UUID.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import SystemBridge

/// Tests for the kill-switch and availability pattern every bridge follows.
@Suite("System bridge pattern")
struct SystemBridgeTests {
    /// The name of a throwaway defaults suite, so tests never touch the real app's settings.
    let suiteName: String
    /// The throwaway suite itself.
    let defaults: UserDefaults

    /// Creates a fresh, empty defaults suite for each test.
    init() throws {
        // A unique suite name keeps parallel tests isolated.
        suiteName = "SystemBridgeTests.\(UUID().uuidString)"
        // Open the suite; it starts empty.
        defaults = try #require(UserDefaults(suiteName: suiteName))
    }

    /// The kill switch defaults to off and round-trips through defaults.
    @Test func killSwitchRoundTrips() {
        // A switch for an imaginary bridge.
        let killSwitch = KillSwitch(bridgeName: "Example")
        // The key follows the documented naming scheme.
        #expect(killSwitch.defaultsKey == "SystemBridge.Example.disabled")
        // Bridges are on until someone turns them off.
        #expect(killSwitch.isEngaged(in: defaults) == false)
        // Turn the bridge off.
        killSwitch.setEngaged(true, in: defaults)
        // The switch now reads as engaged.
        #expect(killSwitch.isEngaged(in: defaults))
        // Turn the bridge back on.
        killSwitch.setEngaged(false, in: defaults)
        // The key is removed, so the default applies again.
        #expect(defaults.object(forKey: killSwitch.defaultsKey) == nil)
    }

    /// SkyLight is present on every supported macOS, so the example bridge is available.
    @Test func skyLightIsAvailable() async {
        // A bridge reading the empty test suite, so its kill switch is off.
        let bridge = SkyLightBridge(defaultsSuiteName: suiteName)
        // All checks pass on a supported Mac.
        #expect(await bridge.availability() == .available)
        // With the bridge available, the private call returns a connection ID.
        #expect(await bridge.mainConnectionID() != nil)
    }

    /// An engaged kill switch makes the bridge refuse to call into the framework.
    @Test func killSwitchDisablesSkyLight() async {
        // Turn SkyLight off in the test suite.
        SkyLightBridge.killSwitch.setEngaged(true, in: defaults)
        // A bridge reading that suite.
        let bridge = SkyLightBridge(defaultsSuiteName: suiteName)
        // The bridge reports why it's off.
        #expect(await bridge.availability() == .killed)
        // And answers nil instead of calling the private function.
        #expect(await bridge.mainConnectionID() == nil)
    }

    /// A framework path that doesn't exist fails gracefully.
    @Test func missingFrameworkReturnsNil() {
        // dlopen of a bogus path must not crash.
        #expect(PrivateFramework(path: "/System/Library/PrivateFrameworks/DoesNotExist.framework/DoesNotExist") == nil)
    }
}
