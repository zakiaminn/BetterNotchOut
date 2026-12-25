// CoreGraphics provides CGEventFlags.
import CoreGraphics

/// One press or release of a special key (volume, brightness, keyboard backlight, media), read
/// from a system-defined event the shared tap delivered.
///
/// macOS sends these keys as system-defined events with subtype 8. The first data word holds the
/// key in its high 16 bits and the state in its low 16 bits: 0xA in the high byte of the state
/// means down, 0xB up, and bit 0 means an auto-repeat.
public struct SystemKeyPress: Equatable, Sendable {
    /// The keys features handle, by their NX_KEYTYPE numbers.
    public enum Key: Int, Sendable, CaseIterable {
        /// Volume up (NX_KEYTYPE_SOUND_UP).
        case volumeUp = 0
        /// Volume down (NX_KEYTYPE_SOUND_DOWN).
        case volumeDown = 1
        /// Display brightness up (NX_KEYTYPE_BRIGHTNESS_UP).
        case brightnessUp = 2
        /// Display brightness down (NX_KEYTYPE_BRIGHTNESS_DOWN).
        case brightnessDown = 3
        /// Mute (NX_KEYTYPE_MUTE).
        case mute = 7
        /// Keyboard backlight up (NX_KEYTYPE_ILLUMINATION_UP).
        case backlightUp = 21
        /// Keyboard backlight down (NX_KEYTYPE_ILLUMINATION_DOWN).
        case backlightDown = 22
        /// Keyboard backlight on or off (NX_KEYTYPE_ILLUMINATION_TOGGLE).
        case backlightToggle = 23
    }

    /// The subtype that carries special keys.
    public static let auxiliaryKeySubtype = 8

    /// Which key.
    public let key: Key
    /// True on press, false on release.
    public let isDown: Bool
    /// True when the key is held and this is an auto-repeat.
    public let isRepeat: Bool
    /// The modifiers held with it (Shift and Option together ask for finer steps).
    public let flags: CGEventFlags

    /// Creates a press by hand (tests).
    /// - Parameters:
    ///   - key: Which key.
    ///   - isDown: Press or release.
    ///   - isRepeat: Auto-repeat or not.
    ///   - flags: Modifiers held.
    public init(key: Key, isDown: Bool = true, isRepeat: Bool = false, flags: CGEventFlags = []) {
        // The key.
        self.key = key
        // Press or release.
        self.isDown = isDown
        // Repeat or not.
        self.isRepeat = isRepeat
        // Modifiers.
        self.flags = flags
    }

    /// Reads a special key from a tapped event, or nil when it isn't one of the keys above.
    /// - Parameter event: An event from the shared tap.
    public init?(_ event: TapEvent) {
        // Only system-defined events carry these keys.
        guard event.type.rawValue == TapEventMask.systemDefinedType else { return nil }
        // Decode the subtype and data word.
        self.init(subtype: event.subtype, data1: event.data1, flags: event.flags)
    }

    /// Reads a special key from a system-defined event's subtype and first data word, or nil when they
    /// don't clearly say so; the key then goes on to macOS.
    /// - Parameters:
    ///   - subtype: The event's subtype.
    ///   - data1: The event's first data word.
    ///   - flags: The modifiers held.
    public init?(subtype: Int, data1: Int, flags: CGEventFlags = []) {
        // Only the auxiliary-key subtype carries them.
        guard subtype == Self.auxiliaryKeySubtype else { return nil }
        // The key number sits in the high half.
        guard let key = Key(rawValue: (data1 & 0xFFFF_0000) >> 16) else { return nil }
        // The state sits in the low half.
        let state = data1 & 0xFFFF
        // Its high byte is 0xA for a press and 0xB for a release. Anything else is no key: volume up is
        // number 0, so an empty word would pass for it.
        guard [0xA, 0xB].contains((state & 0xFF00) >> 8) else { return nil }
        // Store the key.
        self.key = key
        // A press or a release.
        self.isDown = (state & 0xFF00) >> 8 == 0xA
        // Bit 0 marks an auto-repeat.
        self.isRepeat = state & 0x1 != 0
        // Keep the modifiers.
        self.flags = flags
    }

    /// The first data word a press like this one arrives with (tests build events with it).
    public var data1: Int {
        // Key in the high half, state in the low half.
        (key.rawValue << 16) | ((isDown ? 0xA : 0xB) << 8) | (isRepeat ? 1 : 0)
    }

    /// Whether Shift and Option are both held, which asks for quarter steps like macOS does.
    public var wantsFineSteps: Bool {
        // Both modifiers.
        flags.contains(.maskShift) && flags.contains(.maskAlternate)
    }

    /// The tap event a press like this one arrives as (tests feed it to a detached center).
    public var tapEvent: TapEvent {
        // A system-defined event with the auxiliary subtype.
        TapEvent(
            type: CGEventType(rawValue: TapEventMask.systemDefinedType) ?? .null, flags: flags,
            subtype: Self.auxiliaryKeySubtype, data1: data1)
    }
}
