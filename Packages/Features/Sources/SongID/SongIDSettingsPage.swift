// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Song ID page in Settings.
extension SongIDFeature {
    /// The page: the Shortcut, the hotkey, AcoustID and the history.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // Headings.
        let how = String(localized: "Recognition", bundle: .module)
        // AcoustID.
        let fallback = String(localized: "AcoustID", bundle: .module)
        // History.
        let data = String(localized: "History", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "waveform.and.magnifyingglass",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The Shortcut.
                SettingsRow(
                    id: "shortcut", title: String(localized: "Shortcut", bundle: .module), section: how,
                    keywords: ["shortcut", "shazam", "recognize", "music"]
                ) {
                    // A picker of the user's Shortcuts.
                    ShortcutPickerRow(settings: settings)
                },
                // The hotkey.
                SettingsRow(
                    id: "hotkey", title: String(localized: "Identify the song", bundle: .module), section: how,
                    keywords: ["hotkey", "keyboard"]
                ) {
                    // A recorder.
                    FeatureShortcutRow(identifyShortcut, title: String(localized: "Identify the song", bundle: .module))
                },
                // AcoustID on or off.
                SettingsRow(
                    id: "acoustID",
                    title: String(localized: "Ask AcoustID when the Shortcut finds nothing", bundle: .module),
                    section: fallback, keywords: ["acoustid", "fingerprint", "chromaprint", "fpcalc"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: SongIDSettings.useAcoustID,
                        title: String(localized: "Ask AcoustID when the Shortcut finds nothing", bundle: .module),
                        detail: String(
                            localized:
                                "Records 12 seconds of what your Mac plays (never the microphone), makes a fingerprint with Chromaprint's fpcalc and sends only the fingerprint to acoustid.org. The recording is deleted straight away. Needs fpcalc, a free AcoustID key and System Audio Recording.",
                            bundle: .module))
                },
                // The key.
                SettingsRow(
                    id: "acoustIDKey", title: String(localized: "AcoustID key", bundle: .module), section: fallback,
                    keywords: ["key", "acoustid"]
                ) {
                    // Saved in the Keychain.
                    AcoustIDKeyRow(settings: settings, secrets: KeychainStore())
                },
                // Clear.
                SettingsRow(
                    id: "clear", title: String(localized: "Clear history", bundle: .module), section: data,
                    keywords: ["clear", "delete", "history"]
                ) {
                    // Two clicks to clear.
                    ConfirmedClearRow(
                        detail: String(
                            localized: "Up to 500 songs you identified. Bookmarks stay. It all stays on this Mac.",
                            bundle: .module),
                        isAvailable: { SongIDFeature.running != nil },
                        clear: { SongIDFeature.running?.clearHistory() })
                },
            ])
    }
}

/// Picks one of the user's Shortcuts (listed, never run here).
struct ShortcutPickerRow: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// The user's Shortcuts.
    @State private var names: [String] = []

    /// The picker and how to make a Shortcut.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // The picker.
            Picker(
                selection: Binding(
                    get: { settings[SongIDSettings.shortcutName] }, set: { settings[SongIDSettings.shortcutName] = $0 })
            ) {
                // None.
                Text("None", bundle: .module).tag("")
                // The saved one, even if the list hasn't loaded.
                let saved = settings[SongIDSettings.shortcutName]
                // Shown when not in the list.
                if !saved.isEmpty, !names.contains(saved) { Text(saved).tag(saved) }
                // Each Shortcut.
                ForEach(names, id: \.self) { name in
                    // Its name.
                    Text(name).tag(name)
                }
            } label: {
                // Label.
                Text("Shortcut", bundle: .module)
            }
            // How to make one.
            Text(
                "Make a Shortcut with Recognize Music, then output its Title and Artist on two lines. Song ID runs it when you ask.",
                bundle: .module
            )
            // Small.
            .font(.caption)
            // Dimmed.
            .foregroundStyle(.secondary)
        }
        // Load the names (listing runs nothing).
        .task { names = (try? await SystemShortcuts().list()) ?? [] }
    }
}

/// The AcoustID key: typed into a secure field and saved only in the Keychain.
struct AcoustIDKeyRow: View {
    /// Typed preferences (to grey the row out while AcoustID is off).
    let settings: SettingsStore
    /// The Keychain.
    let secrets: any SecretStore
    /// What the user typed.
    @State private var entry = ""
    /// Whether a key is saved, read once when the row appears.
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
                    Text("AcoustID key", bundle: .module)
                }
                // Save.
                Button {
                    // Into the Keychain.
                    secrets.setSecret(
                        entry.trimmingCharacters(in: .whitespacesAndNewlines), for: SongIDFeature.keyAccount)
                    // Clear the field.
                    entry = ""
                    // Read the state back.
                    hasKey = secrets.secret(for: SongIDFeature.keyAccount) != nil
                } label: {
                    // Label.
                    Text("Save", bundle: .module)
                }
                // Needs something typed.
                .disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // Remove.
                Button {
                    // Delete it from the Keychain.
                    secrets.setSecret(nil, for: SongIDFeature.keyAccount)
                    // No key now.
                    hasKey = false
                } label: {
                    // Label.
                    Text("Remove", bundle: .module)
                }
                // Only when there's one.
                .disabled(!hasKey)
            }
            // The state and where to get a key.
            Text(
                hasKey
                    ? String(localized: "A key is saved in your Keychain.", bundle: .module)
                    : String(
                        localized: "Get a free application key at acoustid.org. It's kept in your Keychain.",
                        bundle: .module)
            )
            // Small.
            .font(.caption)
            // Dimmed.
            .foregroundStyle(.secondary)
        }
        // Only matters when AcoustID is on.
        .disabled(!settings[SongIDSettings.useAcoustID])
        // Read the Keychain once.
        .onAppear { hasKey = secrets.secret(for: SongIDFeature.keyAccount) != nil }
    }
}
