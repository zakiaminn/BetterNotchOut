// CoreGraphics provides synthetic keyboard events.
import CoreGraphics
// Foundation provides the preferences the system's shortcuts are read from.
import Foundation
// os provides the test double's lock.
import os

/// A key with its modifiers, to be pressed for the user.
public struct KeyCombination: Equatable, Hashable, Sendable {
    /// The virtual key code (the key's place on the keyboard).
    public let keyCode: CGKeyCode
    /// The modifiers held, as event flags.
    public let flags: UInt64

    /// Creates a combination.
    /// - Parameters:
    ///   - keyCode: The virtual key code.
    ///   - flags: The modifiers held.
    public init(keyCode: CGKeyCode, flags: CGEventFlags) {
        // The key.
        self.keyCode = keyCode
        // The modifiers' bits (`CGEventFlags` isn't hashable).
        self.flags = flags.rawValue
    }
}

/// Types and presses keys in the app in front. Everything needs Accessibility.
public protocol KeyTyping: Sendable {
    /// Whether keys may be posted (Accessibility granted). Never prompts.
    func isAllowed() -> Bool
    /// Types text as if from a keyboard, whatever the layout, without touching the clipboard.
    /// - Parameter text: The text.
    /// - Returns: False when the permission is missing.
    @discardableResult func type(_ text: String) async -> Bool
    /// Presses a combination once.
    /// - Parameter combination: The key and its modifiers.
    /// - Returns: False when the permission is missing.
    @discardableResult func press(_ combination: KeyCombination) async -> Bool
}

/// Posts synthetic key presses: ⌘V to paste from clipboard history (CLIP-01, CLIP-04), backspaces
/// to remove an abbreviation before its snippet is pasted (CLIP-10), text from the emoji picker and
/// dictation (INP-05, INP-10), and the system's own shortcuts for switching desktops (WIN-05).
///
/// Posting events into other apps needs Accessibility. Every call runs on this actor, never on
/// the main thread, and does nothing without the permission.
public actor SyntheticKeys: KeyTyping {
    /// The app-wide instance.
    public static let shared = SyntheticKeys()

    /// The "V" key's code on the ANSI layout; ⌘ shortcuts use it on every common layout.
    static let vKey: CGKeyCode = 9
    /// The Delete (backspace) key's code.
    static let deleteKey: CGKeyCode = 51
    /// How many UTF-16 units one event may carry; longer strings are cut off by the system.
    static let chunkLimit = 20

    /// Creates the poster.
    public init() {}

    /// Whether events may be posted (Accessibility granted). Never prompts.
    public nonisolated static func canPost() -> Bool {
        // The system's preflight check.
        CGPreflightPostEventAccess()
    }

    /// Whether events may be posted (Accessibility granted). Never prompts.
    public nonisolated func isAllowed() -> Bool {
        // The same check.
        Self.canPost()
    }

    /// Presses ⌘V in the frontmost app.
    /// - Returns: False when the permission is missing.
    @discardableResult
    public func pasteCommand() -> Bool {
        // Needs Accessibility.
        guard Self.canPost() else { return false }
        // Press and release with ⌘ held.
        return press(Self.vKey, flags: .maskCommand)
    }

    /// Presses Delete `count` times in the frontmost app.
    /// - Parameter count: How many characters to remove.
    /// - Returns: False when the permission is missing.
    @discardableResult
    public func deleteBackward(count: Int) -> Bool {
        // Needs Accessibility.
        guard Self.canPost() else { return false }
        // Each press.
        for _ in 0..<max(count, 0) {
            // Stop at the first failure.
            guard press(Self.deleteKey, flags: []) else { return false }
        }
        // Done.
        return true
    }

    /// Presses a combination once in the frontmost app.
    /// - Parameter combination: The key and its modifiers.
    /// - Returns: False when the permission is missing.
    @discardableResult
    public func press(_ combination: KeyCombination) -> Bool {
        // Needs Accessibility.
        guard Self.canPost() else { return false }
        // Pressed and released.
        return press(combination.keyCode, flags: CGEventFlags(rawValue: combination.flags))
    }

    /// Types text in the frontmost app. Each event carries the characters themselves, so the result
    /// doesn't depend on the keyboard layout, and the clipboard is left alone.
    /// - Parameter text: The text.
    /// - Returns: False when the permission is missing.
    @discardableResult
    public func type(_ text: String) -> Bool {
        // Needs Accessibility.
        guard Self.canPost() else { return false }
        // A private source, so held modifiers don't turn the text into shortcuts.
        let source = CGEventSource(stateID: .privateState)
        // A few characters at a time.
        for chunk in Self.chunks(of: text) {
            // Down and up events.
            guard let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true),
                let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
            else { return false }
            // The characters, on both.
            for event in [down, up] {
                // No modifiers.
                event.flags = []
                // What it types.
                event.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk)
                // To the frontmost app.
                event.post(tap: .cghidEventTap)
            }
        }
        // Typed.
        return true
    }

    /// Splits text into pieces one event can carry, never inside a character: half an emoji would
    /// arrive as two broken ones. Pure, so it's unit-tested.
    /// - Parameter text: The text.
    static func chunks(of text: String) -> [[UniChar]] {
        // The pieces so far.
        var pieces: [[UniChar]] = []
        // The piece being filled.
        var current: [UniChar] = []
        // Whole characters.
        for character in text {
            // Its units.
            let units = Array(character.utf16)
            // Start another piece when it doesn't fit.
            if !current.isEmpty, current.count + units.count > chunkLimit {
                // Done.
                pieces.append(current)
                // Empty again.
                current = []
            }
            // Added.
            current += units
        }
        // The last piece.
        if !current.isEmpty { pieces.append(current) }
        // All of them.
        return pieces
    }

    /// Posts one key down and up.
    /// - Parameters:
    ///   - key: The key code.
    ///   - flags: Modifier flags to hold.
    private func press(_ key: CGKeyCode, flags: CGEventFlags) -> Bool {
        // A private source so the user's held modifiers don't leak into the event.
        let source = CGEventSource(stateID: .privateState)
        // Down and up events.
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        else { return false }
        // Modifiers on both.
        down.flags = flags
        // Same for the release.
        up.flags = flags
        // Into the HID stream, so it reaches the frontmost app like a real key.
        down.post(tap: .cghidEventTap)
        // Release.
        up.post(tap: .cghidEventTap)
        // Posted.
        return true
    }
}

