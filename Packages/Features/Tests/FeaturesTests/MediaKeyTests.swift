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
}
