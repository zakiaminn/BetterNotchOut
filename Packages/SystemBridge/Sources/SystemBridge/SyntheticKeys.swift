// CoreGraphics provides synthetic keyboard events.
import CoreGraphics

/// Posts synthetic key presses: ⌘V to paste from clipboard history (CLIP-01, CLIP-04) and
/// backspaces to remove an abbreviation before its snippet is pasted (CLIP-10).
///
/// Posting events into other apps needs Accessibility. Every call runs on this actor, never on
/// the main thread (PRD §6 rule 3), and does nothing without the permission.
public actor SyntheticKeys {
    /// The app-wide instance.
    public static let shared = SyntheticKeys()

    /// The "V" key's code on the ANSI layout; ⌘ shortcuts use it on every common layout.
    static let vKey: CGKeyCode = 9
    /// The Delete (backspace) key's code.
    static let deleteKey: CGKeyCode = 51

    /// Creates the poster.
    public init() {}

    /// Whether events may be posted (Accessibility granted). Never prompts.
    public nonisolated static func canPost() -> Bool {
        // The system's preflight check.
        CGPreflightPostEventAccess()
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