/// Remembers what would have been typed, for tests.
public final class MemoryKeyTyper: KeyTyping {
    /// What was asked for.
    private struct State {
        /// Whether posting is allowed.
        var allowed: Bool
        /// Texts typed, oldest first.
        var typed: [String] = []
        /// Combinations pressed, oldest first.
        var pressed: [KeyCombination] = []
    }

    /// The state, guarded by a lock.
    private let state: OSAllocatedUnfairLock<State>

    /// Creates the double.
    /// - Parameter allowed: Whether posting is allowed.
    public init(allowed: Bool = true) {
        // Nothing typed yet.
        state = OSAllocatedUnfairLock(initialState: State(allowed: allowed))
    }

    /// Texts typed, oldest first.
    public var typed: [String] {
        // Read safely.
        state.withLock { $0.typed }
    }

    /// Combinations pressed, oldest first.
    public var pressed: [KeyCombination] {
        // Read safely.
        state.withLock { $0.pressed }
    }

    /// The fixed answer.
    public func isAllowed() -> Bool {
        // As given.
        state.withLock { $0.allowed }
    }

    /// Remembers a text.
    /// - Parameter text: The text.
    @discardableResult
    public func type(_ text: String) async -> Bool {
        // Changed under the lock.
        state.withLock { state in
            // Refused like the real one.
            guard state.allowed else { return false }
            // Remembered.
            state.typed.append(text)
            // Typed.
            return true
        }
    }

    /// Remembers a combination.
    /// - Parameter combination: The key and its modifiers.
    @discardableResult
    public func press(_ combination: KeyCombination) async -> Bool {
        // Changed under the lock.
        state.withLock { state in
            // Refused like the real one.
            guard state.allowed else { return false }
            // Remembered.
            state.pressed.append(combination)
            // Pressed.
            return true
        }
    }
}

/// The system's own keyboard shortcuts for moving between desktops, as set in System Settings.
public struct DesktopShortcuts: Equatable, Sendable {
    /// Moves one Space to the left, or nil when turned off.
    public let previous: KeyCombination?
    /// Moves one Space to the right, or nil when turned off.
    public let next: KeyCombination?
    /// Goes straight to a desktop, by its number from 1; only the ones turned on.
    public let direct: [Int: KeyCombination]

    /// Describes the shortcuts.
    /// - Parameters:
    ///   - previous: One Space to the left.
    ///   - next: One Space to the right.
    ///   - direct: Straight to a desktop, by number.
    public init(previous: KeyCombination?, next: KeyCombination?, direct: [Int: KeyCombination]) {
        // Left.
        self.previous = previous
        // Right.
        self.next = next
        // By number.
        self.direct = direct
    }

    /// The system's numbers for "Move left a space" and "Move right a space".
    private static let arrows = (left: 79, right: 81)
    /// The system's number for "Switch to Desktop 1"; the next ones follow.
    private static let firstDesktop = 118
    /// How many desktops have a shortcut.
    private static let desktopCount = 16

    /// Reads the shortcuts from the user's preferences; nothing is changed.
    public static func current() -> DesktopShortcuts {
        // Where System Settings keeps them.
        let stored = CFPreferencesCopyAppValue(
            "AppleSymbolicHotKeys" as CFString, "com.apple.symbolichotkeys" as CFString)
        // Parsed; missing means nothing was ever changed.
        return parse(stored as? [String: Any] ?? [:])
    }

    /// Reads the preferences. Pure, so it's unit-tested.
    /// - Parameter entries: The shortcuts by the system's number.
    static func parse(_ entries: [String: Any]) -> DesktopShortcuts {
        // One shortcut, or the system's default when the user never touched it.
        func shortcut(_ number: Int, default fallback: KeyCombination?) -> KeyCombination? {
            // Its entry.
            guard let entry = entries[String(number)] as? [String: Any] else { return fallback }
            // Turned off.
            guard (entry["enabled"] as? NSNumber)?.boolValue == true else { return nil }
            // Character, key and modifiers.
            guard let parameters = (entry["value"] as? [String: Any])?["parameters"] as? [NSNumber],
                parameters.count >= 3
            else { return fallback }
            // The key and its modifiers.
            return KeyCombination(
                keyCode: CGKeyCode(truncatingIfNeeded: parameters[1].intValue),
                flags: CGEventFlags(rawValue: parameters[2].uint64Value))
        }
        // ⌃ with an arrow, which counts as a function key.
        let arrowFlags: CGEventFlags = [.maskControl, .maskSecondaryFn]
        // The numbered ones, off unless the user turned them on.
        let direct = (0..<desktopCount).compactMap { index in
            // With its desktop.
            shortcut(firstDesktop + index, default: nil).map { (index + 1, $0) }
        }
        // All of them.
        return DesktopShortcuts(
            previous: shortcut(arrows.left, default: KeyCombination(keyCode: 123, flags: arrowFlags)),
            next: shortcut(arrows.right, default: KeyCombination(keyCode: 124, flags: arrowFlags)),
            direct: Dictionary(uniqueKeysWithValues: direct))
    }
}
