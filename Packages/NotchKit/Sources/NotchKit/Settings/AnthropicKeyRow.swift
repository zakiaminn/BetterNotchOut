// SwiftUI provides the view types.
import SwiftUI

/// The Anthropic API key: typed into a secure field and kept only in the Keychain.
public struct AnthropicKeyRow: View {
    /// The Keychain.
    let secrets: any SecretStore
    /// Called after the key was saved or removed.
    let onChange: @MainActor () -> Void
    /// What was typed.
    @State private var entry = ""
    /// Whether a key is saved, read when the row appears.
    @State private var hasKey = false

    /// Creates the row.
    /// - Parameters:
    ///   - secrets: The Keychain.
    ///   - onChange: Called after the key was saved or removed.
    public init(secrets: any SecretStore, onChange: @escaping @MainActor () -> Void = {}) {
        // Kept.
        self.secrets = secrets
        // Kept.
        self.onChange = onChange
    }

    /// The field, the buttons and the state.
    public var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // The field and buttons.
            HStack {
                // Hidden as it's typed.
                SecureField(text: $entry, prompt: Text("Paste your key", bundle: .module)) {
                    // The label.
                    Text("Anthropic API key", bundle: .module)
                }
                // Save.
                Button {
                    // Without stray spaces.
                    save(typed)
                } label: {
                    // Label.
                    Text("Save", bundle: .module)
                }
                // Needs something typed.
                .disabled(typed.isEmpty)
                // Remove.
                Button {
                    // Out of the Keychain.
                    save(nil)
                } label: {
                    // Label.
                    Text("Remove", bundle: .module)
                }
                // Only when there's one.
                .disabled(!hasKey)
            }
            // The state and where to get one.
            Text(
                hasKey
                    ? String(localized: "A key is saved in your Keychain.", bundle: .module)
                    : String(
                        localized:
                            "Create a key in the Claude Console at platform.claude.com. It's kept in your Keychain.",
                        bundle: .module)
            )
            // Small.
            .font(.caption)
            // Dimmed.
            .foregroundStyle(.secondary)
        }
        // Read the Keychain once.
        .onAppear { hasKey = secrets.secret(for: ClaudeAPI.keyAccount) != nil }
    }

    /// What was typed, without stray spaces.
    private var typed: String {
        // Pasting often brings a line break.
        entry.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Saves or removes the key.
    /// - Parameter key: The key, or nil to remove it.
    private func save(_ key: String?) {
        // To the Keychain.
        secrets.setSecret(key, for: ClaudeAPI.keyAccount)
        // Cleared.
        entry = ""
        // Read back.
        hasKey = secrets.secret(for: ClaudeAPI.keyAccount) != nil
        // Whoever uses it.
        onChange()
    }
}
