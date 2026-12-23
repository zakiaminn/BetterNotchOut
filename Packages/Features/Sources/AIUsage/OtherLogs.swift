// Foundation provides JSON.
import Foundation

/// Gemini CLI's logs: one file per chat in `~/.gemini/tmp/<project>/chats`, as one JSON object or as lines
/// that add messages or put a new list in their place.
struct GeminiLog: UsageLog {
    /// Gemini CLI.
    let tool = AgentTool.gemini
    /// Files that are larger than any chat are left alone.
    private static let largest = 64 * 1024 * 1024

    /// A chat, a message or a change to the chat; only what's needed.
    private struct Record: Decodable {
        /// Which message.
        var id: String?
        /// When.
        var timestamp: String?
        /// The model.
        var model: String?
        /// The tokens.
        var tokens: Tokens?
        /// The messages, in a whole chat.
        var messages: [Record]?
        /// What changes in the chat.
        var set: Change?

        /// The JSON names.
        enum CodingKeys: String, CodingKey {
            /// These are called the same.
            case id, timestamp, model, tokens, messages
            /// A change.
            case set = "$set"
        }
    }

    /// A change to the chat.
    private struct Change: Decodable {
        /// All messages again.
        var messages: [Record]?
    }

    /// Token counts.
    private struct Tokens: Decodable {
        /// Read, from the cache or not.
        var input: Double?
        /// Written.
        var output: Double?
        /// Read from the cache.
        var cached: Double?
        /// Thinking.
        var thoughts: Double?
        /// Read by tools.
        var tool: Double?

        /// As we count them.
        var counts: TokenCounts {
            // A number that fits.
            func whole(_ value: Double?) -> Int {
                // Odd ones count as nothing.
                value.flatMap { Int(exactly: $0.rounded()) } ?? 0
            }
            // The cache is part of the input here; thinking costs what writing costs.
            let cached = min(whole(cached), whole(input))
            // Kind by kind.
            return TokenCounts(
                input: whole(input) - cached + whole(tool), output: whole(output) + whole(thoughts), cacheRead: cached)
        }
    }

    /// One folder.
    func folders(in home: URL) -> [URL] {
        // Every project is below it.
        [home.appendingPathComponent(".gemini/tmp")]
    }

    /// The chats in it.
    func owns(_ path: String) -> Bool {
        // JSON, in a folder called "chats".
        path.contains("/.gemini/tmp/") && path.contains("/chats/")
            && (path.hasSuffix(".json") || path.hasSuffix(".jsonl"))
    }

    /// Reads the whole chat again: chats are short, and what's in them changes.
    func read(_ file: URL, state: inout LogState, findings: inout LogFindings) {
        // The chat.
        guard state.size <= Self.largest, let data = try? Data(contentsOf: file) else { return }
        // The messages, by ID; the last version counts.
        var messages: [String: Record] = [:]
        // Takes in some.
        func take(_ records: [Record]) {
            // Those with tokens.
            for record in records where record.tokens != nil {
                // Newer ones replace older ones.
                messages[record.id ?? record.timestamp ?? ""] = record
            }
        }
        // One for all.
        let decoder = JSONDecoder()
        // One object, or one per line.
        let parts = file.pathExtension == "json" ? [data] : data.split(separator: 10).map { Data($0) }
        // Each one.
        for part in parts {
            // Odd ones are skipped.
            guard let record = try? decoder.decode(Record.self, from: part) else { continue }
            // A list that takes the place of all messages so far.
            if let all = record.set?.messages {
                // Forgotten.
                messages = [:]
                // The new ones.
                take(all)
            }
            // A chat, or one message.
            take(record.messages ?? [record])
        }
        // The project.
        if state.project == nil { state.project = Self.project(of: file) }
        // Counted from nothing.
        state.records = []
        // Each message.
        for message in messages.values {
            // With a time and tokens.
            guard let time = message.timestamp.flatMap(LogTime.date), let tokens = message.tokens?.counts else {
                continue
            }
            // The model.
            let model = ModelPrices.marked(message.model ?? "gemini", prompt: tokens.prompt)
            // Counted.
            state.add(tokens, to: UsageSlot(time: time, tool: .gemini, project: state.project ?? "", model: model))
        }
    }

    /// The project a chat belongs to: Gemini CLI writes its folder into a small file beside the chats.
    /// - Parameter file: The chat.
    private static func project(of file: URL) -> String {
        // Up to the folder above "chats".
        var folder = file.deletingLastPathComponent()
        // Helpers' chats are further down.
        while folder.lastPathComponent != "chats", folder.pathComponents.count > 2 { folder.deleteLastPathComponent() }
        // The project's.
        folder.deleteLastPathComponent()
        // The small file.
        let root = try? String(contentsOf: folder.appendingPathComponent(".project_root"), encoding: .utf8)
        // Its text, or nothing.
        return root?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }
}

