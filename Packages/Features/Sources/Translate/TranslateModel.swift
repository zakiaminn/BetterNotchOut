// AppKit provides NSPasteboard.
import AppKit
// NotchKit provides the settings store.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Translate settings (HOME-10).
enum TranslateSettings {
    /// The language to translate into, as a minimal identifier such as "fr" or "zh-TW"; empty lets
    /// macOS pick the user's own language.
    static let targetLanguage = SettingKey<String>("translate.targetLanguage", default: "")
}

/// A language offered as a target.
struct TranslateLanguage: Identifiable, Hashable, Sendable {
    /// The minimal identifier, such as "en-GB"; also what's saved.
    let id: String
    /// Its name in the user's language, such as "English (United Kingdom)".
    let name: String
}

/// Turns the system's language list into named, sorted choices.
enum TranslateLanguages {
    /// A language's name in a locale, or the identifier when the locale doesn't know it.
    /// - Parameters:
    ///   - id: The language's identifier.
    ///   - locale: The locale to name it in.
    static func name(for id: String, locale: Locale = .current) -> String {
        // The locale's name for it.
        locale.localizedString(forIdentifier: id) ?? id
    }

    /// Named choices for identifiers, without duplicates, sorted by name.
    /// - Parameters:
    ///   - identifiers: Minimal identifiers from the system.
    ///   - locale: The locale to name and sort them in.
    static func choices(identifiers: [String], locale: Locale = .current) -> [TranslateLanguage] {
        // Each identifier once, in the order first seen.
        var seen = Set<String>()
        // Named.
        let languages = identifiers.filter { seen.insert($0).inserted }.map { id in
            // The name in the locale.
            TranslateLanguage(id: id, name: name(for: id, locale: locale))
        }
        // Alphabetical in the user's language.
        return languages.sorted { $0.name.compare($1.name, locale: locale) == .orderedAscending }
    }
}

/// The translate tab's state: the text, the target and the result (HOME-10).
///
/// The Translation framework only works inside a SwiftUI view on macOS 15, so the model holds
/// state and requests, and the view runs them (`TranslatePanel`).
@MainActor
@Observable
final class TranslateModel {
    /// The text to translate.
    var sourceText = "" {
        // A new text makes the old error stale.
        didSet { if sourceText != oldValue { errorMessage = nil } }
    }
    /// The last translation.
    private(set) var resultText = ""
    /// The language the last text was found to be in.
    private(set) var detectedLanguageID: String?
    /// Why the last translation failed.
    private(set) var errorMessage: String?
    /// Whether a translation is running.
    private(set) var isTranslating = false
    /// Bumped for every request; the view turns each bump into a translation.
    private(set) var requestID = 0
    /// The text the pending request translates, fixed when it was asked for.
    private(set) var pendingText = ""
    /// The languages the system can translate into, once loaded.
    var languages: [TranslateLanguage] = []

    /// Where the target language is remembered.
    @ObservationIgnored let settings: SettingsStore
    /// Puts text on the clipboard; tests swap it for a recorder.
    @ObservationIgnored var copyText: @MainActor (String) -> Void = { text in
        // Replace what's on the general pasteboard.
        NSPasteboard.general.clearContents()
        // As plain text.
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// Creates the model.
    /// - Parameter settings: Where the target language is remembered.
    init(settings: SettingsStore) {
        // Keep the store.
        self.settings = settings
    }

    /// The target language's identifier; empty means automatic. Saved, so it's remembered.
    var targetID: String {
        // Read from settings.
        get { settings[TranslateSettings.targetLanguage] }
        // Written to settings.
        set { settings[TranslateSettings.targetLanguage] = newValue }
    }

    /// The name of the target language, or "Automatic".
    var targetName: String {
        // Empty is automatic.
        targetID.isEmpty ? String(localized: "Automatic", bundle: .module) : TranslateLanguages.name(for: targetID)
    }

    /// The name of the language the last text was in, if known.
    var detectedLanguageName: String? {
        // Named in the user's language.
        detectedLanguageID.map { TranslateLanguages.name(for: $0) }
    }

    /// Asks for a translation of the text as it stands.
    /// - Returns: Whether there was anything to translate.
    @discardableResult
    func requestTranslation() -> Bool {
        // Leading and trailing spaces don't count.
        let text = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing to translate.
        guard !text.isEmpty else { return false }
        // Fix the text for this request.
        pendingText = text
        // Running.
        isTranslating = true
        // No old error.
        errorMessage = nil
        // Tell the view.
        requestID &+= 1
        // Asked.
        return true
    }

    /// Shows a finished translation.
    /// - Parameters:
    ///   - text: The translation.
    ///   - sourceLanguageID: The language the text was found to be in.
    func finish(text: String, sourceLanguageID: String) {
        // The result.
        resultText = text
        // Where it came from.
        detectedLanguageID = sourceLanguageID
        // Done.
        isTranslating = false
    }

    /// Shows why a translation failed.
    /// - Parameter message: The system's explanation.
    func fail(_ message: String) {
        // Show it.
        errorMessage = message
        // Done.
        isTranslating = false
    }

    /// Stops waiting for a translation that won't come (the view went away mid-way).
    func cancel() {
        // Not running any more; no error, nothing went wrong.
        isTranslating = false
    }

    /// Changes the target language, translating the text again if it was already translated.
    /// - Parameter id: The language's identifier; empty for automatic.
    func chooseTarget(_ id: String) {
        // Nothing changes.
        guard id != targetID else { return }
        // Remember it.
        targetID = id
        // A shown translation follows the new target.
        if !resultText.isEmpty { requestTranslation() }
    }

    /// Copies the translation.
    func copyResult() {
        // Only when there is one.
        guard !resultText.isEmpty else { return }
        // Onto the clipboard.
        copyText(resultText)
    }

    /// Empties the text, the result and any error.
    func clear() {
        // The text.
        sourceText = ""
        // The result.
        resultText = ""
        // Its language.
        detectedLanguageID = nil
        // Any error.
        errorMessage = nil
        // Not running.
        isTranslating = false
    }
}
