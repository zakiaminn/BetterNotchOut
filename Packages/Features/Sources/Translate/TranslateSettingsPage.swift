// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Translate page in Settings.
extension TranslateFeature {
    /// The page: the switch, the target language and how languages are downloaded.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The languages heading.
        let languages = String(localized: "Languages", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "character.bubble",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The target language.
                SettingsRow(
                    id: "targetLanguage", title: String(localized: "Translate into", bundle: .module),
                    section: languages, keywords: ["language", "target", "translate", "into"]
                ) {
                    // The picker, or why there isn't one.
                    TranslateTargetRow(settings: settings)
                },
                // Downloads and privacy.
                SettingsRow(
                    id: "downloads", title: String(localized: "Downloaded languages", bundle: .module),
                    section: languages, keywords: ["download", "offline", "on-device", "privacy"]
                ) {
                    // An explanation.
                    Text(
                        "Translation runs on this Mac and nothing is sent anywhere. The first time you translate between two languages, macOS asks to download them. Manage them in System Settings → General → Language & Region → Translation Languages.",
                        bundle: .module
                    )
                    // Dimmed.
                    .foregroundStyle(.secondary)
                    // Wrap.
                    .fixedSize(horizontal: false, vertical: true)
                },
            ])
    }
}

/// Picks the target language on macOS 15 and later; explains the requirement before that.
struct TranslateTargetRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// The picker or the note.
    var body: some View {
        // Translation arrived in macOS 15.
        if #available(macOS 15, *) {
            // The picker.
            TranslateTargetPicker(settings: settings)
        } else {
            // The note.
            LabeledContent {
                // Nothing to pick.
                EmptyView()
            } label: {
                // The label.
                Text("Translate into", bundle: .module)
                // Why not.
                Text("Translation needs macOS 15 or later.", bundle: .module)
            }
        }
    }
}

/// The target language picker, filled from the system's list when the page shows.
@available(macOS 15, *)
struct TranslateTargetPicker: View {
    /// The settings store.
    let settings: SettingsStore
    /// The languages, once loaded.
    @State private var languages: [TranslateLanguage] = []

    /// A menu.
    var body: some View {
        // The saved target.
        let target = settings[TranslateSettings.targetLanguage]
        // Bound to the setting.
        Picker(selection: settings.binding(TranslateSettings.targetLanguage)) {
            // macOS picks the user's language.
            Text("Automatic", bundle: .module).tag("")
            // A saved target before the list loads still has a matching item.
            if !target.isEmpty, !languages.contains(where: { $0.id == target }) {
                // Its name.
                Text(verbatim: TranslateLanguages.name(for: target)).tag(target)
            }
            // Every language the system offers.
            ForEach(languages) { language in
                // Its name.
                Text(verbatim: language.name).tag(language.id)
            }
        } label: {
            // The label.
            Text("Translate into", bundle: .module)
            // What automatic means.
            Text("Automatic uses your Mac's language. The tab remembers the last language you chose.", bundle: .module)
        }
        // A pop-up menu.
        .pickerStyle(.menu)
        // Load the list while the page shows.
        .task {
            // Named and sorted.
            languages = TranslateLanguages.choices(identifiers: await TranslatePanel.supportedLanguageIDs())
        }
    }
}
