// CoreGraphics provides CGMainDisplayID.
import CoreGraphics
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

    /// The capture bridge finds its symbol and answers; its kill switch turns it off.
    @Test func screenCaptureBridgeFollowsItsKillSwitch() async {
        // A bridge reading the empty test suite.
        let bridge = ScreenCaptureBridge(defaultsSuiteName: suiteName)
        // Available on a supported Mac.
        #expect(await bridge.availability() == .available)
        // It answers true or false (nothing may be recording during tests, so either is fine).
        #expect(await bridge.isCaptureActive() != nil)
        // Turn it off.
        ScreenCaptureBridge.killSwitch.setEngaged(true, in: defaults)
        // A fresh bridge reading that suite.
        let killed = ScreenCaptureBridge(defaultsSuiteName: suiteName)
        // Reports why it's off.
        #expect(await killed.availability() == .killed)
        // And answers nil.
        #expect(await killed.isCaptureActive() == nil)
    }

    /// The window-list queries answer without crashing and never count our own windows.
    @Test func windowListIgnoresOwnProcess() async {
        // The main display.
        let main = CGMainDisplayID()
        // Ask, ignoring our own process.
        let owners = await WindowListBridge.shared.fullScreenOwners(
            displays: [main], knownFullScreen: nil, ignoringPID: ProcessInfo.processInfo.processIdentifier)
        // Whatever is full screen, it isn't this test process.
        #expect(owners[main] != ProcessInfo.processInfo.processIdentifier)
        // The assertion query returns a set (possibly empty).
        _ = await WindowListBridge.shared.processesPreventingDisplaySleep()
    }

    /// Only a process's own windows count, and only those somebody can see.
    @Test func visibleWindows() async {
        // A window as the window server describes it.
        let window = { (owner: pid_t, alpha: Double, size: Double) -> [String: Any] in
            [
                kCGWindowOwnerPID as String: owner, kCGWindowAlpha as String: alpha,
                kCGWindowBounds as String: ["X": 0, "Y": 0, "Width": size, "Height": size],
            ]
        }
        // Its own.
        #expect(WindowListBridge.isVisible(window(7, 1, 300), processID: 7))
        // Somebody else's.
        #expect(!WindowListBridge.isVisible(window(8, 1, 300), processID: 7))
        // Faded out.
        #expect(!WindowListBridge.isVisible(window(7, 0, 300), processID: 7))
        // Too small to be more than a helper.
        #expect(!WindowListBridge.isVisible(window(7, 1, 1), processID: 7))
        // A process that can't exist shows nothing.
        #expect(await WindowListBridge.shared.isShowingWindow(processID: -1) == false)
    }

    /// Full-screen windows on notched Macs stop below the housing; SkyLight's answer still finds
    /// their owner, while the bounds-only fallback needs a window over the whole display.
    @Test func fullScreenOwnersMatchWindowsToDisplays() {
        // A 14" MacBook Pro display in window-list coordinates.
        let bounds = CGRect(x: 0, y: 0, width: 1800, height: 1169)
        // A full-screen window below the notch (pid 7) behind a small palette (pid 9).
        let windows: [(pid: pid_t, frame: CGRect)] = [
            (9, CGRect(x: 100, y: 100, width: 200, height: 200)),
            (7, CGRect(x: 0, y: 39, width: 1800, height: 1130)),
        ]
        // With SkyLight saying display 1 is full screen, the big window's owner is found.
        #expect(WindowListBridge.owners(windows: windows, displays: [(1, bounds)], knownFullScreen: [1]) == [1: 7])
        // With SkyLight saying nothing is full screen, nothing is.
        #expect(WindowListBridge.owners(windows: windows, displays: [(1, bounds)], knownFullScreen: []).isEmpty)
        // Without SkyLight, a window below the menu bar doesn't count (it could be a zoomed window).
        #expect(WindowListBridge.owners(windows: windows, displays: [(1, bounds)], knownFullScreen: nil).isEmpty)
        // But one covering the whole display does.
        let whole: [(pid: pid_t, frame: CGRect)] = [(5, bounds)]
        // Found.
        #expect(WindowListBridge.owners(windows: whole, displays: [(1, bounds)], knownFullScreen: nil) == [1: 5])
    }

    /// SkyLight's Space list is read per display UUID, and "Main" covers every display.
    @Test func spacesParseFullScreenDisplays() {
        // Display 1 full screen (type 4), display 2 on a desktop (type 0).
        let spaces: [[String: Any]] = [
            ["Display Identifier": "AAA", "Current Space": ["type": 4]],
            ["Display Identifier": "BBB", "Current Space": ["type": 0]],
        ]
        // Only display 1.
        #expect(SpacesBridge.fullScreenDisplays(in: spaces, displays: [(1, "AAA"), (2, "BBB")]) == [1])
        // Shared Spaces: one "Main" entry for every display.
        let shared: [[String: Any]] = [["Display Identifier": "Main", "Current Space": ["type": 4]]]
        // Both displays.
        #expect(SpacesBridge.fullScreenDisplays(in: shared, displays: [(1, "AAA"), (2, "BBB")]) == [1, 2])
        // Desktops everywhere: known, and empty.
        let desktops: [[String: Any]] = [["Display Identifier": "AAA", "Current Space": ["type": 0]]]
        // An empty set, not nil.
        #expect(SpacesBridge.fullScreenDisplays(in: desktops, displays: [(1, "AAA")]) == [])
        // A format we don't recognize gives nil, so the caller falls back to window frames.
        let changed: [[String: Any]] = [["Display Identifier": "AAA", "Current": ["kind": "fullscreen"]]]
        // Nil.
        #expect(SpacesBridge.fullScreenDisplays(in: changed, displays: [(1, "AAA")]) == nil)
    }

    /// The Spaces bridge answers on a supported Mac and its kill switch turns it off.
    @Test func spacesBridgeFollowsItsKillSwitch() async {
        // A bridge reading the empty test suite.
        let bridge = SpacesBridge(defaultsSuiteName: suiteName)
        // Available on a supported Mac.
        #expect(await bridge.availability() == .available)
        // It answers for the main display.
        #expect(await bridge.fullScreenDisplays([CGMainDisplayID()]) != nil)
        // Turn it off.
        SpacesBridge.killSwitch.setEngaged(true, in: defaults)
        // A fresh bridge reading that suite answers nil.
        #expect(await SpacesBridge(defaultsSuiteName: suiteName).fullScreenDisplays([CGMainDisplayID()]) == nil)
    }

    /// A framework path that doesn't exist fails gracefully.
    @Test func missingFrameworkReturnsNil() {
        // dlopen of a bogus path must not crash.
        #expect(PrivateFramework(path: "/System/Library/PrivateFrameworks/DoesNotExist.framework/DoesNotExist") == nil)
    }
}

/// Key strokes from the shared tap (CLIP-10). The tap itself needs Input Monitoring, so only the
/// stroke logic is tested here.
@Suite("Key strokes")
struct KeyStrokeTests {
    /// Modifiers and special keys are recognized.
    @Test func classifies() {
        // A plain "a".
        let plain = KeyStroke(characters: "a", keyCode: 0, flags: 0)
        // Typing, not a shortcut.
        #expect(!plain.hasCommandModifiers && !plain.movesCaret && !plain.isDeleteBackward)
        // ⌘A.
        let command = KeyStroke(characters: "a", keyCode: 0, flags: CGEventFlags.maskCommand.rawValue)
        // A shortcut.
        #expect(command.hasCommandModifiers)
        // ⌥A types a character, so it's not a shortcut.
        #expect(!KeyStroke(characters: "å", keyCode: 0, flags: CGEventFlags.maskAlternate.rawValue).hasCommandModifiers)
        // Left arrow moves the caret.
        #expect(KeyStroke(characters: "", keyCode: 123, flags: 0).movesCaret)
        // Delete.
        #expect(KeyStroke(characters: "\u{7f}", keyCode: 51, flags: 0).isDeleteBackward)
    }
}
