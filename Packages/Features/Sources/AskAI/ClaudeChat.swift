// Foundation provides JSON and requests.
import Foundation
// NotchKit provides what every request to Claude has in common.
import NotchKit

/// One question and its answer.
struct AskTurn: Identifiable, Equatable, Sendable {
    /// How the answer is coming along.
    enum State: Equatable, Sendable {
        /// Being written.
        case answering
        /// All there.
        case done
        /// The user stopped it.
        case stopped
        /// Cut off because it got too long.
        case tooLong
        /// It didn't work, for this reason.
        case failed(ClaudeError)
        /// The connection failed.
        case offline
    }

    /// Unique per question.
    let id = UUID()
    /// What the user asked.
    let question: String
    /// What Claude has answered so far.
    var answer = ""
    /// How it's coming along.
    var state = State.answering

    /// Whether Claude is told about it with the next question. A declined or failed one would only be in the way.
    var isRemembered: Bool {
        // By state.
        switch state {
        // With whatever is there.
        case .done, .stopped, .tooLong: !answer.isEmpty
        // Not these.
        case .answering, .failed, .offline: false
        }
    }
}

/// Writes requests for a conversation and reads the stream that comes back.
enum ClaudeChat {
    /// How many earlier questions are sent along.
    static let memory = 30
    /// The most the answer may take, thinking included.
    static let maxTokens = 32000
    /// The instructions sent with every question.
    static let instructions =
        "You're answering in a small panel at the top of someone's Mac screen. Be brief: lead with the answer, and go into detail only when asked. Use plain text with light Markdown (bold, inline code, links, short lists, fenced code blocks); no headings and no tables. You can't see the screen, open files or search the web, so say so when a question needs that. Answer in the language of the question."

    /// The request for the next answer.
    /// - Parameters:
    ///   - question: The question.
    ///   - earlier: The conversation so far.
    ///   - model: Which Claude.
    ///   - thinksLonger: Whether it takes its time.
    ///   - key: The person's API key.
    static func request(
        question: String, earlier: [AskTurn], model: ClaudeModel, thinksLonger: Bool, key: String
    ) throws -> URLRequest {
        // Question, answer, question, answer… Only words: what Claude thought stays out.
        var messages = earlier.filter(\.isRemembered).suffix(memory).flatMap { turn in
            // Both sides.
            [["role": "user", "content": turn.question], ["role": "assistant", "content": turn.answer]]
        }
        // The new one.
        messages.append(["role": "user", "content": question])
        // The same for every feature from here.
        return try ClaudeAPI.request(
            model: model, key: key,
            body: [
                "max_tokens": maxTokens, "system": instructions, "messages": messages, "stream": true,
                // Quick, unless the user wants it thorough.
                "output_config": ["effort": thinksLonger ? "high" : "low"],
                // What was said before costs less to send again.
                "cache_control": ["type": "ephemeral"],
            ])
    }

    /// What one line of the stream means.
    enum Event: Equatable, Sendable {
        /// More of the answer.
        case text(String)
        /// Why it stopped.
        case stop(String)
        /// It's complete.
        case end
        /// Something went wrong on the way.
        case failure(ClaudeError)
    }

    /// Reads one line of the stream.
    /// - Parameter line: The line.
    /// - Returns: Nil for everything there's nothing to do about, like thinking, pings and events yet to be invented.
    static func event(in line: String) -> Event? {
        // Only the data; its name is in there as well.
        guard line.hasPrefix("data:") else { return nil }
        // As JSON.
        guard let event = try? JSONDecoder().decode(Line.self, from: Data(line.dropFirst(5).utf8)) else { return nil }
        // By kind.
        switch event.type {
        // Words, if it's words. When another model takes over in the middle, it goes on from here.
        case "content_block_delta": return event.delta?.type == "text_delta" ? event.delta?.text.map(Event.text) : nil
        // The reason to stop.
        case "message_delta": return event.delta?.stopReason.map(Event.stop)
        // The end.
        case "message_stop": return .end
        // Too much going on, or something else.
        case "error":
            // In the service's words.
            return .failure(
                event.error?.type == "overloaded_error" || event.error?.type == "rate_limit_error"
                    ? .busy : .service(500, event.error?.message ?? ""))
        // The rest.
        default: return nil
        }
    }

    /// The parts of an event that matter here.
    private struct Line: Decodable {
        /// What changed.
        struct Delta: Decodable {
            /// The kind of change.
            let type: String?
            /// More words.
            let text: String?
            /// Why it stopped.
            let stopReason: String?

            /// The names in JSON.
            enum CodingKeys: String, CodingKey {
                /// The same.
                case type
                /// The same.
                case text
                /// With an underscore.
                case stopReason = "stop_reason"
            }
        }
        /// What went wrong.
        struct Failure: Decodable {
            /// The kind of error.
            let type: String?
            /// In words.
            let message: String?
        }
        /// The kind of event.
        let type: String
        /// What changed.
        let delta: Delta?
        /// What went wrong.
        let error: Failure?
    }
}

/// Sends a request and gives back the answer line by line, while it's being written.
protocol LineStreaming: Sendable {
    /// Sends a request.
    /// - Parameter request: The request.
    /// - Returns: The HTTP status and the lines.
    func lines(for request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, any Error>)
}

/// The network.
struct NetworkLines: LineStreaming {
    /// Sends a request.
    /// - Parameter request: The request.
    func lines(for request: URLRequest) async throws -> (status: Int, lines: AsyncThrowingStream<String, any Error>) {
        // Patient, and without anything kept on disk.
        let (bytes, response) = try await PatientFetcher.session.bytes(for: request)
        // Always HTTP.
        guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
        // Line by line.
        let lines = AsyncThrowingStream<String, any Error> { continuation in
            // Beside the reader.
            let task = Task {
                // Until it ends.
                do {
                    // Each.
                    for try await line in bytes.lines { continuation.yield(line) }
                    // The end.
                    continuation.finish()
                } catch {
                    // The connection broke.
                    continuation.finish(throwing: error)
                }
            }
            // Nobody reads any more: the service can stop writing, and stop charging.
            continuation.onTermination = { _ in
                // The task, and with it the connection.
                task.cancel()
                // At once.
                bytes.task.cancel()
            }
        }
        // Both.
        return (http.statusCode, lines)
    }
}
