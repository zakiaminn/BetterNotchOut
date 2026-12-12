import Carbon.HIToolbox
import CoreGraphics
import Foundation

/// One key press, as the keycaps need it.
struct KeyPress: Sendable, Equatable {
    /// The virtual key code.
    let keyCode: Int64
    /// The modifiers held.
    let flags: CGEventFlags
}

/// What a press shows as.
struct Stroke: Sendable, Equatable {
    /// Typing joins into one cap; keys and shortcuts get their own.
    enum Kind: Sendable, Equatable {
        /// Plain characters.
        case text
        /// A special key or a combination.
        case key
    }

    /// The cap's text.
    let label: String
    /// Text or key.
    let kind: Kind
    /// Whether ⌘, ⌃ or ⌥ was held.
    let isShortcut: Bool
}

/// Names for keys: symbols for special keys and modifiers, and the keyboard layout for the rest.
enum KeyNames {
    /// The modifier keys themselves (shown only as part of a combination).
    static let modifierKeys: Set<Int64> = [54, 55, 56, 57, 58, 59, 60, 61, 62, 63]

    /// Special keys by key code.
    static let special: [Int64: String] = [
        36: "↩", 76: "⌤", 48: "⇥", 49: "␣", 51: "⌫", 117: "⌦", 53: "⎋", 123: "←", 124: "→", 125: "↓", 126: "↑",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟",
    ]

    /// Function keys by key code.
    static let functionKeys: [Int64: Int] = [
        122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9, 109: 10, 103: 11, 111: 12, 105: 13,
        107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20,
    ]

    /// The modifiers held, in the order macOS menus show them.
    /// - Parameter flags: The flags.
    static func modifiers(_ flags: CGEventFlags) -> String {
        // Built up.
        var text = ""
        // Control.
        if flags.contains(.maskControl) { text += "⌃" }
        // Option.
        if flags.contains(.maskAlternate) { text += "⌥" }
        // Shift.
        if flags.contains(.maskShift) { text += "⇧" }
        // Command.
        if flags.contains(.maskCommand) { text += "⌘" }
        // Done.
        return text
    }

    /// What a press shows as, or nil for presses that show nothing (a modifier on its own).
    /// - Parameters:
    ///   - press: The press.
    ///   - translate: The character a key types with the current layout, given whether Shift is held.
    static func stroke(for press: KeyPress, translate: (Int64, Bool) -> String?) -> Stroke? {
        // Modifiers alone show nothing.
        guard !modifierKeys.contains(press.keyCode) else { return nil }
        // ⌘, ⌃ or ⌥ makes it a shortcut.
        let isShortcut = !press.flags.intersection([.maskCommand, .maskControl, .maskAlternate]).isEmpty
        // The modifiers' symbols.
        let held = modifiers(press.flags)
        // A special key.
        if let name = special[press.keyCode] {
            // A plain space joins the typing.
            if press.keyCode == 49 && held.isEmpty { return Stroke(label: name, kind: .text, isShortcut: false) }
            // Its own cap.
            return Stroke(label: held + name, kind: .key, isShortcut: isShortcut)
        }
        // A function key.
        if let number = functionKeys[press.keyCode] {
            // Its own cap.
            return Stroke(label: held + "F\(number)", kind: .key, isShortcut: isShortcut)
        }
        // A combination shows the key's plain character in capitals, after the modifiers.
        if isShortcut {
            // The character.
            guard let base = printable(translate(press.keyCode, false)) else { return nil }
            // Its own cap.
            return Stroke(label: held + base.uppercased(), kind: .key, isShortcut: true)
        }
        // Typing shows what was typed, Shift included.
        guard let typed = printable(translate(press.keyCode, press.flags.contains(.maskShift))) else { return nil }
        // Joins the typing.
        return Stroke(label: typed, kind: .text, isShortcut: false)
    }

    /// Text with something visible in it, or nil.
    /// - Parameter text: The text.
    private static func printable(_ text: String?) -> String? {
        // Present and not only control characters or spaces.
        guard let text,
            text.unicodeScalars.contains(where: { !CharacterSet.controlCharacters.union(.whitespaces).contains($0) })
        else {
            return nil
        }
        // Usable.
        return text
    }

    /// The character a key types with the current keyboard layout. Must run on the main thread
    /// (the input source calls require it).
    /// - Parameters:
    ///   - keyCode: The key.
    ///   - shift: Whether Shift is held.
    @MainActor
    static func layoutCharacter(keyCode: Int64, shift: Bool) -> String? {
        // The current layout and an ASCII-capable one (for input methods without layout data), both released by ARC.
        let sources = [
            TISCopyCurrentKeyboardLayoutInputSource(), TISCopyCurrentASCIICapableKeyboardLayoutInputSource(),
        ]
        .compactMap { $0?.takeRetainedValue() }
        // The sources own the layout data, so they stay alive until it's been read.
        return withExtendedLifetime(sources) { () -> String? in
            // The first with layout data.
            let data = sources.lazy.compactMap { TISGetInputSourceProperty($0, kTISPropertyUnicodeKeyLayoutData) }.first
            // None at all, or no bytes.
            guard let data, let bytes = CFDataGetBytePtr(Unmanaged<CFData>.fromOpaque(data).takeUnretainedValue())
            else {
                return nil
            }
            // Dead-key state (unused: dead keys are ignored).
            var deadKeys: UInt32 = 0
            // Characters produced.
            var length = 0
            // Room for them.
            var characters = [UniChar](repeating: 0, count: 4)
            // Shift, in the form the layout wants.
            let modifierState = shift ? UInt32((shiftKey >> 8) & 0xFF) : 0
            // Translated.
            let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
                // The layout's character for the key.
                UCKeyTranslate(
                    layout, UInt16(truncatingIfNeeded: keyCode), UInt16(kUCKeyActionDisplay), modifierState,
                    UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, characters.count,
                    &length,
                    &characters)
            }
            // Failed or nothing.
            guard status == noErr, length > 0 else { return nil }
            // The text.
            return String(utf16CodeUnits: characters, count: length)
        }
    }
}
