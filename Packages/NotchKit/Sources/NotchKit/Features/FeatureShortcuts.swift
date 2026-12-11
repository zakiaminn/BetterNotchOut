// KeyboardShortcuts registers system-wide hotkeys without any permission.
import KeyboardShortcuts
// SwiftUI provides the recorder row.
import SwiftUI

/// A recordable global shortcut that belongs to a feature, such as "start or pause Pomodoro".
///
/// Features don't import KeyboardShortcuts themselves: they name a shortcut here, listen to it
/// through `FeatureContext.onShortcut` and put a `FeatureShortcutRow` on their settings page.
/// Shortcuts use Carbon hotkeys, so they need no permission and cost nothing until pressed.
public struct FeatureShortcut: Hashable, Sendable {
    /// The stored name: `feature.<feature id>.<name>`.
    public let rawValue: String

    /// Names a feature's shortcut. It has no keys until the user records some.
    /// - Parameters:
    ///   - feature: The feature it belongs to.
    ///   - name: A key unique within the feature, e.g. "startPomodoro".
    public init(_ feature: FeatureID, _ name: String) {
        // Prefix with the feature so names never collide.
        rawValue = "feature.\(feature.rawValue).\(name)"
    }

    /// The KeyboardShortcuts name it's stored under.
    var name: KeyboardShortcuts.Name {
        // Same string.
        KeyboardShortcuts.Name(rawValue)
    }
}

extension FeatureContext {
    /// Runs `handler` each time the user presses a feature shortcut, until the feature stops.
    /// - Parameters:
    ///   - shortcut: The shortcut.
    ///   - handler: Runs on the main actor.
    @discardableResult
    public func onShortcut(
        _ shortcut: FeatureShortcut, perform handler: @escaping @MainActor () -> Void
    ) -> ResourceLedger.Token {
        // Register the handler (no keys are grabbed until the user records some).
        KeyboardShortcuts.onKeyDown(for: shortcut.name) {
            // Handlers are delivered on the main thread.
            handler()
        }
        // Removing the handler is the release.
        return resources.track(.registration) {
            // Stop listening.
            KeyboardShortcuts.removeHandler(for: shortcut.name)
        }
    }
}

/// A settings row that records a feature shortcut.
public struct FeatureShortcutRow: View {
    /// The shortcut to record.
    private let shortcut: FeatureShortcut
    /// The label.
    private let title: String

    /// Creates the row.
    /// - Parameters:
    ///   - shortcut: The shortcut to record.
    ///   - title: The label.
    public init(_ shortcut: FeatureShortcut, title: String) {
        // Store the shortcut.
        self.shortcut = shortcut
        // Store the label.
        self.title = title
    }

    /// Label and recorder.
    public var body: some View {
        // KeyboardShortcuts' own recorder, labelled.
        LabeledContent(title) {
            // Records and stores the keys.
            KeyboardShortcuts.Recorder(for: shortcut.name)
        }
    }
}
