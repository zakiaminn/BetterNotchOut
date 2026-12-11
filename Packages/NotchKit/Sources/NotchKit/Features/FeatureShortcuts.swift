// KeyboardShortcuts registers system-wide hotkeys without any permission.
import KeyboardShortcuts
// SwiftUI provides the recorder row.
import SwiftUI

extension FeatureContext {
    /// Runs `handler` when the user presses a feature's recordable shortcut, until the feature stops.
    ///
    /// Shortcuts have no default keys: the user records one in the feature's Settings page with
    /// `FeatureShortcutRow`. Carbon hotkeys cost nothing until pressed and need no permission.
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
