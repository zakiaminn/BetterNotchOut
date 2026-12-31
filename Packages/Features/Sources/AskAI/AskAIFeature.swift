// AppKit provides the clipboard.
import AppKit
// NotchKit provides the feature protocol.
import NotchKit
// SwiftUI shows the tab.
import SwiftUI

/// A tab to ask Claude something, with the user's own API key. Off by default.
///
/// Nothing is sent before the user presses Return, and then only this conversation. The key stays in the
/// Keychain, and the conversation in memory.
@MainActor
final class AskAIFeature: Feature {
    /// Stable key; also names its on/off setting.
    static let id: FeatureID = "askAI"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings → Features.
    static var displayName: String {
        // What it's for.
        String(localized: "Ask AI", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // What it does.
        String(localized: "A tab for chatting with Claude, using your own Anthropic API key.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "askAI.tab"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The conversation.
    let model: AskModel
    /// The answer that's being written.
    private var work: ResourceLedger.Token?

    /// Stores the context, the Keychain and the network.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real ones.
        self.init(context: context, secrets: KeychainStore(), network: NetworkLines())
    }

    /// Stores the services; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - secrets: The Keychain.
    ///   - network: The network.
    init(context: FeatureContext, secrets: any SecretStore, network: any LineStreaming) {
        // Kept.
        self.context = context
        // Empty.
        model = AskModel(settings: context.settings, secrets: secrets, network: network)
    }

    /// Adds the tab and its command.
    func start() async throws {
        // The conversation.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: Self.displayName, systemImage: "sparkles", order: 66, preferredHeight: 260
            ) { [weak self, model] in
                // With what its buttons do.
                AskTab(
                    model: model, page: Self.settingsPath, send: { self?.send() }, repeatLast: { self?.sendAgain() },
                    stopAnswer: { self?.stopAnswer() }, clear: { self?.clear() }, copy: { self?.copy($0) })
            })
        // From the palette.
        context.addCommands { [weak self] in
            // Just one.
            [
                // Ready to type.
                IslandCommand(
                    id: "askAI.open", title: String(localized: "Ask Claude", bundle: .texts), systemImage: "sparkles",
                    keywords: ["ai", "chat", "claude", "question", "assistant"]
                ) {
                    // With the keyboard.
                    self?.context.openTab(Self.tabID, takesTyping: true)
                }
            ]
        }
    }

    /// Removes everything and forgets the conversation.
    func stop() async {
        // The answer that's being written as well.
        context.resources.releaseAll()
        // Gone.
        work = nil
        // Forgotten.
        model.clear()
        // What was typed as well.
        model.draft = ""
    }

    /// Asks what's in the field.
    func send() {
        // If there's something.
        model.takeQuestion().map(answer)
    }

    /// Asks the last question again.
    func sendAgain() {
        // If there is one.
        model.takeLastAgain().map(answer)
    }

    /// Gets an answer.
    /// - Parameter id: The turn.
    private func answer(_ id: AskTurn.ID) {
        // Ends with the feature.
        work = context.resources.task { [model] in await model.answer(id) }
    }

    /// Stops the answer; what's there stays.
    func stopAnswer() {
        // If one is being written.
        work.map(context.resources.release)
        // Gone.
        work = nil
    }

    /// Starts over.
    func clear() {
        // Nobody waits for it any more.
        stopAnswer()
        // Empty.
        model.clear()
    }

    /// Copies an answer or a piece of code.
    /// - Parameter text: The text.
    private func copy(_ text: String) {
        // In place of what was there.
        NSPasteboard.general.clearContents()
        // As text.
        NSPasteboard.general.setString(text, forType: .string)
    }
}
