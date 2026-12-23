// AppKit provides key events.
import AppKit

/// What the terminal does with a key that isn't for the shell.
enum TerminalCommand: Equatable {
    /// Empties the terminal.
    case clear
    /// Copies the selected text.
    case copy
    /// Types the clipboard's text.
    case paste
    /// Selects everything.
    case selectAll
    /// Shows the search field.
    case find
    /// Goes to the next hit.
    case findNext
    /// Goes to the one before.
    case findPrevious
    /// Larger text.
    case bigger
    /// Smaller text.
    case smaller
    /// Text in the usual size.
    case actualSize
    /// Closes the island.
    case close
    /// Nothing, but the shell doesn't get it either.
    case ignore

    /// The command for a key.
    /// - Parameters:
    ///   - characters: The key without its modifiers.
    ///   - modifiers: The modifiers.
    /// - Returns: Nil for a key that's someone else's.
    init?(characters: String, modifiers: NSEvent.ModifierFlags) {
        // Only the four that matter.
        let modifiers = modifiers.intersection([.command, .option, .control, .shift])
        // All of these have ⌘, and none has ⌃.
        guard modifiers.contains(.command), !modifiers.contains(.control) else { return nil }
        // By key.
        switch (characters.lowercased(), modifiers) {
        // ⌘K.
        case ("k", .command): self = .clear
        // ⌘C.
        case ("c", .command): self = .copy
        // ⌘V.
        case ("v", .command): self = .paste
        // ⌘A.
        case ("a", .command): self = .selectAll
        // ⌘F.
        case ("f", .command): self = .find
        // ⌘G.
        case ("g", .command): self = .findNext
        // ⇧⌘G.
        case ("g", [.command, .shift]): self = .findPrevious
        // ⌘+, wherever the plus is: some keyboards need ⇧ for it, and there "=" is the same key.
        case ("+", .command), ("+", [.command, .shift]), ("=", .command), ("=", [.command, .shift]): self = .bigger
        // ⌘-.
        case ("-", .command): self = .smaller
        // ⌘0.
        case ("0", .command): self = .actualSize
        // ⌘W.
        case ("w", .command): self = .close
        // The view would switch the meaning of ⌥ here, which nobody would find out about.
        case ("o", [.command, .option]): self = .ignore
        // Someone else's.
        default: return nil
        }
    }
}

/// What ⌥ does with keys that move or delete by words. Terminals agree on these.
enum WordKeys {
    /// What the shell gets for a key.
    /// - Parameters:
    ///   - keyCode: The key.
    ///   - modifiers: Its modifiers.
    static func sequence(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> [UInt8]? {
        // Only ⌥.
        guard modifiers.intersection([.command, .option, .control, .shift]) == .option else { return nil }
        // By key.
        switch keyCode {
        // ← goes back a word.
        case 123: return [0x1B, UInt8(ascii: "b")]
        // → goes forward a word.
        case 124: return [0x1B, UInt8(ascii: "f")]
        // ⌫ deletes a word.
        case 51: return [0x1B, 0x7F]
        // Anything else types a character.
        default: return nil
        }
    }
}
