// Foundation provides JSON.
import Foundation

/// Codex's logs: one JSON object per line in `~/.codex/sessions/<year>/<month>/<day>/rollout-….jsonl`, and
/// in `archived_sessions` once the user puts a session away. Compressed ones are old and left out.
struct CodexLog: UsageLog {
    /// Codex.
    let tool = AgentTool.codex
    /// What the lines that matter contain: the token counts, the model and the folder.
    private static let words = [#""token_count""#, #""turn_context""#, #""session_meta""#].map { Array($0.utf8) }

    /// A line of the log; only what's needed.
    struct Line: Decodable {
        /// When.
        var timestamp: String?
        /// "session_meta", "turn_context", "event_msg" and others.
        var type: String?
        /// What it says.
        var payload: Payload?
    }

    /// What a line says.
    struct Payload: Decodable {
        /// "token_count" and others.
        var type: String?
        /// The folder.
        var cwd: String?
        /// The model.
        var model: String?
        /// The tokens.
        var info: Info?
        /// The limits.
        var rateLimits: Limits?
    }

    /// The tokens so far.
    struct Info: Decodable {
        /// Of the whole session.
        var totalTokenUsage: Usage?
        /// Of the last request.
        var lastTokenUsage: Usage?
    }

    /// Token counts.
    struct Usage: Decodable {
        /// Read, from the cache or not.
        var inputTokens: Int?
        /// Read from the cache.
        var cachedInputTokens: Int?
        /// Written, thinking included.
        var outputTokens: Int?
        /// Everything.
        var totalTokens: Int?

        /// As we count them.
        var tokens: TokenCounts {
            // From the cache.
            let cached = min(cachedInputTokens ?? 0, inputTokens ?? 0)
            // The cache is part of the input here.
            return TokenCounts(
                input: (inputTokens ?? 0) - cached, output: outputTokens ?? 0, cacheRead: cached)
        }

        /// All the numbers, to recognize a line that's copied into another log.
        var text: String {
            // One after the other.
            [inputTokens, cachedInputTokens, outputTokens, totalTokens].map { "\($0 ?? 0)" }.joined(separator: ",")
        }
    }

    /// The limits of the account.
    struct Limits: Decodable {
        /// The short one, usually five hours.
        var primary: Window?
        /// The long one, usually a week.
        var secondary: Window?
    }

    /// One limit.
    struct Window: Decodable {
        /// How much is used.
        var usedPercent: Double?
        /// How long it is.
        var windowMinutes: Int?
        /// When it starts again, in seconds since 1970.
        var resetsAt: Double?
    }

    /// Two folders.
    func folders(in home: URL) -> [URL] {
        // Current and put away.
        [home.appendingPathComponent(".codex/sessions"), home.appendingPathComponent(".codex/archived_sessions")]
    }

    /// The sessions in them.
    func owns(_ path: String) -> Bool {
        // By name.
        path.hasSuffix(".jsonl") && (path as NSString).lastPathComponent.hasPrefix("rollout-")
            && path.contains("/.codex/")
    }

    /// The file's name: it has the session's ID and stays when the session is put away.
    func name(of file: URL) -> String {
        // Without the folder.
        file.lastPathComponent
    }

    /// Reads the new lines.
    func read(_ file: URL, state: inout LogState, findings: inout LogFindings) {
        // A new file in an old one's place: from the start. What's counted stays, and isn't counted again.
        if state.size < state.offset { state.offset = 0 }
        // One for all lines.
        let decoder = Self.decoder()
        // The lines that matter.
        let end = LogLines.read(file, from: state.offset, containing: Self.words) { bytes in
            // Whole ones.
            if let line = LogLines.decode(Line.self, from: bytes, with: decoder), let payload = line.payload {
                // Noted.
                Self.note(line, payload, state: &state, findings: &findings)
            }
            // The next one.
            return true
        }
        // Here next time.
        if let end { state.offset = end }
    }

    /// Takes in one line.
    /// - Parameters:
    ///   - line: The line.
    ///   - payload: What it says.
    ///   - state: What's known about the log.
    ///   - findings: What reading brings to light.
    private static func note(_ line: Line, _ payload: Payload, state: inout LogState, findings: inout LogFindings) {
        // The first folder names the project.
        if state.project == nil { state.project = payload.cwd.map(UsageLogs.project(of:)) }
        // The model from here on.
        if line.type == "turn_context", let model = payload.model { state.model = model }
        // Token counts have a time.
        guard payload.type == "token_count", let time = line.timestamp.flatMap(LogTime.date) else { return }
        // Both limits.
        for window in [payload.rateLimits?.primary, payload.rateLimits?.secondary].compactMap({ $0 }) {
            // With a number.
            guard let percent = window.usedPercent else { continue }
            // Noted.
            findings.note(
                LimitReading(
                    tool: .codex, minutes: window.windowMinutes ?? 0, used: percent / 100,
                    resets: window.resetsAt.map(Date.init(timeIntervalSince1970:)), seen: time))
        }
        // The last request's tokens.
        guard let last = payload.info?.lastTokenUsage else { return }
        // Where.
        let slot = UsageSlot(time: time, tool: .codex, project: state.project ?? "", model: state.model ?? unnamed)
        // Counted once.
        state.count(id(of: payload), last.tokens, in: slot, seen: &findings.seen)
    }

    /// The model of a session that doesn't name one.
    static let unnamed = "gpt-5-codex"

    /// Which request a token count belongs to.
    ///
    /// The same line comes again when only the limits changed, and in the log of a session that goes on from
    /// this one. The session's total tells requests apart.
    /// - Parameter payload: The token count.
    static func id(of payload: Payload) -> UInt64 {
        // Both sets of numbers.
        LogLines.fingerprint(
            "codex|" + (payload.info?.lastTokenUsage?.text ?? "") + "|" + (payload.info?.totalTokenUsage?.text ?? ""))
    }

    /// Reads JSON the way Codex writes it.
    static func decoder() -> JSONDecoder {
        // One for all lines.
        let decoder = JSONDecoder()
        // Codex writes "input_tokens".
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // Ready.
        return decoder
    }
}
