// Foundation provides requests.
import Foundation
// NotchKit provides the services.
import NotchKit
// The test framework.
import Testing
// os provides the lock.
import os

// The code under test.
@testable import AskAI

/// Answers like the service does, without a network.
private final class FakeClaude: LineStreaming {
    /// What to send back for one request.
    struct Reply: Sendable {
        /// The HTTP status.
        var status = 200
        /// The lines.
        var lines: [String] = []
        /// Whether it stays open after them.
        var staysOpen = false
        /// Whether the connection breaks after them.
        var breaks = false
    }

    /// What's asked and answered.
    private let state = OSAllocatedUnfairLock(initialState: (replies: [Reply](), requests: [URLRequest]()))

    /// Prepares the answers.
    /// - Parameter replies: One for each request.
    init(_ replies: [Reply]) {
        // Kept.
        state.withLock { $0.replies = replies }
    }

    /// The bodies of the requests so far.
    var bodies: [[String: Any]] {
        // As JSON.
        state.withLock { $0.requests }.compactMap { request in
            // Every request has one.
            request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
    }

    /// Gives the next answer.
    /// - Parameter request: The request.
    func lines(for request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, any Error>) {
        // The next one.
        let reply = state.withLock { state in
            // Noted.
            state.requests.append(request)
            // Nothing prepared is no connection.
            return state.replies.isEmpty ? nil : state.replies.removeFirst()
        }
        // No connection.
        guard let reply else { throw URLError(.notConnectedToInternet) }
        // Its lines.
        return (
            reply.status,
            AsyncThrowingStream { continuation in
                // Each.
                for line in reply.lines { continuation.yield(line) }
                // Then as prepared.
                if reply.breaks { continuation.finish(throwing: URLError(.networkConnectionLost)) }
                // The usual end.
                if !reply.staysOpen { continuation.finish() }
            }
        )
    }

    /// The lines of an answer.
    /// - Parameters:
    ///   - pieces: The words.
    ///   - reason: Why it stops.
    static func answer(_ pieces: [String], reason: String = "end_turn") -> [String] {
        // A start and some thinking, which nobody sees.
        var lines = [
            "event: message_start", #"data: {"type":"message_start","message":{"id":"msg_1","content":[]}}"#,
            #"data: {"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hmm"}}"#,
            #"data: {"type": "ping"}"#,
        ]
        // The words.
        for piece in pieces {
            // One by one.
            lines.append(
                #"data: {"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"\#(piece)"}}"#)
        }
        // The end.
        return lines + [
            #"data: {"type":"message_delta","delta":{"stop_reason":"\#(reason)"},"usage":{"output_tokens":5}}"#,
            #"data: {"type":"message_stop"}"#,
        ]
    }
}

/// Chatting with Claude, without a network or a Keychain.
@Suite("Ask AI")
@MainActor
struct AskAITests {
    /// A running feature.
    @MainActor
    private final class Stage {
        /// The services.
        let harness = FeatureHarness(AskAIFeature.id)
        /// The service.
        let claude: FakeClaude
        /// The feature.
        let feature: AskAIFeature
        /// The conversation.
        var model: AskModel { feature.model }

        /// Makes the feature.
        /// - Parameters:
        ///   - replies: What the service answers.
        ///   - hasKey: Whether a key is saved.
        init(_ replies: [FakeClaude.Reply], hasKey: Bool = true) {
            // Prepared.
            claude = FakeClaude(replies)
            // With a key that isn't one.
            feature = AskAIFeature(
                context: harness.context, secrets: MemorySecretStore(hasKey ? [ClaudeAPI.keyAccount: "k"] : [:]),
                network: claude)
        }

        /// Asks and waits for the end of the answer.
        /// - Parameter question: The question.
        func ask(_ question: String) async -> AskTurn? {
            // Typed.
            model.draft = question
            // Return.
            feature.send()
            // Over.
            _ = await harness.eventually { !self.model.isAnswering }
            // The answer.
            return model.turns.last
        }
    }

    /// A question, and another one.
    @Test("Answers arrive in pieces, and the next question carries the conversation")
    func chats() async throws {
        // Two answers.
        let stage = Stage([
            .init(lines: FakeClaude.answer(["Pa", "ris", "."])), .init(lines: FakeClaude.answer(["About 2 million."])),
        ])
        // On.
        try await stage.feature.start()
        // Its tab.
        #expect(stage.harness.tabs.tabs.map(\.id) == [AskAIFeature.tabID])
        // Nothing is sent on its own.
        #expect(stage.claude.bodies.isEmpty)
        // The first one, with spaces around it.
        let first = await stage.ask("  Capital of France? \n")
        // Put together, without the thinking.
        #expect(first?.answer == "Paris." && first?.state == .done && first?.question == "Capital of France?")
        // The field is empty again.
        #expect(stage.model.draft.isEmpty && !stage.model.canSend)
        // The second one.
        #expect(await stage.ask("How many people?")?.answer == "About 2 million.")
        // What was sent.
        let body = try #require(stage.claude.bodies.last)
        // Everything so far, in turn.
        let messages = try #require(body["messages"] as? [[String: String]])
        // Three of them.
        #expect(messages.map { $0["role"] } == ["user", "assistant", "user"])
        // With the words.
        #expect(messages.map { $0["content"] } == ["Capital of France?", "Paris.", "How many people?"])
        // Quick, streamed, and cheaper the second time.
        #expect(body["stream"] as? Bool == true && (body["output_config"] as? [String: String]) == ["effort": "low"])
        // The default model.
        #expect(body["model"] as? String == ClaudeModel.opus.modelID && body["cache_control"] != nil)
        // The other settings.
        stage.harness.settings[AskAISettings.thinksLonger] = true
        // A smaller model.
        stage.harness.settings[AskAISettings.model] = .haiku
        // A new chat.
        stage.feature.clear()
        // No answer is prepared, so there's no connection.
        #expect(await stage.ask("And now?")?.state == .offline)
        // As set, and without the old conversation.
        let last = try #require(stage.claude.bodies.last)
        // Each.
        #expect(
            last["model"] as? String == ClaudeModel.haiku.modelID && (last["messages"] as? [Any])?.count == 1
                && (last["output_config"] as? [String: String]) == ["effort": "high"])
        // Off.
        await stage.feature.stop()
        // Forgotten, with the tab.
        #expect(stage.model.turns.isEmpty && stage.harness.tabs.tabs.isEmpty)
    }

    /// Everything that can go wrong.
    @Test("Problems are said, and declined or failed questions aren't sent again with the next one")
    func problems() async throws {
        // One after the other.
        let stage = Stage([
            // The key.
            .init(status: 401, lines: [#"{"type":"error","error":{"type":"authentication_error","message":"no"}}"#]),
            // The request.
            .init(status: 400, lines: ["{", #""error":{"type":"invalid_request_error","message":"too old"}}"#]),
            // Declined halfway.
            .init(lines: FakeClaude.answer(["Well"], reason: "refusal")),
            // Too busy halfway.
            .init(
                lines: Array(FakeClaude.answer(["So"]).dropLast(2))
                    + [#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#]),
            // The connection breaks.
            .init(lines: Array(FakeClaude.answer(["Hm"]).dropLast(2)), breaks: true),
            // It just ends.
            .init(lines: Array(FakeClaude.answer(["Hm"]).dropLast(2))),
            // Too long.
            .init(lines: FakeClaude.answer(["Long"], reason: "max_tokens")),
            // Too long before the first word.
            .init(lines: FakeClaude.answer([], reason: "max_tokens")),
            // Good again.
            .init(lines: FakeClaude.answer(["Yes"])),
        ])
        // On.
        try await stage.feature.start()
        // In the same order.
        let expected: [(AskTurn.State, String)] = [
            (.failed(.keyRejected), ""), (.failed(.service(400, "too old")), ""), (.failed(.declined), "Well"),
            (.failed(.busy), "So"), (.offline, "Hm"), (.offline, "Hm"), (.tooLong, "Long"), (.failed(.cutOff), ""),
            (.done, "Yes"),
        ]
        // Each.
        for (index, (state, answer)) in expected.enumerated() {
            // Asked.
            let turn = await stage.ask("Question \(index)")
            // As expected; what was there stays.
            #expect(turn?.state == state && turn?.answer == answer, "Question \(index): \(String(describing: turn))")
        }
        // The last request.
        let messages = try #require(stage.claude.bodies.last?["messages"] as? [[String: String]])
        // Only the one with an answer came along.
        #expect(messages.map { $0["content"] } == ["Question 6", "Long", "Question 8"])
        // Off.
        await stage.feature.stop()
    }

    /// Without a key.
    @Test("Without a key nothing is sent")
    func needsKey() async throws {
        // None saved.
        let stage = Stage([.init(lines: FakeClaude.answer(["Yes"]))], hasKey: false)
        // On.
        try await stage.feature.start()
        // Nothing but a note.
        #expect(await stage.ask("Hello")?.state == .failed(.noKey))
        // Nothing sent.
        #expect(stage.claude.bodies.isEmpty && stage.model.hasKey == false)
        // Off.
        await stage.feature.stop()
    }

    /// The stop button.
    @Test("Stopping keeps what's there, and asking again starts over")
    func stops() async throws {
        // One that never ends, then one that does.
        let stage = Stage([
            .init(lines: Array(FakeClaude.answer(["One, "]).dropLast(2)), staysOpen: true),
            .init(lines: FakeClaude.answer(["One, two."])),
        ])
        // On.
        try await stage.feature.start()
        // Asked.
        stage.model.draft = "Count"
        // Sent.
        stage.feature.send()
        // The first word.
        #expect(await stage.harness.eventually { stage.model.turns.last?.answer == "One, " })
        // One at a time.
        stage.model.draft = "More"
        // Not now.
        #expect(!stage.model.canSend && stage.model.takeQuestion() == nil)
        // Enough.
        stage.feature.stopAnswer()
        // Stopped, with what's there.
        #expect(await stage.harness.eventually { stage.model.turns.last?.state == .stopped })
        // The first word.
        #expect(stage.model.turns.last?.answer == "One, ")
        // Once more.
        stage.feature.sendAgain()
        // All of it.
        #expect(await stage.harness.eventually { stage.model.turns.last?.state == .done })
        // In the place of the first try.
        #expect(stage.model.turns.map(\.answer) == ["One, two."] && stage.model.draft == "More")
        // Off.
        await stage.feature.stop()
        // Nothing is left running.
        #expect(stage.harness.context.resources.isEmpty)
    }

    /// Showing an answer.
    @Test("Code is set apart, also while it's being written")
    func parts() {
        // Words, code and words.
        let parts = AnswerText.parts(of: "Try **this**:\n\n```swift\nlet a = 1\n\n  print(a)\n```\nDone.")
        // In order.
        #expect(parts.map(\.text) == ["Try **this**:", "let a = 1\n\n  print(a)", "Done."])
        // The middle one.
        #expect(parts.map(\.isCode) == [false, true, false])
        // Half a block is code already.
        #expect(AnswerText.parts(of: "A\n```\nb").map(\.isCode) == [false, true])
        // Fences inside a longer one stay.
        #expect(AnswerText.parts(of: "````\n```\nx\n```\n````").map(\.text) == ["```\nx\n```"])
        // Nothing.
        #expect(AnswerText.parts(of: " \n").isEmpty)
        // Bold without its stars, with the line breaks.
        #expect(String(AnswerText.styled("**a**\n- b").characters) == "a\n- b")
    }

    /// Links in an answer.
    @Test("Only links to the web can be opened")
    func links() throws {
        // Fine.
        #expect(AnswerText.isAllowed(try #require(URL(string: "https://example.com/a"))))
        // Not these.
        for text in ["file:///etc/hosts", "shortcuts://run?name=x", "javascript:alert(1)", "https:", "tel:1"] {
            // Nowhere.
            #expect(URL(string: text).map(AnswerText.isAllowed) != true, "\(text)")
        }
    }
}
