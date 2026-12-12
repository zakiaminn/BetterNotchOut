// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the language picker.
import SwiftUI

extension DictationFeature {
    /// The Dictation page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // Known, even while the feature is off.
        register(in: context.permissions)
        // The sections.
        let access = String(localized: "Permissions", bundle: .module)
        // How to start.
        let starting = String(localized: "Start dictating", bundle: .module)
        // What's typed.
        let text = String(localized: "Text", bundle: .module)
        // Row titles.
        let function = String(localized: "Hold fn (🌐)", bundle: .module)
        // The shortcut.
        let keys = String(localized: "Shortcut", bundle: .module)
        // The language.
        let language = String(localized: "Language", bundle: .module)
        // The space.
        let space = String(localized: "Add a space at the end", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "mic",
            order: FeatureSettingsPages.order,
            rows: [
                context.enabledRow(),
                // fn.
                SettingsRow(id: "fn", title: function, section: starting, keywords: ["globe", "key", "hold"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: DictationSettings.usesFunctionKey, title: function,
                        detail: FunctionKeyUse.note)
                },
                // The shortcut.
                SettingsRow(id: "shortcut", title: keys, section: starting, keywords: ["hotkey", "keyboard"]) {
                    // Recordable.
                    FeatureShortcutRow(shortcut, title: keys)
                },
                // The language.
                SettingsRow(id: "language", title: language, section: text, keywords: ["locale", "download"]) {
                    // With its model's state.
                    DictationLanguageRow(settings: settings, title: language)
                },
                // The space.
                SettingsRow(id: "space", title: space, section: text, keywords: ["spacing"]) {
                    // On or off.
                    SettingToggleRow(settings: settings, key: DictationSettings.addsSpace, title: space)
                },
            ]
                + context.permissionRows(
                    [.microphone, .speechRecognition, .accessibility, .inputMonitoring], section: access))
    }
}

/// What macOS itself does when fn is tapped.
enum FunctionKeyUse {
    /// What to tell the user about fn.
    static var note: String {
        // Read only; changing it is up to the user.
        let use = UserDefaults(suiteName: "com.apple.HIToolbox")?.object(forKey: "AppleFnUsageType") as? Int
        // Zero is "Do Nothing".
        return use == 0
            ? String(localized: "Speak while you hold it. Any other key cancels.", bundle: .module)
            : String(
                localized:
                    "Speak while you hold it. Any other key cancels. macOS also uses this key: choose Do Nothing for “Press 🌐 key to” in Keyboard settings.",
                bundle: .module)
    }
}

/// Picks the language, and downloads it if macOS can.
struct DictationLanguageRow: View {
    /// The store.
    let settings: SettingsStore
    /// The label.
    let title: String
    /// The languages that work, by name.
    @State private var locales: [Locale] = []
    /// Whether the chosen one is ready; nil until it's known.
    @State private var state: LanguageState?
    /// Whether it's being downloaded.
    @State private var isDownloading = false

    /// The picker, its note and a download button when there's something to download.
    var body: some View {
        // The choice now.
        let choice = settings.value(DictationSettings.language)
        // Label and controls.
        LabeledContent {
            // Side by side.
            HStack {
                // Only if macOS can.
                if state == .downloadable {
                    // From Apple.
                    Button(String(localized: "Download", bundle: .module)) { download() }
                        // Once.
                        .disabled(isDownloading)
                }
                // Every language.
                Picker(
                    selection: Binding(
                        get: { settings.value(DictationSettings.language) },
                        set: { settings.set($0, for: DictationSettings.language) })
                ) {
                    // The Mac's.
                    Text("Same as macOS", bundle: .module).tag("")
                    // Each one.
                    ForEach(locales, id: \.identifier) { locale in
                        // In the user's language.
                        Text(verbatim: Self.name(of: locale)).tag(locale.identifier)
                    }
                } label: {
                    // Spoken.
                    Text(verbatim: title)
                }
                // The row has its own label.
                .labelsHidden()
                // As wide as it needs.
                .fixedSize()
            }
        } label: {
            // The title.
            Text(verbatim: title)
            // Whether it works.
            Text(verbatim: note)
        }
        // Asked once.
        .task { locales = await SpeechEngine.locales().sorted { Self.name(of: $0) < Self.name(of: $1) } }
        // Asked again for another language.
        .task(id: choice) {
            // Not known yet.
            state = nil
            // Now.
            state = await SpeechEngine.state(of: DictationSettings.locale(in: settings))
        }
    }

    /// Whether the language works, in words.
    private var note: String {
        // Busy.
        if isDownloading { return String(localized: "Downloading…", bundle: .module) }
        // By state.
        return switch state {
        // A moment.
        case nil: String(localized: "Checking…", bundle: .module)
        // Here.
        case .ready: String(localized: "Ready. Speech is recognized on this Mac.", bundle: .module)
        // Not here yet.
        case .downloadable:
            String(localized: "macOS needs to download this language once.", bundle: .module)
        // Never.
        case .unsupported:
            String(
                localized:
                    "This language can't be recognized on this Mac. You may be able to add it in Keyboard settings, under Dictation.",
                bundle: .module)
        }
    }

    /// Downloads the language.
    private func download() {
        // Busy.
        isDownloading = true
        // May take a while.
        Task {
            // From Apple.
            let isReady = await SpeechEngine.download(DictationSettings.locale(in: settings))
            // Done.
            isDownloading = false
            // Its state now; after a failure the button stays.
            state = isReady ? .ready : .downloadable
        }
    }

    /// A language's name.
    /// - Parameter locale: The language.
    private static func name(of locale: Locale) -> String {
        // In the user's language.
        Locale.current.localizedString(forIdentifier: locale.identifier) ?? locale.identifier
    }
}
