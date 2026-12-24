// AppKit provides the file picker.
import AppKit
// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI
// UniformTypeIdentifiers names the audio file types the picker accepts.
import UniformTypeIdentifiers

/// The Typing Sounds page in Settings.
extension TypingSoundsFeature {
    /// The page: the sound, the volume, which apps, and the permission it needs.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The headings.
        let sound = String(localized: "Sound", bundle: .texts)
        // Where.
        let apps = String(localized: "Where", bundle: .texts)
        // Permission.
        let permission = String(localized: "Permission", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "keyboard.badge.ellipsis",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The preset.
                SettingsRow(
                    id: "preset", title: String(localized: "Sound", bundle: .texts), section: sound,
                    keywords: ["typewriter", "mechanical", "click", "keyboard"]
                ) {
                    // A menu.
                    ChoicePickerRow(
                        settings: settings, key: TypingSoundsSettings.preset,
                        title: String(localized: "Sound", bundle: .texts),
                        choices: KeySoundPreset.allCases.map { SettingChoice($0, TypingSoundNames.name($0)) })
                },
                // The user's own file.
                SettingsRow(
                    id: "customFile", title: String(localized: "Your own sound", bundle: .texts), section: sound,
                    keywords: ["custom", "file", "own"]
                ) {
                    // Path and button.
                    CustomKeySoundRow(settings: settings)
                },
                // The volume.
                SettingsRow(
                    id: "volume", title: String(localized: "Volume", bundle: .texts), section: sound,
                    keywords: ["volume", "loud"]
                ) {
                    // A slider in percent.
                    NumberSliderRow(
                        settings: settings, key: TypingSoundsSettings.volume,
                        title: String(localized: "Volume", bundle: .texts), range: 0...1, step: 0.05,
                        format: { "\(Int(($0 * 100).rounded())) %" })
                },
                // Music pause.
                SettingsRow(
                    id: "pauseForAudio", title: String(localized: "Quiet while other audio plays", bundle: .texts),
                    section: apps, keywords: ["music", "pause", "audio", "call"]
                ) {
                    // The toggle.
                    SettingToggleRow(
                        settings: settings, key: TypingSoundsSettings.pauseForAudio,
                        title: String(localized: "Quiet while other audio plays", bundle: .texts),
                        detail: String(
                            localized: "Key sounds are always silent in password fields.", bundle: .texts))
                },
                // The allow list.
                SettingsRow(
                    id: "apps", title: String(localized: "Only in these apps", bundle: .texts), section: apps,
                    keywords: ["apps", "allow", "list"]
                ) {
                    // Add and remove apps; empty means every app.
                    AppListRow(
                        settings: settings, key: TypingSoundsSettings.apps,
                        title: String(localized: "Only in these apps (empty: every app)", bundle: .texts))
                },
            ] + context.permissionRows(Array(requiredPermissions).sorted(), section: permission))
    }
}

/// The custom sound's file and a button to pick one.
struct CustomKeySoundRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// Name, Choose and Clear.
    var body: some View {
        // The stored path.
        let path = settings[TypingSoundsSettings.customFile]
        // Label left, buttons right.
        LabeledContent {
            // Pick a file.
            Button(String(localized: "Choose…", bundle: .texts)) { choose() }
            // Forget it.
            if !path.isEmpty {
                // Clear.
                Button(String(localized: "Clear", bundle: .texts)) { settings[TypingSoundsSettings.customFile] = "" }
            }
        } label: {
            // The heading.
            Text("Your own sound", bundle: .texts)
            // The file's name, or a hint.
            Text(
                path.isEmpty
                    ? String(localized: "A short audio file; pick “Your own sound” above to use it.", bundle: .texts)
                    : URL(fileURLWithPath: path).lastPathComponent)
        }
    }

    /// Asks for an audio file and selects the custom preset.
    private func choose() {
        // A file picker.
        let panel = NSOpenPanel()
        // Audio only.
        panel.allowedContentTypes = [.audio]
        // One file.
        panel.allowsMultipleSelection = false
        // Picked one.
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // Remember it.
        settings[TypingSoundsSettings.customFile] = url.path
        // And use it.
        settings[TypingSoundsSettings.preset] = .custom
    }
}

/// Display names for the presets.
enum TypingSoundNames {
    /// A preset's name.
    /// - Parameter preset: The preset.
    static func name(_ preset: KeySoundPreset) -> String {
        // One each.
        switch preset {
        case .typewriter:
            // Typewriter.
            return String(localized: "Typewriter", bundle: .texts)
        case .tactile:
            // Tactile.
            return String(localized: "Tactile", bundle: .texts)
        case .clicky:
            // Clicky.
            return String(localized: "Clicky", bundle: .texts)
        case .linear:
            // Linear.
            return String(localized: "Linear", bundle: .texts)
        case .softDome:
            // Soft dome.
            return String(localized: "Soft dome", bundle: .texts)
        case .wooden:
            // Wooden.
            return String(localized: "Wooden", bundle: .texts)
        case .bubble:
            // Bubble.
            return String(localized: "Bubble", bundle: .texts)
        case .retro:
            // Retro.
            return String(localized: "Retro", bundle: .texts)
        case .custom:
            // The user's file.
            return String(localized: "Your own sound", bundle: .texts)
        }
    }
}
