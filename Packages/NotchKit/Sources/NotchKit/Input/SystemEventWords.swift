// CoreGraphics provides CGEvent.
import CoreGraphics

/// The two values that say which special key a system-defined event is about: its subtype and its
/// first data word, read on any thread.
///
/// **Never read them through `NSEvent(cgEvent:)` in an event tap.** For Caps Lock that call goes on
/// to HIToolbox, which looks at the keyboard's input sources and ends the app when it isn't on the
/// main thread. It happens only while this app is the active one, so it's easy to miss.
///
/// Apple's headers don't say where the two values are. AppKit and HIToolbox ask the same public
/// function for the same two numbers (macOS 26.3), and other programs used them on macOS 13.
/// `SystemEventWordsTests` compares every special key with what `NSEvent` says. If macOS ever moves
/// them, they read as 0 or as something else that's no key, so the key goes on to macOS.
public struct SystemEventWords: Equatable, Sendable {
    /// Where the subtype is.
    static let subtypeField = CGEventField(rawValue: 83)
    /// Where the first data word is.
    static let data1Field = CGEventField(rawValue: 149)

    /// The kind of system-defined event (8 for the volume, brightness, media and lock keys).
    public let subtype: Int
    /// The first data word (which key, and whether it went down); 0 for every kind but special keys.
    public let data1: Int

    /// Creates the two by hand (tests).
    /// - Parameters:
    ///   - subtype: The kind.
    ///   - data1: The key and its state.
    init(subtype: Int, data1: Int) {
        // The kind.
        self.subtype = subtype
        // The key.
        self.data1 = data1
    }

    /// Reads both, or nil when the event isn't a system-defined one.
    /// - Parameter event: The event.
    public init?(_ event: CGEvent) {
        // Other events keep other things in these places.
        guard event.type.rawValue == TapEventMask.systemDefinedType,
            // Both are always there: Swift takes any number for a field.
            let subtypeField = Self.subtypeField, let data1Field = Self.data1Field
        else { return nil }
        // The kind, which every system-defined event has.
        subtype = Int(event.getIntegerValueField(subtypeField))
        // The key and its state, for special keys only: some other kinds (6 and 9) have no data words, and macOS
        // ends an app that asks for them.
        data1 = subtype == SystemKeyPress.auxiliaryKeySubtype ? Int(event.getIntegerValueField(data1Field)) : 0
    }
}
