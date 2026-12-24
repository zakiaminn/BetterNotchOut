// KeyboardShortcuts names and stores shortcuts.
import KeyboardShortcuts
// os provides the lock.
import os

/// Every shortcut the app has named so far, with the keys it started with.
///
/// The library stores what the user recorded under a name, but not what it was in the beginning. "Restore
/// Defaults" and settings from another Mac only have the name.
public enum KnownShortcuts {
    /// The names by their text.
    private static let names = OSAllocatedUnfairLock<[String: KeyboardShortcuts.Name]>(initialState: [:])

    /// Notes a name.
    /// - Parameter name: The name, with its starting keys if it has any.
    /// - Returns: The same name.
    @discardableResult
    public static func remember(_ name: KeyboardShortcuts.Name) -> KeyboardShortcuts.Name {
        // Replaces an earlier one, which is the same.
        names.withLock { $0[name.rawValue] = name }
        // For the caller.
        return name
    }

    /// The name for a text, with its starting keys if they're known.
    /// - Parameter rawValue: The text.
    static func name(_ rawValue: String) -> KeyboardShortcuts.Name {
        // Noted before, or one without starting keys.
        names.withLock { $0[rawValue] } ?? KeyboardShortcuts.Name(rawValue)
    }

    /// Whether a shortcut isn't what it was in the beginning.
    /// - Parameter rawValue: The text of its name.
    @MainActor static func isChanged(_ rawValue: String) -> Bool {
        // The name.
        let name = name(rawValue)
        // The user's keys and the first ones.
        return KeyboardShortcuts.getShortcut(for: name) != name.initialShortcut
    }
}