/// GitHub Copilot's logs in the terminal: `~/.copilot/session-state/<session>/events.jsonl`.
struct CopilotLog: UsageLog {
    /// Copilot.
    let tool = AgentTool.copilot
    /// What the lines that matter contain.
    private static let words = [#""session.start""#, #""session.usage_record""#, #""session.shutdown""#]
        .map { Array($0.utf8) }

    /// A line of the log; only what's needed.
    private struct Line: Decodable {
        /// Which event.
        var type: String?
        /// When.
        var timestamp: String?
        /// Its data.
        var data: Payload?
    }

    /// What a line says.
    private struct Payload: Decodable {
        /// Where the session runs.
        var context: Context?
        /// One request's tokens.
        var usage: Usage?
        /// Every model's tokens at the end.
        var modelMetrics: [String: Metrics]?
    }

    /// Where a session runs.
    private struct Context: Decodable {
        /// The folder.
        var cwd: String?
        /// The repository's folder.
        var gitRoot: String?
    }

    /// A model's tokens.
    private struct Metrics: Decodable {
        /// The tokens.
        var usage: Usage?
    }

    /// Token counts.
    private struct Usage: Decodable {
        /// The model.
        var model: String?
        /// Read, from the cache or not.
        var inputTokens: Int?
        /// Written.
        var outputTokens: Int?
        /// Read from the cache.
        var cacheReadTokens: Int?
        /// Put in the cache.
        var cacheWriteTokens: Int?

        /// As we count them.
        var tokens: TokenCounts {
            // The cache is part of the input here.
            let read = cacheReadTokens ?? 0
            // Kind by kind.
            return TokenCounts(
                input: (inputTokens ?? 0) - read - (cacheWriteTokens ?? 0), output: outputTokens ?? 0, cacheRead: read,
                cacheWrite: cacheWriteTokens ?? 0)
        }
    }

    /// One folder.
    func folders(in home: URL) -> [URL] {
        // Every session is below it.
        [home.appendingPathComponent(".copilot/session-state")]
    }

    /// The event lists in it.
    func owns(_ path: String) -> Bool {
        // By name.
        path.contains("/.copilot/session-state/") && path.hasSuffix("/events.jsonl")
    }

    /// Reads the lines that matter from the start: the totals at the end only count if the session has no
    /// single records.
    func read(_ file: URL, state: inout LogState, findings: inout LogFindings) {
        // One for all lines.
        let decoder = JSONDecoder()
        // Every request.
        var single: [(Date, Usage)] = []
        // The totals.
        var totals: [(Date, Usage)] = []
        // The folder.
        var project = state.project
        // Through the file.
        let end = LogLines.read(file, from: 0, containing: Self.words) { bytes in
            // Whole ones.
            guard let line = LogLines.decode(Line.self, from: bytes, with: decoder), let data = line.data else {
                return true
            }
            // When.
            let time = line.timestamp.flatMap(LogTime.date)
            // Which event.
            switch line.type {
            // The session begins.
            case "session.start":
                // Its repository, or its folder.
                project = project ?? (data.context?.gitRoot ?? data.context?.cwd).map(UsageLogs.project(of:))
            // One request.
            case "session.usage_record": if let time, let usage = data.usage { single.append((time, usage)) }
            // The end; it comes again when the session went on, with everything in it.
            case "session.shutdown":
                // With a time.
                if let time, let models = data.modelMetrics {
                    // Each model.
                    totals = models.compactMap { name, metrics in
                        // With its name.
                        metrics.usage.map { usage in
                            // Changed below.
                            var usage = usage
                            // Named.
                            usage.model = name
                            // At the end of the session.
                            return (time, usage)
                        }
                    }
                }
            // Not ours.
            default: break
            }
            // The next one.
            return true
        }
        // Unreadable.
        guard end != nil else { return }
        // Kept.
        state.project = project
        // Counted from nothing.
        state.records = []
        // Single requests are better than totals.
        for (time, usage) in single.isEmpty ? totals : single {
            // The tokens.
            let tokens = usage.tokens
            // The model.
            let model = ModelPrices.marked(usage.model ?? "copilot", prompt: tokens.prompt)
            // Counted.
            state.add(tokens, to: UsageSlot(time: time, tool: .copilot, project: project ?? "", model: model))
        }
    }
}
