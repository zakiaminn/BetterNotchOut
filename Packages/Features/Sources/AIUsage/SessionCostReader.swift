// Foundation provides files and dates.
import Foundation

/// What a session with an agent cost, in dollars at the public API prices.
public struct SessionCost: Equatable, Sendable {
    /// Since the user's last message.
    public var reply: Double
    /// Altogether.
    public var total: Double

    /// Describes a cost.
    /// - Parameters:
    ///   - reply: Since the user's last message.
    ///   - total: Altogether.
    public init(reply: Double, total: Double) {
        // Kept.
        self.reply = reply
        // Kept.
        self.total = total
    }
}

/// Works out what one session cost, from its log. Goes on where it stopped when it's asked again.
public actor SessionCostReader {
    /// What's known about a session.
    private struct Session {
        /// One answer.
        struct Answer {
            /// When.
            var time: Date
            /// The model.
            var model: String
            /// The tokens.
            var tokens: TokenCounts
        }

        /// How far each of its files is read.
        var offsets: [String: UInt64] = [:]
        /// Every answer.
        var answers: [UInt64: Answer] = [:]
        /// When the user wrote last.
        var asked: Date?
        /// The model in use, for logs that say it only when it changes.
        var model: String?
        /// When it was asked for last, to forget old sessions.
        var used = Date.distantPast
    }

    /// How many sessions are remembered.
    private static let remembered = 12

    /// The sessions, by the path of their log.
    private var sessions: [String: Session] = [:]

    /// Creates a reader that knows nothing yet.
    public init() {}

    /// The cost of a session.
    /// - Parameters:
    ///   - transcript: The session's log.
    ///   - tool: Whose log it is; only Claude Code's and Codex's are known.
    /// - Returns: The cost, or nil if there's nothing in the log or no price is known.
    public func cost(of transcript: URL, tool: AgentTool) -> SessionCost? {
        // What's known.
        var session = sessions[transcript.path] ?? Session()
        // By agent.
        switch tool {
        // With its helpers' logs.
        case .claudeCode:
            // Its own.
            Self.readClaude(transcript, isHelper: false, into: &session)
            // The helpers' are in a folder named after it.
            let folder = transcript.deletingPathExtension().appendingPathComponent("subagents")
            // Each one.
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
            where name.hasSuffix(".jsonl") {
                // Read, too.
                Self.readClaude(folder.appendingPathComponent(name), isHelper: true, into: &session)
            }
        // One file.
        case .codex: Self.readCodex(transcript, into: &session)
        // Not known.
        default: return nil
        }
        // Used now.
        session.used = Date()
        // Remembered.
        sessions[transcript.path] = session
        // Not too many.
        if sessions.count > Self.remembered, let oldest = sessions.min(by: { $0.value.used < $1.value.used }) {
            // The one that wasn't asked for the longest.
            sessions[oldest.key] = nil
        }
        // Added up.
        return Self.sum(session)
    }

    /// Adds up a session.
    /// - Parameter session: The session.
    private static func sum(_ session: Session) -> SessionCost? {
        // Nothing yet.
        var cost = SessionCost(reply: 0, total: 0)
        // Whether any price is known.
        var isKnown = false
        // Each answer.
        for answer in session.answers.values {
            // What it cost.
            guard let price = ModelPrices.cost(of: answer.tokens, model: answer.model, at: answer.time) else {
                continue
            }
            // Known.
            isKnown = true
            // Of all.
            cost.total += price
            // Of this reply.
            if let asked = session.asked, answer.time >= asked { cost.reply += price }
        }
        // Without a message everything is one reply.
        if session.asked == nil { cost.reply = cost.total }
        // Or nothing to say.
        return isKnown ? cost : nil
    }

    /// Reads the new lines of a log of Claude Code's.
    /// - Parameters:
    ///   - file: The log.
    ///   - isHelper: Whether it's a helper's; what's asked there isn't asked by the user.
    ///   - session: The session.
    private static func readClaude(_ file: URL, isHelper: Bool, into session: inout Session) {
        /// A message from the user, or a tool's result, which looks almost the same.
        struct Prompt: Decodable {
            /// What it holds.
            var content: Content
        }
        /// Its line.
        struct PromptLine: Decodable {
            /// "user".
            var type: String?
            /// When.
            var timestamp: String?
            /// Whether the program wrote it itself.
            var isMeta: Bool?
            /// The message.
            var message: Prompt?
        }
        /// Text, or parts.
        struct Content: Decodable {
            /// Whether a person wrote it.
            var isPersonal: Bool

            /// A part.
            struct Part: Decodable {
                /// "text", "image" or "tool_result".
                var type: String?
            }

            /// Reads either.
            /// - Parameter decoder: The JSON.
            init(from decoder: any Decoder) throws {
                // One value.
                let container = try decoder.singleValueContainer()
                // Parts: none of them a tool's result. Plain text is always a person's.
                isPersonal = (try? container.decode([Part].self))?.allSatisfy { $0.type != "tool_result" } ?? true
            }
        }
        // One for all lines.
        let decoder = JSONDecoder()
        // What a message's line contains.
        let userWord = Array(#""type":"user""#.utf8)
        // Only the main log has the user's messages.
        let words = isHelper ? [ClaudeCodeLog.usageWord] : [ClaudeCodeLog.usageWord, userWord]
        // Read.
        let end = LogLines.read(file, from: session.offsets[file.path] ?? 0, containing: words) { bytes in
            // An answer.
            if LogLines.contains(bytes, ClaudeCodeLog.answerWord) {
                // Whole, with a time.
                if let line = LogLines.decode(ClaudeCodeLog.Line.self, from: bytes, with: decoder),
                    let answer = ClaudeCodeLog.answer(in: line), let time = line.timestamp.flatMap(LogTime.date)
                {
                    // Each answer counts once, with its largest numbers and its first time.
                    let known = session.answers[answer.id]
                    // Kept.
                    session.answers[answer.id] = Session.Answer(
                        time: known?.time ?? time, model: answer.model,
                        tokens: known?.tokens.larger(answer.tokens) ?? answer.tokens)
                }
            } else if !isHelper, let line = LogLines.decode(PromptLine.self, from: bytes, with: decoder),
                line.type == "user", line.isMeta != true, line.message?.content.isPersonal == true
            {
                // The next reply starts here.
                session.asked = line.timestamp.flatMap(LogTime.date) ?? session.asked
            }
            // The next one.
            return true
        }
        // Here next time.
        if let end { session.offsets[file.path] = end }
    }

    /// Reads the new lines of a log of Codex's.
    /// - Parameters:
    ///   - file: The log.
    ///   - session: The session.
    private static func readCodex(_ file: URL, into session: inout Session) {
        // One for all lines.
        let decoder = CodexLog.decoder()
        // Token counts, the model and the user's messages.
        let words = [#""token_count""#, #""turn_context""#, #""user_message""#].map { Array($0.utf8) }
        // Read.
        let end = LogLines.read(file, from: session.offsets[file.path] ?? 0, containing: words) { bytes in
            // Whole ones.
            guard let line = LogLines.decode(CodexLog.Line.self, from: bytes, with: decoder), let payload = line.payload
            else { return true }
            // The model from here on.
            if line.type == "turn_context", let model = payload.model { session.model = model }
            // When.
            guard let time = line.timestamp.flatMap(LogTime.date) else { return true }
            // The next reply starts here.
            if payload.type == "user_message" { session.asked = time }
            // A request.
            if payload.type == "token_count", let last = payload.info?.lastTokenUsage {
                // Which one.
                let id = CodexLog.id(of: payload)
                // Counted once.
                if session.answers[id] == nil {
                    // Kept.
                    session.answers[id] = Session.Answer(
                        time: time, model: session.model ?? CodexLog.unnamed, tokens: last.tokens)
                }
            }
            // The next one.
            return true
        }
        // Here next time.
        if let end { session.offsets[file.path] = end }
    }
}
