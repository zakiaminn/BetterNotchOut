// AppKit provides NSEvent, which the keys are compared with.
import AppKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Tests for reading media keys out of system-defined events (MUS-12).
@Suite struct MediaKeyTests {
    /// Builds `data1` the way the system does: key type high, state and repeat bit low.
    /// - Parameters:
    ///   - keyType: NX_KEYTYPE_*.
    ///   - state: 0xA down, 0xB up.
    ///   - isRepeat: The repeat bit.
    static func data1(_ keyType: Int, state: Int, isRepeat: Bool = false) -> Int {
        // Put the fields together.
        (keyType << 16) | (state << 8) | (isRepeat ? 1 : 0)
    }

    /// Play, next, previous, fast and rewind map to three keys; other keys and subtypes don't.
    @Test func decodes() {
        // Play pressed.
        #expect(
            MediaKey.decode(subtype: 8, data1: Self.data1(16, state: 0xA))
                == MediaKey.Press(key: .playPause, isDown: true, isRepeat: false))
        // Next released.
        #expect(MediaKey.decode(subtype: 8, data1: Self.data1(17, state: 0xB))?.isDown == false)
        // Fast-forward counts as next.
        #expect(MediaKey.decode(subtype: 8, data1: Self.data1(19, state: 0xA))?.key == .next)
        // Rewind counts as previous.
        #expect(MediaKey.decode(subtype: 8, data1: Self.data1(20, state: 0xA))?.key == .previous)
        // A held key repeats.
        #expect(MediaKey.decode(subtype: 8, data1: Self.data1(18, state: 0xA, isRepeat: true))?.isRepeat == true)
        // Volume up (0) stays with the system.
        #expect(MediaKey.decode(subtype: 8, data1: Self.data1(0, state: 0xA)) == nil)
        // Other subtypes aren't key presses.
        #expect(MediaKey.decode(subtype: 7, data1: Self.data1(16, state: 0xA)) == nil)
        // Unknown states are ignored.
        #expect(MediaKey.decode(subtype: 8, data1: Self.data1(16, state: 0x3)) == nil)
    }

    /// A press is read out of the event itself just as `NSEvent` has it: play, next, previous, fast and rewind,
    /// pressed, held and released, on the main thread and on another one. Nothing is posted.
    @MainActor @Test(arguments: [16, 17, 18, 19, 20], [0xA00, 0xA01, 0xB00])
    func readsEvents(_ keyType: Int, _ state: Int) async throws {
        // The event macOS sends for the key.
        let made = NSEvent.otherEvent(
            with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            subtype: 8, data1: (keyType << 16) | state, data2: -1)
        // As the tap gets it.
        nonisolated(unsafe) let event = try #require(made?.cgEvent)
        // What AppKit says about it.
        let known = try #require(NSEvent(cgEvent: event))
        // Read the way it was before.
        let expected = MediaKey.decode(subtype: Int(known.subtype.rawValue), data1: known.data1)
        // A press at all, and the same one.
        #expect(expected != nil && MediaKeyTap.press(from: event) == expected)
        // Anywhere else too.
        #expect(await Task.detached { MediaKeyTap.press(from: event) }.value == expected)
    }

    /// Caps Lock, the volume keys and events of other kinds aren't media keys.
    @MainActor @Test func leavesOthersAlone() throws {
        // Caps Lock, volume up, brightness up and mute.
        for keyType in [4, 0, 2, 7] {
            // Pressed.
            let made = NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                subtype: 8, data1: (keyType << 16) | 0xA00, data2: -1)
            // Goes on to macOS.
            #expect(MediaKeyTap.press(from: try #require(made?.cgEvent)) == nil)
        }
        // A letter.
        let letter = try #require(CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true))
        // Not one either.
        #expect(MediaKeyTap.press(from: letter) == nil)
    }
}
