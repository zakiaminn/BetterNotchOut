// CoreGraphics provides CGMainDisplayID.
import CoreGraphics
// Foundation provides UserDefaults and UUID.
import Foundation
// Swift Testing.
import Testing
// os provides the lock around counts.
import os

// SystemBridge is under test.
@testable import SystemBridge

/// The display brightness and keyboard backlight bridges: kill switches, and read-only calls.
struct BrightnessBridgeTests {
    /// A private defaults suite with both kill switches engaged.
    static func killedSuite() -> String {
        // A unique name.
        let name = "brightness-tests-\(UUID().uuidString)"
        // The suite.
        let defaults = UserDefaults(suiteName: name) ?? .standard
        // Display brightness off.
        DisplayBrightnessBridge.killSwitch.setEngaged(true, in: defaults)
        // Keyboard backlight off.
        KeyboardBacklightBridge.killSwitch.setEngaged(true, in: defaults)
        // Ready.
        return name
    }

    /// Engaged kill switches turn both bridges off: nothing reads or changes.
    @Test func killSwitchesTurnThemOff() async {
        // The suite.
        let suite = Self.killedSuite()
        // Display brightness, switched off.
        let display = DisplayBrightnessBridge(defaultsSuiteName: suite)
        // Reports it, reads nothing, changes nothing.
        #expect(await display.availability() == .killed)
        // Nothing read.
        #expect(await display.brightness(of: CGMainDisplayID()) == nil)
        // Nothing set.
        #expect(await !display.setBrightness(0.5, of: CGMainDisplayID()))
        // Nothing listened to.
        #expect(await display.observe([CGMainDisplayID()]) {} == nil)
        // Keyboard backlight, switched off.
        let keyboard = KeyboardBacklightBridge(defaultsSuiteName: suite)
        // Reports it.
        #expect(await keyboard.availability() == .killed)
        // Lists nothing.
        #expect(await keyboard.keyboardIDs().isEmpty)
    }

    /// With the bridges on, reading works or reports why not; nothing is written.
    @Test func readsWithoutWriting() async {
        // A suite with nothing engaged.
        let suite = "brightness-tests-\(UUID().uuidString)"
        // Display brightness.
        let display = DisplayBrightnessBridge(defaultsSuiteName: suite)
        // Available on this Mac, or a reason.
        if await display.availability().isAvailable, await display.canChange(CGMainDisplayID()) {
            // A built-in display's level is within range.
            if let level = await display.brightness(of: CGMainDisplayID()) { #expect((0...1).contains(level)) }
        }
        // Keyboard backlight.
        let keyboard = KeyboardBacklightBridge(defaultsSuiteName: suite)
        // Each listed keyboard reads within range.
        for id in await keyboard.keyboardIDs() {
            // Its level.
            if let level = await keyboard.brightness(of: id) { #expect((0...1).contains(level)) }
        }
    }

    /// macOS's message finds its listener by the number it was given, on any thread; one that comes too late finds
    /// nobody. Called here as macOS would, without a display.
    @Test func messagesFindTheirListener() async {
        // How often each was told.
        let told = OSAllocatedUnfairLock(initialState: [0, 0])
        // Two listeners.
        let first = BrightnessListeners.add { told.withLock { $0[0] += 1 } }
        // With numbers of their own.
        let second = BrightnessListeners.add { told.withLock { $0[1] += 1 } }
        // Never 0, which macOS would hand back as nothing at all.
        #expect(first != 0 && second != 0 && first != second)
        // From another thread.
        await Task.detached {
            // The second one's, twice.
            for _ in 0..<2 { BrightnessListeners.callback(nil, .init(bitPattern: second), nil, nil, nil) }
        }.value
        // Only that one.
        #expect(told.withLock { $0 } == [0, 2])
        // It stops.
        BrightnessListeners.remove(second)
        // Too late.
        BrightnessListeners.callback(nil, .init(bitPattern: second), nil, nil, nil)
        // The other one's.
        BrightnessListeners.callback(nil, .init(bitPattern: first), nil, nil, nil)
        // Without a number.
        BrightnessListeners.callback(nil, nil, nil, nil, nil)
        // Only the first was told.
        #expect(told.withLock { $0 } == [1, 2])
        // Clean up.
        BrightnessListeners.remove(first)
    }

    /// The memory doubles change only known devices.
    @Test func memoryDoubles() async {
        // One display.
        let display = MemoryDisplayBrightness(levels: [1: 0.5])
        // Known: set.
        #expect(await display.setBrightness(2, of: 1))
        // And clamped.
        #expect(await display.brightness(of: 1) == 1)
        // Unknown: refused.
        #expect(await !display.setBrightness(0.3, of: 2))
        // One keyboard, bridge missing.
        let keyboard = MemoryKeyboardBacklight(levels: [7: 0.2], availability: .frameworkMissing(path: "x"))
        // Lists nothing.
        #expect(await keyboard.keyboardIDs().isEmpty)
        // Changes nothing.
        #expect(await !keyboard.setBrightness(1, of: 7))
    }
}
