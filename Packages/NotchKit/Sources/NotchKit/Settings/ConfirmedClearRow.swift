// SwiftUI provides the row view.
import SwiftUI

/// A Clear button that asks once more before clearing, for history only a running feature holds.
public struct ConfirmedClearRow: View {
    /// What's stored and where.
    let detail: String
    /// Whether the feature is running (it holds the history).
    let isAvailable: @MainActor () -> Bool
    /// Clears it.
    let clear: @MainActor () -> Void
    /// Whether the second click is awaited.
    @State private var confirming = false
    /// Whether it was just cleared.
    @State private var cleared = false

    /// Creates the row.
    /// - Parameters:
    ///   - detail: What's stored and where.
    ///   - isAvailable: Whether the feature that holds the history is running.
    ///   - clear: Clears it.
    public init(detail: String, isAvailable: @escaping @MainActor () -> Bool, clear: @escaping @MainActor () -> Void) {
        // Store the text.
        self.detail = detail
        // Store the check.
        self.isAvailable = isAvailable
        // Store the action.
        self.clear = clear
    }

    /// Detail on the left, the button on the right.
    public var body: some View {
        // Label and control.
        LabeledContent {
            // The button.
            Button(
                confirming
                    ? String(localized: "Click again to clear", bundle: .module)
                    : String(localized: "Clear…", bundle: .module), role: .destructive
            ) {
                // Second click clears.
                if confirming {
                    // Clear.
                    clear()
                    // Done.
                    confirming = false
                    // Say so.
                    cleared = true
                } else {
                    // Ask once more.
                    confirming = true
                }
            }
            // Only while the feature runs.
            .disabled(!isAvailable())
        } label: {
            // The heading.
            Text("Clear history", bundle: .module)
            // What's kept, or that it's gone.
            Text(cleared ? String(localized: "Cleared.", bundle: .module) : detail)
        }
    }
}
