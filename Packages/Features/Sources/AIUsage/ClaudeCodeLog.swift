// Foundation provides JSON.
import Foundation

/// Claude Code's logs: one JSON object per line in `~/.claude/projects/<folder>/<session>.jsonl`, and the
/// ones of its helpers in a folder below.
struct ClaudeCodeLog: UsageLog {
    /// Claude Code.
    let tool = AgentTool.claudeCode
    /// What a line with token counts contains.
    static let usageWord = Array(#""usage":{"#.utf8)
    /// What an answer's line contains.
    static let answerWord = Array(#""type":"assistant""#.utf8)

    /// A line of the log; only what's needed.
    struct Line: Decodable {
        /// "assistant" and others.
        var type: String?
        /// When.
        var timestamp: String?
        /// The folder it worked in.
        var cwd: String?
        /// The request.
        var requestId: String?
        /// Why it failed: "rate_limit" and others.
        var error: String?
        /// Which limit was hit.
        var quotaLimits: Quota?
        /// The answer.
        var message: Message?
    }

    /// An answer.
    struct Message: Decodable {
        /// Which one.
        var id: String?
        /// Which model.
        var model: String?
        /// The tokens.
        var usage: Usage?
    }

    /// The tokens of an answer.
    struct Usage: Decodable {
        /// Read for the first time.
        var inputTokens: Int?
        /// Written.
        var outputTokens: Int?
        /// Put in the cache.
        var cacheCreationInputTokens: Int?
        /// Read from the cache.
        var cacheReadInputTokens: Int?
        /// For how long it was put in the cache.
        var cacheCreation: Cache?
        /// "standard" or "fast".
        var speed: String?

        /// The JSON names; spelled out, since converting every name of every line takes time.
        enum CodingKeys: String, CodingKey {
            /// Read for the first time.
            case inputTokens = "input_tokens"
            /// Written.
            case outputTokens = "output_tokens"
            /// Put in the cache.
            case cacheCreationInputTokens = "cache_creation_input_tokens"
            /// Read from the cache.
            case cacheReadInputTokens = "cache_read_input_tokens"
            /// For how long.
            case cacheCreation = "cache_creation"
            /// How fast.
            case speed
        }

        /// The two kinds of cache.
        struct Cache: Decodable {
            /// For an hour.
            var ephemeral1hInputTokens: Int?

            /// The JSON name.
            enum CodingKeys: String, CodingKey {
                /// For an hour.
                case ephemeral1hInputTokens = "ephemeral_1h_input_tokens"
            }
        }

        /// As we count them.
        var tokens: TokenCounts {
            // For an hour.
            let long = cacheCreation?.ephemeral1hInputTokens ?? 0
            // Kind by kind.
            return TokenCounts(
                input: inputTokens ?? 0, output: outputTokens ?? 0, cacheRead: cacheReadInputTokens ?? 0,
                cacheWrite: (cacheCreationInputTokens ?? 0) - long, cacheWriteLong: long)
        }
    }

    /// A limit that was hit.
    struct Quota: Decodable {
        /// "rejected" when it's used up.
        var status: String?
        /// When it starts again, in seconds since 1970.
        var resetsAt: Double?
        /// "five_hour", "seven_day" and others.
        var rateLimitType: String?

        /// The window in minutes.
        var minutes: Int {
            // By its name.
            switch rateLimitType ?? "" {
            // Five hours.
            case "five_hour": 300
            // A week, for one model or all.
            case let name where name.hasPrefix("seven_day"): 10_080
            // Not said.
            default: 0
            }
        }
    }

    /// One folder.
    func folders(in home: URL) -> [URL] {
        // Everything is below it.
        [home.appendingPathComponent(".claude/projects")]
    }

    /// Every JSON-lines file in it.
    func owns(_ path: String) -> Bool {
        // By its ending.
        path.hasSuffix(".jsonl") && path.contains("/.claude/projects/")
    }

    /// Reads the new lines.
    func read(_ file: URL, state: inout LogState, findings: inout LogFindings) {
        // A new file in an old one's place: from the start. What's counted stays, and isn't counted again.
        if state.size < state.offset { state.offset = 0 }
        // One for all lines.
        let decoder = JSONDecoder()
        // The lines with token counts.
        let end = LogLines.read(file, from: state.offset, containing: [Self.usageWord]) { bytes in
            // Answers only, and only whole ones.
            if LogLines.contains(bytes, Self.answerWord),
                let line = LogLines.decode(Line.self, from: bytes, with: decoder)
            {
                // Counted.
                Self.count(line, state: &state, findings: &findings)
            }
            // The next one.
            return true
        }
        // Here next time.
        if let end { state.offset = end }
    }

    /// Counts one line.
    /// - Parameters:
    ///   - line: The line.
    ///   - state: What's known about the log.
    ///   - findings: What reading brings to light.
    private static func count(_ line: Line, state: inout LogState, findings: inout LogFindings) {
        // An answer with a time.
        guard line.type == "assistant", let time = line.timestamp.flatMap(LogTime.date) else { return }
        // A limit was hit.
        if line.error == "rate_limit", let quota = line.quotaLimits, quota.status == "rejected" {
            // Used up until then.
            findings.note(
                LimitReading(
                    tool: .claudeCode, minutes: quota.minutes, used: 1,
                    resets: quota.resetsAt.map(Date.init(timeIntervalSince1970:)), seen: time))
        }
        // Tokens of a real answer.
        guard let answer = answer(in: line) else { return }
        // The session's first folder names the project.
        if state.project == nil { state.project = line.cwd.map(UsageLogs.project(of:)) }
        // Where.
        let slot = UsageSlot(time: time, tool: .claudeCode, project: state.project ?? "", model: answer.model)
        // Counted once.
        state.count(answer.id, answer.tokens, in: slot, seen: &findings.seen)
    }

    /// The tokens a line is about.
    /// - Parameter line: The line.
    /// - Returns: Which answer they belong to (each part of one is a line of its own), the model with what
    ///   changes its price, and the tokens.
    static func answer(in line: Line) -> (id: UInt64, model: String, tokens: TokenCounts)? {
        // The program's own messages say "<synthetic>".
        guard line.type == "assistant", let message = line.message, let usage = message.usage,
            let model = message.model, !model.hasPrefix("<")
        else { return nil }
        // The tokens.
        let tokens = usage.tokens
        // Which answer.
        let id = LogLines.fingerprint((message.id ?? line.timestamp ?? "") + "|" + (line.requestId ?? ""))
        // Together.
        return (id, ModelPrices.marked(model, prompt: tokens.prompt, isFast: usage.speed == "fast"), tokens)
    }
}
