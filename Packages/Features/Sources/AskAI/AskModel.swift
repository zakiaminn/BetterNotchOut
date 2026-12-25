// Foundation provides text and errors.
import Foundation
// NotchKit provides settings and the Keychain.
import NotchKit
// Observation updates the tab.
import Observation

/// The feature's settings.
enum AskAISettings {
    /// Which Claude answers.
    static let model = SettingKey<ClaudeModel>("feature.askAI.model", default: .opus)
    /// Whether it takes its time.
    static let thinksLonger = SettingKey<Bool>("feature.askAI.thinksLonger", default: false)
}

/// The conversation. It's in memory only, and gone when the app quits or the feature is switched off.
@MainActor
@Observable
final class AskModel {
    /// The questions and answers, oldest first.
    private(set) var turns: [AskTurn] = []
    /// What the user is typing.
    var draft = ""
    /// Whether an API key is saved; nil until someone looked.
    private(set) var hasKey: Bool?

    /// The settings.
    @ObservationIgnored private let settings: SettingsStore
    /// The Keychain.
    @ObservationIgnored private let secrets: any SecretStore
    /// The network.
    @ObservationIgnored private let network: any LineStreaming
    /// How often the answer on screen grows, at most.
    @ObservationIgnored private let pace: Duration

    /// Creates an empty conversation.
    /// - Parameters:
    ///   - settings: The settings.
    ///   - secrets: The Keychain.
    ///   - network: The network.
    ///   - pace: How often the answer on screen grows, at most.
    init(
        settings: SettingsStore, secrets: any SecretStore, network: any LineStreaming,
        pace: Duration = .milliseconds(80)
    ) {
        // Kept.
        self.settings = settings
        // Kept.
        self.secrets = secrets
        // Kept.
        self.network = network
        // Kept.
        self.pace = pace
    }

    /// Whether an answer is being written.
    var isAnswering: Bool {
        // Always the last one.
        turns.last?.state == .answering
    }

    /// The question as it would be sent.
    private var question: String {
        // Without stray spaces.
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Whether there's something to send.
    var canSend: Bool {
        // One at a time.
        !question.isEmpty && !isAnswering
    }

    /// Looks whether a key is saved. Not on the main thread: the tab is just opening, and the first answer from the
    /// keeper takes a few frames.
    func checkKey() async {
        // For the background.
        let secrets = secrets
        // Only whether.
        hasKey = await Task.detached { secrets.secret(for: ClaudeAPI.keyAccount)?.isEmpty == false }.value
    }

    /// Takes the question out of the field and puts it in the conversation.
    /// - Returns: The turn to answer; nil if there's nothing to ask.
    func takeQuestion() -> AskTurn.ID? {
        // Something, and nothing under way.
        guard canSend else { return nil }
        // At the end.
        turns.append(AskTurn(question: question))
        // Empty for the next one.
        draft = ""
        // This one.
        return turns.last?.id
    }

    /// Asks the last question again after it failed.
    /// - Returns: The turn to answer; nil if there's nothing to repeat.
    func takeLastAgain() -> AskTurn.ID? {
        // The last one, if it's over.
        guard let last = turns.last, last.state != .answering else { return nil }
        // Out.
        turns.removeLast()
        // And in again, empty.
        turns.append(AskTurn(question: last.question))
        // This one.
        return turns.last?.id
    }

    /// Gets the answer to a turn.
    /// - Parameter id: The turn.
    func answer(_ id: AskTurn.ID) async {
        // It may be gone already.
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        // Everything that needs the network.
        do {
            // The key, read for each question and never kept.
            guard let key = secrets.secret(for: ClaudeAPI.keyAccount), !key.isEmpty else {
                // For the tab.
                hasKey = false
                // Said.
                throw ClaudeError.noKey
            }
            // There is one.
            hasKey = true
            // The question with what came before.
            let request = try ClaudeChat.request(
                question: turns[index].question, earlier: Array(turns[..<index]), model: settings[AskAISettings.model],
                thinksLonger: settings[AskAISettings.thinksLonger], key: key)
            // The answer, as it's written.
            let state = try await read(request, into: id)
            // Over.
            finish(id, state)
        } catch let error as ClaudeError {
            // In words.
            finish(id, .failed(error))
        } catch {
            // Stopped by the user, or no connection.
            finish(id, Task.isCancelled || error is CancellationError ? .stopped : .offline)
        }
    }

    /// Reads an answer to its end.
    /// - Parameters:
    ///   - request: The request.
    ///   - id: The turn it's for.
    /// - Returns: How it ended.
    private func read(_ request: URLRequest, into id: AskTurn.ID) async throws -> AskTurn.State {
        // Sent.
        let (status, lines) = try await network.lines(for: request)
        // Not what we asked for.
        guard (200..<300).contains(status) else {
            // What it says.
            var body = ""
            // Not endlessly.
            for try await line in lines where body.utf8.count < 20_000 { body += line }
            // In our words.
            throw ClaudeAPI.error(status: status, data: Data(body.utf8))
        }
        // What isn't on screen yet.
        var waiting = ""
        // When the screen last changed.
        var shown = ContinuousClock.now - pace
        // Why it stopped.
        var reason: String?
        // Whether the end came.
        var isComplete = false
        // Line by line.
        for try await line in lines {
            // Each kind.
            switch ClaudeChat.event(in: line) {
            // Words.
            case .text(let more):
                // Collected.
                waiting += more
                // Drawing every few letters would be a waste.
                guard ContinuousClock.now - shown >= pace else { continue }
                // On screen.
                append(waiting, to: id)
                // Nothing waits.
                waiting = ""
                // Now.
                shown = .now
            // The reason.
            case .stop(let why): reason = why
            // The end.
            case .end: isComplete = true
            // An error on the way; what's there stays there.
            case .failure(let error):
                // The last words.
                append(waiting, to: id)
                // Said below it.
                throw error
            // Nothing for us.
            case nil: continue
            }
        }
        // The last words.
        append(waiting, to: id)
        // The user stopped it, which ends the stream without an error.
        try Task.checkCancellation()
        // The connection just ended.
        guard isComplete || reason != nil else { return .offline }
        // By reason.
        switch reason {
        // Not even another model wanted to.
        case "refusal": throw ClaudeError.declined
        // Out of room.
        case "max_tokens", "model_context_window_exceeded":
            // Nothing at all, or a part.
            if isEmpty(id) { throw ClaudeError.cutOff }
            // A part.
            return .tooLong
        // The usual end.
        default:
            // Without a word is odd.
            if isEmpty(id) { throw ClaudeError.unreadable }
            // All there.
            return .done
        }
    }

    /// Whether a turn has no answer yet.
    /// - Parameter id: The turn.
    private func isEmpty(_ id: AskTurn.ID) -> Bool {
        // Only space counts as nothing.
        turns.first { $0.id == id }?.answer.allSatisfy(\.isWhitespace) ?? true
    }

    /// Adds words to an answer.
    /// - Parameters:
    ///   - text: The words.
    ///   - id: The turn.
    private func append(_ text: String, to id: AskTurn.ID) {
        // If it's still there.
        guard !text.isEmpty, let index = turns.firstIndex(where: { $0.id == id }) else { return }
        // At the end.
        turns[index].answer += text
    }

    /// Notes how a turn ended.
    /// - Parameters:
    ///   - id: The turn.
    ///   - state: How.
    private func finish(_ id: AskTurn.ID, _ state: AskTurn.State) {
        // If it's still there.
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        // Over.
        turns[index].state = state
    }

    /// Starts over.
    func clear() {
        // All of it.
        turns = []
    }
}
