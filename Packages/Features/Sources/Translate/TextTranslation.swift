// NotchKit provides the settings.
import NotchKit
// SwiftUI hosts the translation session.
import SwiftUI
// The system's on-device translation.
import Translation

/// What other features (the palette, text actions) can ask Translate for. Works whether or not the
/// Translate tab is turned on; nothing leaves the Mac.
package struct TextTranslation: Equatable, Sendable {
    /// The text to translate.
    package var text: String
    /// The language to translate into; nil lets macOS pick the user's own.
    package var target: String?

    /// Asks for a translation.
    /// - Parameters:
    ///   - text: The text.
    ///   - target: The language's identifier, such as "fr"; nil uses the Translate tab's choice.
    ///   - settings: Where that choice lives.
    @MainActor package init(_ text: String, into target: String? = nil, settings: SettingsStore) {
        // Kept.
        self.text = text
        // The tab's language.
        let chosen = settings[TranslateSettings.targetLanguage]
        // The one asked for, else the tab's, else the system's.
        self.target = target ?? (chosen.isEmpty ? nil : chosen)
    }

    /// Whether this macOS can translate.
    package static var isAvailable: Bool {
        // The framework's session is new in 15.
        if #available(macOS 15, *) { true } else { false }
    }

    /// The name of the target language, or nil for the user's own.
    package var targetName: String? {
        // In the user's language.
        target.map { TranslateLanguages.name(for: $0) }
    }

    /// The identifier of a language named in the user's language or in English ("french", "Deutsch").
    /// - Parameters:
    ///   - name: What the user typed.
    ///   - locale: The user's locale.
    package static func language(named name: String, locale: Locale = .current) -> String? {
        // Without spaces around it.
        let wanted = name.trimmingCharacters(in: .whitespaces)
        // A whole word.
        guard wanted.count > 1 else { return nil }
        // The languages the system translates.
        return languages.first { id in
            // In the user's language, in English, or in the language itself.
            [locale, Locale(identifier: "en"), Locale(identifier: id)].contains { locale in
                // Any case or accents.
                locale.localizedString(forLanguageCode: id)?.compare(
                    wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
            }
        }
    }

    /// The languages Apple's translation knows, by code.
    private static let languages = [
        "ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl", "pt", "ru", "th", "tr", "uk", "vi",
        "zh",
    ]
}

extension View {
    /// Translates a text while this view is on screen, and again whenever the request changes.
    /// - Parameters:
    ///   - request: What to translate; nil does nothing.
    ///   - done: Gets the translation, or the system's reason it failed.
    @ViewBuilder
    package func translating(
        _ request: TextTranslation?, done: @escaping @MainActor (Result<String, TranslationProblem>) -> Void
    ) -> some View {
        // The session only exists on macOS 15 and later.
        if #available(macOS 15, *) {
            // Run by the view.
            modifier(TranslatingModifier(request: request, done: done))
        } else {
            // Nothing to do; callers don't offer it.
            self
        }
    }
}

/// Why a translation failed, in the system's words.
package struct TranslationProblem: Error, Equatable, Sendable {
    /// The explanation.
    package let message: String
}

/// Runs one translation after another for a view.
@available(macOS 15, *)
private struct TranslatingModifier: ViewModifier {
    /// What to translate.
    let request: TextTranslation?
    /// Gets the result.
    let done: @MainActor (Result<String, TranslationProblem>) -> Void
    /// The session's settings; changing or invalidating them runs a translation.
    @State private var configuration: TranslationSession.Configuration?

    /// The view with a session attached.
    /// - Parameter content: The view.
    func body(content: Content) -> some View {
        // As it was.
        content
            // Runs when the settings change.
            .translationTask(configuration, action: Self.work(request?.text ?? "", done: done))
            // A new request.
            .onChange(of: request, initial: true) { _, request in start(request) }
    }

    /// Turns a request into a run of `.translationTask`.
    /// - Parameter request: The request; nil stops.
    private func start(_ request: TextTranslation?) {
        // Nothing to do.
        guard let request else {
            configuration = nil
            return
        }
        // The target, or the user's own language.
        let target = request.target.map { Locale.Language(identifier: $0) }
        // The same languages again.
        if var current = configuration, current.target == target {
            // Run again.
            current.invalidate()
            // Same session settings.
            configuration = current
        } else {
            // New languages; the source is detected.
            configuration = TranslationSession.Configuration(source: nil, target: target)
        }
    }

    /// The work for one request. Built outside the main actor so the session never crosses actors.
    /// - Parameters:
    ///   - text: The text.
    ///   - done: Gets the result.
    private nonisolated static func work(
        _ text: String, done: @escaping @MainActor (Result<String, TranslationProblem>) -> Void
    ) -> (TranslationSession) async -> Void {
        // Runs in the session's task.
        { session in
            // Nothing to translate.
            guard !text.isEmpty else { return }
            // May fail (no language pack, no network for downloading one).
            do {
                // Translate.
                let response = try await session.translate(text)
                // Hand it back.
                await done(.success(response.targetText))
            } catch is CancellationError {
                // The view went away.
            } catch {
                // The system's words.
                await done(.failure(TranslationProblem(message: error.localizedDescription)))
            }
        }
    }
}
