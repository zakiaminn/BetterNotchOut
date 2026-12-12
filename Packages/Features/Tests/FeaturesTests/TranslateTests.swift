// Foundation provides Locale and UserDefaults.
import Foundation
// NotchKit provides the settings store and the feature context.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Translate

/// Tests for the translate tab's state (HOME-10). The Translation framework itself only runs inside
/// a view on a real Mac, so these cover everything around it; the first real translation is an
/// on-device check.
@MainActor
@Suite("Translate")
struct TranslateTests {
    /// A throwaway defaults domain, so tests never touch real settings.
    /// - Parameter name: A per-test suffix.
    func makeSettings(_ name: String) -> SettingsStore {
        // A unique suite name.
        let suiteName = "TranslateTests.\(name).\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // A store over it.
        return SettingsStore(defaults: defaults)
    }

    /// The system's identifiers become named, sorted choices without duplicates.
    @Test func languageChoices() {
        // Named in US English.
        let english = Locale(identifier: "en_US")
        // A shuffled list with a repeat.
        let choices = TranslateLanguages.choices(identifiers: ["fr", "de", "en-GB", "fr", "zh-TW"], locale: english)
        // One each.
        #expect(choices.map(\.id) == ["zh-TW", "en-GB", "fr", "de"])
        // Named in the locale.
        #expect(choices.map(\.name) == ["Chinese (Taiwan)", "English (United Kingdom)", "French", "German"])
        // Named in French when the locale is French.
        #expect(TranslateLanguages.name(for: "de", locale: Locale(identifier: "fr_FR")) == "allemand")
    }

    /// Blank text asks for nothing; real text is fixed for the request and bumps its ID.
    @Test func requests() {
        // A fresh model.
        let model = TranslateModel(settings: makeSettings("requests"))
        // Only spaces.
        model.sourceText = "   \n"
        // Nothing asked.
        #expect(!model.requestTranslation())
        // No request.
        #expect(model.requestID == 0)
        // Real text.
        model.sourceText = "  Bonjour  "
        // Asked.
        #expect(model.requestTranslation())
        // One request.
        #expect(model.requestID == 1)
        // Trimmed.
        #expect(model.pendingText == "Bonjour")
        // Running.
        #expect(model.isTranslating)
        // Editing afterwards doesn't change the pending text.
        model.sourceText = "Salut"
        // Still the original.
        #expect(model.pendingText == "Bonjour")
    }

    /// Results, errors and cancellation end the run.
    @Test func results() {
        // A fresh model.
        let model = TranslateModel(settings: makeSettings("results"))
        // What was copied.
        var copied: [String] = []
        // Record instead of touching the real clipboard.
        model.copyText = { copied.append($0) }
        // Nothing to copy yet.
        model.copyResult()
        // Nothing copied.
        #expect(copied.isEmpty)
        // A run.
        model.sourceText = "Bonjour"
        // Asked.
        model.requestTranslation()
        // It finishes.
        model.finish(text: "Hello", sourceLanguageID: "fr")
        // The result.
        #expect(model.resultText == "Hello")
        // Not running.
        #expect(!model.isTranslating)
        // The detected language, named.
        #expect(model.detectedLanguageName == TranslateLanguages.name(for: "fr"))
        // Copy.
        model.copyResult()
        // The translation.
        #expect(copied == ["Hello"])
        // A failing run.
        model.requestTranslation()
        // It fails.
        model.fail("No language pack")
        // The reason.
        #expect(model.errorMessage == "No language pack")
        // Not running.
        #expect(!model.isTranslating)
        // Editing clears the error.
        model.sourceText = "Bonjour !"
        // Gone.
        #expect(model.errorMessage == nil)
        // A cancelled run.
        model.requestTranslation()
        // Cancelled.
        model.cancel()
        // Not running, and no error.
        #expect(!model.isTranslating && model.errorMessage == nil)
        // Clearing empties everything.
        model.clear()
        // Empty.
        #expect(model.sourceText.isEmpty && model.resultText.isEmpty && model.detectedLanguageID == nil)
    }

    /// The target is saved in settings, and changing it translates a shown result again.
    @Test func targetIsRemembered() {
        // Shared settings.
        let settings = makeSettings("target")
        // A model.
        let model = TranslateModel(settings: settings)
        // Automatic by default.
        #expect(model.targetID.isEmpty)
        // Picking a target before anything was translated just saves it.
        model.chooseTarget("de")
        // Saved.
        #expect(settings[TranslateSettings.targetLanguage] == "de")
        // No request.
        #expect(model.requestID == 0)
        // A new model over the same settings remembers it.
        #expect(TranslateModel(settings: settings).targetID == "de")
        // A translated text.
        model.sourceText = "Hello"
        // Asked.
        model.requestTranslation()
        // Done.
        model.finish(text: "Hallo", sourceLanguageID: "en")
        // A new target.
        model.chooseTarget("fr")
        // Translated again.
        #expect(model.requestID == 2)
        // The same target again changes nothing.
        model.chooseTarget("fr")
        // No extra request.
        #expect(model.requestID == 2)
        // The automatic name.
        model.chooseTarget("")
        // Reads "Automatic" (from the catalog's English).
        #expect(model.targetName == "Automatic")
    }

    /// The feature adds its tab, forgets the text on stop and leaves nothing behind.
    @Test func featureLifecycle() async throws {
        // Fresh services.
        let tabs = TabRegistry()
        // A context.
        let context = FeatureContext(
            featureID: TranslateFeature.id, settings: makeSettings("feature"), permissions: PermissionsCenter(),
            tabs: tabs)
        // The feature.
        let feature = TranslateFeature(context: context)
        // Start it.
        try await feature.start()
        // The tab is there.
        #expect(tabs.tab(id: TranslateFeature.tabID) != nil)
        // Some text.
        feature.model.sourceText = "Hola"
        // Stop it.
        await feature.stop()
        // The text is gone.
        #expect(feature.model.sourceText.isEmpty)
        // So is the tab.
        #expect(tabs.tabs.isEmpty)
        // Nothing left behind.
        #expect(context.resources.isEmpty)
    }
}
