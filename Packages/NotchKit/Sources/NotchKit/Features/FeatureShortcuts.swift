// AppKit provides the modifier flags.
import AppKit
// KeyboardShortcuts registers system-wide hotkeys without any permission.
import KeyboardShortcuts
// SwiftUI provides the recorder row.
import SwiftUI

extension FeatureContext {
    /// Runs `handler` when the user presses a feature's recordable shortcut, until the feature stops.
    ///
    /// The user records the keys in the feature's Settings page with `FeatureShortcutRow`. Carbon hotkeys cost nothing until pressed and need no permission.
    /// - Parameters:
    ///   - name: The shortcut's key, unique across the app (prefix it with the feature's ID).
    ///   - handler: Runs on the main actor on each press.
    /// - Returns: A ledger token, to stop listening early.
    @discardableResult
    public func onShortcut(_ name: String, perform handler: @escaping @MainActor () -> Void) -> ResourceLedger.Token {
        // The library's name for it.
        let shortcut = KeyboardShortcuts.Name(name)
        // Listen for presses.
        KeyboardShortcuts.onKeyDown(for: shortcut) {
            // Hotkey handlers run on the main thread.
            MainActor.assumeIsolated {
                // Run the feature's work.
                handler()
            }
        }
        // Removing the handler is the release.
        return resources.track(.registration) {
            // Stop listening.
            KeyboardShortcuts.removeHandler(for: shortcut)
        }
    }
}

/// A Settings row that records one of a feature's shortcuts (see `FeatureContext.onShortcut`).
public struct FeatureShortcutRow: View {
    /// The shortcut's key.
    let name: String
    /// The row's label.
    let title: String

    /// Creates the row.
    /// - Parameters:
    ///   - name: The shortcut's key, as passed to `onShortcut`.
    ///   - title: The label.
    public init(name: String, title: String) {
        // Keep the key.
        self.name = name
        // Keep the label.
        self.title = title
    }

    /// The label and the recorder.
    public var body: some View {
        // Label on the left, recorder on the right.
        LabeledContent(title) {
            // The library stores the choice itself.
            KeyboardShortcuts.Recorder(for: KeyboardShortcuts.Name(name))
        }
    }
}

/// A typed name for a feature's recordable shortcut, such as "start or pause Pomodoro".
///
/// The name is prefixed with the feature's ID so names never collide. It works with the
/// string-based `onShortcut` and `FeatureShortcutRow` through the overloads below.
public struct FeatureShortcut: Hashable, Sendable {
    /// The stored name: `feature.<feature id>.<name>`.
    public let rawValue: String
    /// The keys it starts with, if any; the user can change or clear them.
    public let initial: ShortcutKeys?

    /// Names a feature's shortcut.
    /// - Parameters:
    ///   - feature: The feature it belongs to.
    ///   - name: A key unique within the feature, e.g. "togglePomodoro".
    ///   - initial: The keys it starts with; nil for none until the user records some.
    public init(_ feature: FeatureID, _ name: String, initial: ShortcutKeys? = nil) {
        // Prefix with the feature so names never collide.
        rawValue = "feature.\(feature.rawValue).\(name)"
        // Keep the starting keys.
        self.initial = initial
    }

    /// The modifiers of the keys recorded now, or none when nothing is recorded. A shortcut that's
    /// held (hold to show, let go to choose) needs to know what to wait for.
    @MainActor public var heldModifiers: NSEvent.ModifierFlags {
        // The user's keys, or the starting ones.
        KeyboardShortcuts.getShortcut(for: libraryName)?.modifiers ?? []
    }

    /// The shortcut library's name for it, which stores the starting keys the first time it's made.
    var libraryName: KeyboardShortcuts.Name {
        // The library's form of the starting keys.
        let shortcut = initial.map {
            KeyboardShortcuts.Shortcut(KeyboardShortcuts.Key(rawValue: $0.keyCode), modifiers: $0.modifiers)
        }
        // Named, with its starting keys, which "Restore Defaults" needs later.
        return KnownShortcuts.remember(KeyboardShortcuts.Name(rawValue, initial: shortcut))
    }
}

/// A key and its modifiers, for a shortcut that comes with starting keys.
public struct ShortcutKeys: Hashable, Sendable {
    /// The virtual key code (the key's place on the keyboard).
    public let keyCode: Int
    /// The modifiers' raw value (`NSEvent.ModifierFlags` isn't hashable).
    private let modifierBits: UInt

    /// Creates the keys.
    /// - Parameters:
    ///   - keyCode: The virtual key code, such as 40 for K.
    ///   - modifiers: The modifiers held.
    public init(_ keyCode: Int, _ modifiers: NSEvent.ModifierFlags) {
        // The key.
        self.keyCode = keyCode
        // The modifiers.
        self.modifierBits = modifiers.rawValue
    }

    /// The modifiers held.
    public var modifiers: NSEvent.ModifierFlags {
        // Back from the raw value.
        NSEvent.ModifierFlags(rawValue: modifierBits)
    }
}

extension FeatureContext {
    /// Runs `handler` each time the user presses a typed feature shortcut, until the feature stops.
    /// - Parameters:
    ///   - shortcut: The shortcut.
    ///   - handler: Runs on the main actor.
    /// - Returns: A ledger token, to stop listening early.
    @discardableResult
    public func onShortcut(
        _ shortcut: FeatureShortcut, perform handler: @escaping @MainActor () -> Void
    ) -> ResourceLedger.Token {
        // Store the starting keys the first time.
        _ = shortcut.libraryName
        // The same as the string-based version.
        return onShortcut(shortcut.rawValue, perform: handler)
    }

    /// Runs `pressed` when a shortcut goes down and `released` when it comes up (hold to show,
    /// release to choose), until the feature stops.
    /// - Parameters:
    ///   - shortcut: The shortcut.
    ///   - pressed: Runs on the main actor when the keys go down.
    ///   - released: Runs on the main actor when they come up.
    /// - Returns: A ledger token, to stop listening early.
    @discardableResult
    public func onShortcutHold(
        _ shortcut: FeatureShortcut, pressed: @escaping @MainActor () -> Void,
        released: @escaping @MainActor () -> Void
    ) -> ResourceLedger.Token {
        // The library's name for it.
        let name = shortcut.libraryName
        // Presses, on the main thread.
        KeyboardShortcuts.onKeyDown(for: name) { MainActor.assumeIsolated { pressed() } }
        // Releases, on the main thread.
        KeyboardShortcuts.onKeyUp(for: name) { MainActor.assumeIsolated { released() } }
        // Removing both handlers is the release.
        return resources.track(.registration) { KeyboardShortcuts.removeHandler(for: name) }
    }
}

extension FeatureShortcutRow {
    /// Creates a row for a typed feature shortcut.
    /// - Parameters:
    ///   - shortcut: The shortcut to record.
    ///   - title: The label.
    public init(_ shortcut: FeatureShortcut, title: String) {
        // Store the starting keys the first time, so the recorder shows them.
        _ = shortcut.libraryName
        // The same as the string-based row.
        self.init(name: shortcut.rawValue, title: title)
    }
}
