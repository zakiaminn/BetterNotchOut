// NotchKit puts errors in words.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws.
import SwiftUI

/// The Ask AI tab: the conversation over a field.
struct AskTab: View {
    /// The conversation.
    @Bindable var model: AskModel
    /// The way to the settings page with the key.
    let page: String
    /// Asks what's in the field.
    let send: @MainActor () -> Void
    /// Asks the last question again.
    let repeatLast: @MainActor () -> Void
    /// Stops the answer.
    let stopAnswer: @MainActor () -> Void
    /// Starts over.
    let clear: @MainActor () -> Void
    /// Copies some text.
    let copy: @MainActor (String) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the field has the keyboard.
    @FocusState private var isTyping: Bool

    /// The conversation, then the field.
    var body: some View {
        // One below the other.
        VStack(alignment: .leading, spacing: 8) {
            // What was said, or what this is.
            if model.turns.isEmpty { welcome } else { conversation }
            // The field.
            input
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .onAppear {
            // Ready to type.
            isTyping = true
        }
        // For the note.
        .task { await model.checkKey() }
        // Links go to the web, or nowhere.
        .environment(\.openURL, OpenURLAction { AnswerText.isAllowed($0) ? .systemAction : .discarded })
    }

    /// What to know before the first question.
    private var welcome: some View {
        // In the middle.
        VStack(spacing: 6) {
            // Its sign.
            Image(systemName: "sparkles").font(theme.font(.header)).foregroundStyle(theme.accent)
                .accessibilityHidden(true)
            // Without a key nothing works.
            if model.hasKey == false {
                // Where to go.
                IslandNote(Text(verbatim: ClaudeError.noKey.message(page: page)))
                    // There.
                    .opensSettings(at: AskAIFeature.settingsPlace("anthropicKey"))
            } else {
                // What's sent.
                IslandNote(
                    Text(
                        "Ask Claude anything. Only what you type here is sent, with your own API key.", bundle: .texts)
                )
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Everything that was said.
    private var conversation: some View {
        // The newest at the bottom.
        ScrollView {
            // One below the other.
            LazyVStack(alignment: .leading, spacing: 12) {
                // Each.
                ForEach(model.turns) { turn in
                    // The last one can be repeated.
                    AskTurnView(
                        turn: turn, page: page, repeatLast: turn.id == model.turns.last?.id ? repeatLast : nil,
                        copy: copy)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .defaultScrollAnchor(.bottom)
        .scrollIndicators(.never)
    }

    /// The field and its buttons.
    private var input: some View {
        // Side by side, at the last line.
        HStack(alignment: .bottom, spacing: 8) {
            // Grows with the question.
            TextField(text: $model.draft, axis: .vertical) {
                // What to do.
                Text("Ask Claude", bundle: .texts)
            }
            .textFieldStyle(.plain).font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(1...4)
            .focused($isTyping)
            .onSubmit {
                // Return sends; Option-Return makes a new line.
                send()
                // The next one.
                isTyping = true
            }
            // Stop, or send.
            if model.isAnswering {
                // Stops.
                AskButton(symbol: "stop.circle.fill", label: Text("Stop", bundle: .texts), action: stopAnswer)
            } else {
                // Sends.
                AskButton(symbol: "arrow.up.circle.fill", label: Text("Send", bundle: .texts), action: send)
                    .disabled(!model.canSend)
            }
            // Starts over.
            if !model.turns.isEmpty {
                // Empties it.
                AskButton(symbol: "square.and.pencil", label: Text("New Chat", bundle: .texts), action: clear)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.subtle))
    }
}

/// A button that's just a symbol.
private struct AskButton: View {
    /// The symbol.
    let symbol: String
    /// What it does, in words.
    let label: Text
    /// What it does.
    let action: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether it can be pressed.
    @Environment(\.isEnabled) private var isEnabled

    /// The symbol.
    var body: some View {
        // Without a frame around it.
        Button(action: action) { Image(systemName: symbol).font(theme.font(.body)) }
            .buttonStyle(.plain).foregroundStyle(isEnabled ? theme.primary : theme.secondary)
            .help(label).accessibilityLabel(label)
    }
}

/// One question and its answer.
private struct AskTurnView: View {
    /// Both.
    let turn: AskTurn
    /// The way to the settings page with the key.
    let page: String
    /// Asks it again; nil if it isn't the last one.
    let repeatLast: (@MainActor () -> Void)?
    /// Copies some text.
    let copy: @MainActor (String) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The question on the right, the answer below it.
    var body: some View {
        // One below the other.
        VStack(alignment: .leading, spacing: 6) {
            // The question, set apart.
            Text(verbatim: turn.question).font(theme.font(.body)).foregroundStyle(theme.primary).textSelection(.enabled)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(theme.subtle))
                .frame(maxWidth: .infinity, alignment: .trailing)
            // The answer in its parts.
            ForEach(AnswerText.parts(of: turn.answer)) { part in
                // Code, or words.
                if part.isCode {
                    // As it is.
                    AnswerCode(text: part.text, copy: copy)
                } else {
                    // With bold and links.
                    Text(AnswerText.styled(part.text)).font(theme.font(.body)).foregroundStyle(theme.primary)
                        .tint(theme.accent).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            }
            // How it's coming along.
            footer
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// What comes below the answer.
    @ViewBuilder private var footer: some View {
        // While it's being written.
        if turn.state == .answering {
            // Before the first word.
            if turn.answer.isEmpty {
                // It thinks first.
                HStack(spacing: 6) {
                    // Turning.
                    ProgressView().controlSize(.mini)
                    // In words.
                    IslandNote(Text("Thinking…", bundle: .texts))
                }
            }
        } else {
            // What went wrong, and what can be done.
            HStack(spacing: 8) {
                // In words.
                if let note { IslandNote(Text(verbatim: note)) }
                // The whole answer.
                if !turn.answer.isEmpty {
                    // On the clipboard.
                    Button {
                        copy(turn.answer)
                    } label: {
                        Text("Copy", bundle: .texts)
                    }
                }
                // Once more.
                if canRepeat, let repeatLast {
                    // The same question.
                    Button(action: repeatLast) { Text("Try Again", bundle: .texts) }
                }
            }
            .buttonStyle(IslandPillButtonStyle())
        }
    }

    /// Whether asking again could help.
    private var canRepeat: Bool {
        // After a problem.
        switch turn.state {
        // The same question would be declined again.
        case .failed(.declined): false
        // Something went wrong.
        case .failed, .offline, .stopped: true
        // All is well.
        case .answering, .done, .tooLong: false
        }
    }

    /// What to say about how it ended.
    private var note: String? {
        // By state.
        switch turn.state {
        // Nothing.
        case .answering, .done: nil
        // By the user.
        case .stopped: String(localized: "Stopped.", bundle: .texts)
        // Cut off.
        case .tooLong: String(localized: "The answer got too long and was cut off.", bundle: .texts)
        // In the usual words.
        case .failed(let error): error.message(page: page)
        // No network.
        case .offline: String(localized: "The connection to Anthropic failed.", bundle: .texts)
        }
    }
}

/// A block of code.
private struct AnswerCode: View {
    /// The code.
    let text: String
    /// Copies some text.
    let copy: @MainActor (String) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The code with a button to copy it.
    var body: some View {
        // The button at the top.
        HStack(alignment: .top, spacing: 6) {
            // Long lines scroll.
            ScrollView(.horizontal) {
                // As it is.
                Text(verbatim: text).font(.system(size: 11 * theme.layoutScale, design: .monospaced))
                    .foregroundStyle(theme.primary).textSelection(.enabled).fixedSize()
            }
            .scrollIndicators(.never)
            // On the clipboard.
            AskButton(symbol: "doc.on.doc", label: Text("Copy Code", bundle: .texts)) { copy(text) }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.subtle))
    }
}

/// The Ask AI page in Settings.
extension AskAIFeature {
    /// The page: the switch, the key and the model.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // The section.
        let claude = String(localized: "Claude", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "sparkles",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch first.
                context.enabledRow(),
                // The key.
                SettingsRow(
                    id: "anthropicKey", title: String(localized: "Anthropic API key", bundle: .texts), section: claude,
                    keywords: ["claude", "api", "key", "keychain"]
                ) {
                    // The same one as elsewhere.
                    VStack(alignment: .leading, spacing: 6) {
                        // The field.
                        AnthropicKeyRow(secrets: KeychainStore())
                        // Who else uses it.
                        Text(
                            "Screen Text uses the same key. Anthropic bills your account for each question.",
                            bundle: .texts
                        )
                        .font(.caption).foregroundStyle(.secondary)
                    }
                },
                // The model.
                SettingsRow(
                    id: "model", title: String(localized: "Model", bundle: .texts), section: claude,
                    keywords: ["opus", "sonnet", "haiku", "privacy", "retention"]
                ) {
                    // Three to choose from.
                    ChoicePickerRow(
                        settings: settings, key: AskAISettings.model,
                        title: String(localized: "Model", bundle: .texts),
                        detail: String(
                            localized:
                                "The whole chat is sent with each question, and nothing else. It isn't saved on this Mac. Opus 5.6 only works if your organization lets Anthropic keep requests for 30 days.",
                            bundle: .texts),
                        choices: ClaudeModel.allCases.map { SettingChoice($0, $0.label) })
                },
                // How much it thinks.
                SettingsRow(
                    id: "thinksLonger", title: String(localized: "Think longer", bundle: .texts), section: claude,
                    keywords: ["effort", "quality", "speed", "cost"]
                ) {
                    // Its switch.
                    SettingToggleRow(
                        settings: settings, key: AskAISettings.thinksLonger,
                        title: String(localized: "Think longer", bundle: .texts),
                        detail: String(
                            localized: "Better answers to hard questions, but slower and more expensive.",
                            bundle: .texts))
                },
            ])
    }
}
