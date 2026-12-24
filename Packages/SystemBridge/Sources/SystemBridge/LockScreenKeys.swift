// CoreGraphics provides keyboard events.
import CoreGraphics
// Foundation provides the lock's companions.
import Foundation
// os provides the lock for the test double.
import os

/// Types into the lock screen's password field. Each call posts one event pair and returns at once, so the
/// caller can look again before the next one.
public protocol LockScreenTyping: Sendable {
    /// Whether macOS lets this app type (Accessibility).
    func isAllowed() -> Bool
    /// Types a piece of text of up to 20 units.
    /// - Parameter piece: The units. They aren't kept.
    /// - Returns: Whether it was posted.
    func type(_ piece: UnsafeBufferPointer<UInt16>) -> Bool
    /// Presses Delete once.
    /// - Returns: Whether it was posted.
    func pressDelete() -> Bool
    /// Presses Return once.
    /// - Returns: Whether it was posted.
    func pressReturn() -> Bool
}

/// The keyboard, as far as it can be watched without being asked for a permission: only how often keys
/// were pressed, never which.
public protocol KeyPressCounting: Sendable {
    /// How many keys were pressed since the Mac started.
    func keys() -> UInt32
    /// How often a modifier key (like Shift) went down or up.
    func modifiers() -> UInt32
}

/// Types with synthetic keyboard events and counts key presses.
public struct LockScreenKeys: LockScreenTyping, KeyPressCounting {
    /// The most units one event carries.
    public static let pieceLimit = 20
    /// The Return key.
    private static let returnKey: CGKeyCode = 36

    /// Creates it.
    public init() {}

    /// Whether macOS lets this app type.
    public func isAllowed() -> Bool {
        // Never asks.
        CGPreflightPostEventAccess()
    }

    /// Types a piece of text.
    public func type(_ piece: UnsafeBufferPointer<UInt16>) -> Bool {
        // Something to type, and not too much of it.
        guard !piece.isEmpty, piece.count <= Self.pieceLimit, let units = piece.baseAddress else { return false }
        // The key goes down and up; the text is in both.
        return post(0) { event in
            // The text instead of the key's own letter, so the keyboard layout doesn't matter.
            event.keyboardSetUnicodeString(stringLength: piece.count, unicodeString: units)
        }
    }

    /// Presses Delete.
    public func pressDelete() -> Bool {
        // Without anything else.
        post(SyntheticKeys.deleteKey)
    }

    /// Presses Return.
    public func pressReturn() -> Bool {
        // Without anything else.
        post(Self.returnKey)
    }

    /// How many keys were pressed.
    public func keys() -> UInt32 {
        // By hand or by an app.
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .keyDown)
    }

    /// How often modifiers changed.
    public func modifiers() -> UInt32 {
        // Down and up both count.
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .flagsChanged)
    }

    /// Posts a key going down and up.
    /// - Parameters:
    ///   - key: Which key.
    ///   - change: What else to put into both events.
    private func post(_ key: CGKeyCode, change: (CGEvent) -> Void = { _ in }) -> Bool {
        // Not without permission.
        guard isAllowed() else { return false }
        // Keys that are held down don't get mixed in.
        let source = CGEventSource(stateID: .privateState)
        // Both events.
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
            let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
        else { return false }
        // Each of them.
        for event in [down, up] {
            // No Shift, no Command.
            event.flags = []
            // The text, if any.
            change(event)
            // Sent.
            event.post(tap: .cghidEventTap)
        }
        // Sent.
        return true
    }
}

/// Remembers what would have been typed, for tests.
public final class MemoryLockScreenKeys: LockScreenTyping, KeyPressCounting {
    /// One thing that was typed.
    public enum Key: Equatable, Sendable {
        /// Text.
        case text(String)
        /// Delete.
        case delete
        /// Return.
        case enter
    }

    /// What there is.
    private struct State {
        /// Whether typing is allowed.
        var isAllowed = true
        /// Everything typed.
        var typed: [Key] = []
        /// How many keys were pressed.
        var keys: UInt32 = 0
        /// How often modifiers changed.
        var modifiers: UInt32 = 0
    }

    /// Behind a lock.
    private let state = OSAllocatedUnfairLock(initialState: State())
    /// Runs after each key, so a test can unlock in the middle.
    private let onKey: @Sendable (Key) -> Void

    /// Creates it.
    /// - Parameter onKey: Runs after each key.
    public init(onKey: @escaping @Sendable (Key) -> Void = { _ in }) {
        // Kept.
        self.onKey = onKey
    }

    /// Everything typed.
    public var typed: [Key] {
        // Looked up.
        state.withLock { $0.typed }
    }

    /// Allows or forbids typing.
    /// - Parameter isAllowed: Which of the two.
    public func allow(_ isAllowed: Bool) {
        // Set.
        state.withLock { $0.isAllowed = isAllowed }
    }

    /// Pretends the user pressed keys.
    /// - Parameters:
    ///   - keys: How many.
    ///   - modifiers: How many modifier changes.
    public func press(keys: UInt32 = 0, modifiers: UInt32 = 0) {
        // Counted.
        state.withLock {
            // Keys.
            $0.keys += keys
            // Modifiers.
            $0.modifiers += modifiers
        }
    }

    /// Whether typing is allowed.
    public func isAllowed() -> Bool {
        // Looked up.
        state.withLock { $0.isAllowed }
    }

    /// Remembers text.
    public func type(_ piece: UnsafeBufferPointer<UInt16>) -> Bool {
        // As a string; it's a made-up password.
        add(.text(String(decoding: piece, as: UTF16.self)))
    }

    /// Remembers Delete.
    public func pressDelete() -> Bool {
        // Added.
        add(.delete)
    }

    /// Remembers Return.
    public func pressReturn() -> Bool {
        // Added.
        add(.enter)
    }

    /// How many keys were pressed.
    public func keys() -> UInt32 {
        // Looked up.
        state.withLock { $0.keys }
    }

    /// How often modifiers changed.
    public func modifiers() -> UInt32 {
        // Looked up.
        state.withLock { $0.modifiers }
    }

    /// Remembers one key. Like the real keyboard, it counts as pressed.
    /// - Parameter key: The key.
    private func add(_ key: Key) -> Bool {
        // Only when it's allowed.
        let isAdded = state.withLock { state in
            // Not allowed.
            guard state.isAllowed else { return false }
            // Added.
            state.typed.append(key)
            // Counted.
            state.keys += 1
            // Done.
            return true
        }
        // The test may react.
        if isAdded { onKey(key) }
        // Whether it was typed.
        return isAdded
    }
}
