// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI
// Translation provides on-device translation (macOS 15 and later).
import Translation

/// The translate tab: the translator on macOS 15 and later, an explanation before that (HOME-10,
/// PRD §7: features that need newer systems say so instead of breaking).
struct TranslateTabView: View {
    /// The shared state.
    let model: TranslateModel

    /// The translator or the explanation.
    var body: some View {
        // Translation arrived in macOS 15.
        if #available(macOS 15, *) {
            // The real thing.
            TranslatePanel(model: model)
        } else {
            // Why it isn't here.
            TranslateUnavailableView()
        }
    }
}

/// Explains that translation needs a newer macOS.
struct TranslateUnavailableView: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// An icon and a sentence.
    var body: some View {
        // Centered.
        VStack(spacing: 6) {
            // The translate symbol.
            Image(systemName: "character.bubble")
                // A little larger than body text.
                .font(.system(size: 20))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Decorative.
                .accessibilityHidden(true)
            // The reason.
            Text("Translation needs macOS 15 or later.", bundle: .module)
                // Body size.
                .font(theme.font(.body))
                // White.
                .foregroundStyle(theme.primary)
        }
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The translator: the text, the target language, and the result with a copy button.
@available(macOS 15, *)
struct TranslatePanel: View {
    /// The shared state.
    @Bindable var model: TranslateModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the field has the keyboard.
    @FocusState private var fieldFocused: Bool
    /// The session settings; changing or invalidating them runs a translation.
    @State private var configuration: TranslationSession.Configuration?

    /// Field, target, result.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // The text and the button.
            inputRow
            // The target and the detected language.
            languageRow
            // The translation, the error or a hint.
            resultArea
        }
        // Breathing room inside the tab.
        .padding(.horizontal, 12)
        // A little above and below.
        .padding(.vertical, 8)
        // Fill the tab from the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Runs whenever `configuration` changes or is invalidated; the framework asks to download
        // languages the first time a pair is used.
        .translationTask(configuration, action: Self.translation(for: model))
        // Each request starts a run.
        .onChange(of: model.requestID) { startTranslation() }
        // On opening.
        .onAppear {
            // Ready to type.
            fieldFocused = true
            // A run cut off when the tab last closed won't finish.
            if model.isTranslating { model.cancel() }
        }
        // The language list, once per feature run, only while the tab shows.
        .task {
            // Already loaded.
            guard model.languages.isEmpty else { return }
            // Named and sorted.
            model.languages = TranslateLanguages.choices(identifiers: await Self.supportedLanguageIDs())
        }
    }

    /// The text field and the Translate button.
    private var inputRow: some View {
        // Side by side, aligned at the top as the field grows.
        HStack(alignment: .top, spacing: 8) {
            // The text, up to three lines.
            TextField(text: $model.sourceText, axis: .vertical) {
                // Placeholder.
                Text("Type or paste text to translate", bundle: .module)
            }
            // No bezel; the row draws its own background.
            .textFieldStyle(.plain)
            // Up to three lines, then it scrolls.
            .lineLimit(1...3)
            // Body size.
            .font(theme.font(.body))
            // White text.
            .foregroundStyle(theme.primary)
            // Takes the keyboard when the tab opens.
            .focused($fieldFocused)
            // Return translates.
            .onSubmit { model.requestTranslation() }
            // Translates.
            Button {
                // Ask for it.
                model.requestTranslation()
            } label: {
                // An arrow.
                Image(systemName: "arrow.right.circle.fill")
                    // Body size.
                    .font(theme.font(.body))
            }
            // No bezel.
            .buttonStyle(.plain)
            // The accent.
            .foregroundStyle(theme.accent)
            // Off with nothing to translate.
            .disabled(model.sourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            // Named for VoiceOver and on hover.
            .help(Text("Translate", bundle: .module))
            // Named for VoiceOver.
            .accessibilityLabel(Text("Translate", bundle: .module))
        }
        // Room inside the background.
        .padding(.horizontal, 10)
        // A comfortable height.
        .padding(.vertical, 7)
        // A faint rounded background.
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.subtle))
    }

    /// The target picker and, after a translation, the language it came from.
    private var languageRow: some View {
        // Side by side.
        HStack(spacing: 8) {
            // The target, remembered between uses.
            Picker(
                selection: Binding(
                    get: { model.targetID },
                    set: { id in
                        // A closure, not a method reference: Swift 6.3 crashes on the latter here.
                        model.chooseTarget(id)
                    })
            ) {
                // macOS picks the user's language.
                Text("Automatic", bundle: .module).tag("")
                // A saved target before the list loads still has a matching item.
                if !model.targetID.isEmpty, !model.languages.contains(where: { $0.id == model.targetID }) {
                    // Its name.
                    Text(verbatim: model.targetName).tag(model.targetID)
                }
                // Every language the system offers.
                ForEach(model.languages) { language in
                    // Its name.
                    Text(verbatim: language.name).tag(language.id)
                }
            } label: {
                // The label.
                Text("Into", bundle: .module)
            }
            // A pop-up menu.
            .pickerStyle(.menu)
            // Only as wide as it needs.
            .fixedSize()
            // Caption size.
            .font(theme.font(.caption))
            // Push the rest right.
            Spacer(minLength: 0)
            // The detected language, once known.
            if let source = model.detectedLanguageName, !model.resultText.isEmpty {
                // "From French".
                Text("From \(source)", bundle: .module)
                    // Small.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
        }
    }

    /// The translation with its copy button, the error, a spinner or a hint.
    @ViewBuilder private var resultArea: some View {
        // What to show.
        if let error = model.errorMessage {
            // The system's explanation.
            Text(error)
                // Small.
                .font(theme.font(.caption))
                // Amber.
                .foregroundStyle(.orange)
                // Wrap.
                .fixedSize(horizontal: false, vertical: true)
        } else if model.isTranslating {
            // A small spinner while it works.
            ProgressView()
                // Small.
                .controlSize(.small)
                // Centered.
                .frame(maxWidth: .infinity)
        } else if !model.resultText.isEmpty {
            // The translation and the copy button.
            HStack(alignment: .top, spacing: 8) {
                // Scrolls when long.
                ScrollView {
                    // The translation.
                    Text(verbatim: model.resultText)
                        // Body size.
                        .font(theme.font(.body))
                        // White.
                        .foregroundStyle(theme.primary)
                        // Selectable.
                        .textSelection(.enabled)
                        // Left-aligned across the width.
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // No scroll bar over the island.
                .scrollIndicators(.never)
                // Copies it.
                Button {
                    // Onto the clipboard.
                    model.copyResult()
                } label: {
                    // Two sheets.
                    Image(systemName: "doc.on.doc")
                        // Caption size.
                        .font(theme.font(.caption))
                }
                // No bezel.
                .buttonStyle(.plain)
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Named for VoiceOver and on hover.
                .help(Text("Copy Translation", bundle: .module))
                // Named for VoiceOver.
                .accessibilityLabel(Text("Copy Translation", bundle: .module))
            }
        } else {
            // How it works.
            Text("Press Return to translate. Translation happens on this Mac.", bundle: .module)
                // Small.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
        }
    }

    /// Turns a request into a run of `.translationTask`.
    private func startTranslation() {
        // Nil lets macOS pick the user's own language.
        let target = model.targetID.isEmpty ? nil : Locale.Language(identifier: model.targetID)
        // The same target again: invalidating runs the task once more.
        if var current = configuration, current.target == target {
            // A new version of the same settings.
            current.invalidate()
            // Store it to trigger the run.
            configuration = current
        } else {
            // A new target (or the first run); the source is detected from the text.
            configuration = TranslationSession.Configuration(source: nil, target: target)
        }
    }

    /// The work `.translationTask` runs: translate the pending text and hand the result back.
    ///
    /// Built outside the main actor so the session never crosses actors; only strings do.
    /// - Parameter model: The shared state.
    nonisolated static func translation(for model: TranslateModel) -> (TranslationSession) async -> Void {
        // Runs once per request.
        return { session in
            // The text fixed when it was asked for.
            let text = await model.pendingText
            // Nothing to do.
            guard !text.isEmpty else { return }
            // Translate.
            do {
                // On this Mac.
                let response = try await session.translate(text)
                // Show it, with the language it came from.
                await model.finish(
                    text: response.targetText, sourceLanguageID: response.sourceLanguage.minimalIdentifier)
            } catch is CancellationError {
                // The tab closed; nothing went wrong.
                await model.cancel()
            } catch {
                // Show why.
                await model.fail(error.localizedDescription)
            }
        }
    }

    /// The languages the system can translate, as minimal identifiers.
    ///
    /// Off the main actor, because `LanguageAvailability` isn't Sendable.
    nonisolated static func supportedLanguageIDs() async -> [String] {
        // Asks the system's translation service.
        let availability = LanguageAvailability()
        // Every supported language.
        let languages = await availability.supportedLanguages
        // As identifiers such as "fr" or "zh-TW".
        return languages.map(\.minimalIdentifier)
    }
}
