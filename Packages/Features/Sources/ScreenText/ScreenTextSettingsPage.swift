import NotchKit
import SwiftUI

extension ScreenTextFeature {
    /// The Screen Text page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Section names.
        let reading = String(localized: "Reading", bundle: .module)
        // Keys.
        let keys = String(localized: "Shortcuts", bundle: .module)
        // Claude.
        let claude = String(localized: "Ask Claude", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "text.viewfinder",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // Accuracy.
                SettingsRow(
                    id: "accurate", title: String(localized: "Accurate recognition", bundle: .module), section: reading,
                    keywords: ["ocr", "text"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenTextSettings.accurate,
                        title: String(localized: "Accurate recognition", bundle: .module),
                        detail: String(
                            localized: "Slower, but better with small or unusual text. Everything is read on this Mac.",
                            bundle: .module))
                },
                // Codes.
                SettingsRow(
                    id: "copyCodes", title: String(localized: "Copy scanned codes", bundle: .module), section: reading,
                    keywords: ["qr", "barcode"]
                ) {
                    // A switch.
                    SettingToggleRow(
                        settings: settings, key: ScreenTextSettings.copyCodes,
                        title: String(localized: "Copy scanned codes", bundle: .module),
                        detail: String(localized: "Links are never opened until you click Open.", bundle: .module))
                },
                // Text shortcut.
                SettingsRow(
                    id: "textKey", title: String(localized: "Copy text from an area", bundle: .module), section: keys,
                    keywords: ["ocr", "hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(
                        textShortcut, title: String(localized: "Copy text from an area", bundle: .module))
                },
                // Code shortcut.
                SettingsRow(
                    id: "codeKey", title: String(localized: "Scan codes on screen", bundle: .module), section: keys,
                    keywords: ["qr", "hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(codeShortcut, title: String(localized: "Scan codes on screen", bundle: .module))
                },
                // Ask shortcut.
                SettingsRow(
                    id: "askKey", title: String(localized: "Ask about an area", bundle: .module), section: keys,
                    keywords: ["claude", "hotkey"]
                ) {
                    // Recorder.
                    FeatureShortcutRow(askShortcut, title: String(localized: "Ask about an area", bundle: .module))
                },
                // The key.
                SettingsRow(
                    id: "anthropicKey", title: String(localized: "Anthropic API key", bundle: .module), section: claude,
                    keywords: ["claude", "api", "key"]
                ) {
                    // Into the Keychain.
                    AnthropicKeyRow(secrets: KeychainStore())
                },
                // The model.
                SettingsRow(
                    id: "model", title: String(localized: "Model", bundle: .module), section: claude,
                    keywords: ["claude", "opus", "sonnet", "haiku"]
                ) {
                    // A picker.
                    ChoicePickerRow(
                        settings: settings, key: ScreenTextSettings.model,
                        title: String(localized: "Model", bundle: .module),
                        detail: String(
                            localized:
                                "Only the area you picked and your question are sent, and only when you click Ask.",
                            bundle: .module),
                        choices: ClaudeModel.allCases.map { SettingChoice($0.rawValue, $0.label) })
                },
            ])
    }
}

/// The Anthropic API key: typed into a secure field and kept only in the Keychain.
struct AnthropicKeyRow: View {
    /// The Keychain.
    let secrets: any SecretStore
    /// What was typed.
    @State private var entry = ""
    /// Whether a key is saved, read when the row appears.
    @State private var hasKey = false

    /// The field, the buttons and the state.
    var body: some View {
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
                    // Into the Keychain.
                    secrets.setSecret(
                        entry.trimmingCharacters(in: .whitespacesAndNewlines), for: ScreenTextFeature.keyAccount)
                    // Cleared.
                    entry = ""
                    // Read back.
                    hasKey = secrets.secret(for: ScreenTextFeature.keyAccount) != nil
                } label: {
                    // Label.
                    Text("Save", bundle: .module)
                }
                // Needs something typed.
                .disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // Remove.
                Button {
                    // Out of the Keychain.
                    secrets.setSecret(nil, for: ScreenTextFeature.keyAccount)
                    // None now.
                    hasKey = false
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
        .onAppear { hasKey = secrets.secret(for: ScreenTextFeature.keyAccount) != nil }
    }
}
