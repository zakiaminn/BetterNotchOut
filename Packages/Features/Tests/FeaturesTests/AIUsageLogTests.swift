// Foundation provides files.
import Foundation
// NotchKit provides the data file.
import NotchKit
// SQLite3 makes the databases to read.
import SQLite3
// The test framework.
import Testing

// The code under test.
@testable import AIUsage

/// A home folder with logs in it, gone after the test.
final class LogHome {
    /// The folder.
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("AIUsage-\(UUID().uuidString)")

    /// Makes the folder.
    init() throws {
        // Empty.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Deletes it.
    deinit {
        // Everything in it.
        try? FileManager.default.removeItem(at: url)
    }

    /// Writes a file.
    /// - Parameters:
    ///   - path: Its place in the home folder.
    ///   - text: What's in it.
    @discardableResult
    func write(_ path: String, _ text: String) throws -> URL {
        // Its place.
        let file = url.appendingPathComponent(path)
        // With its folders.
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Written.
        try Data(text.utf8).write(to: file)
        // To name it later.
        return file
    }

    /// Adds to the end of a file.
    /// - Parameters:
    ///   - path: Its place in the home folder.
    ///   - text: What to add.
    func append(_ path: String, _ text: String) throws {
        // Opened.
        let handle = try FileHandle(forWritingTo: url.appendingPathComponent(path))
        // At the end.
        try handle.seekToEnd()
        // Written.
        try handle.write(contentsOf: Data(text.utf8))
        // Closed.
        try handle.close()
    }

    /// Runs SQL in a database, made if it's new.
    /// - Parameters:
    ///   - path: Its place in the home folder.
    ///   - sql: The statements.
    func database(_ path: String, _ sql: String) throws {
        // Its place.
        let file = url.appendingPathComponent(path)
        // With its folders.
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Opened.
        var connection: OpaquePointer?
        // Closed again.
        defer { sqlite3_close(connection) }
        // Works.
        #expect(sqlite3_open(file.path, &connection) == SQLITE_OK)
        // Works, too.
        #expect(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
    }

    /// An index of this folder.
    /// - Parameter now: The current time.
    func index(now: Date = LogHome.noon) -> UsageIndex {
        // Saved in the folder, too.
        UsageIndex(
            home: url,
            file: FeatureDataFile(
                feature: "aiUsage", name: "usage.json", directory: url.appendingPathComponent("data")),
            now: { now })
    }

    /// Noon on December 20, 2026, in Greenwich.
    static let noon = Date(timeIntervalSince1970: 1_797_768_000)
}

/// Reading the logs of coding agents.
@Suite("AI usage logs")
struct AIUsageLogTests {
    /// An answer in Claude Code's log.
    /// - Parameters:
    ///   - id: Which answer.
    ///   - output: The tokens written.
    ///   - model: The model.
    ///   - folder: Where it worked.
    ///   - time: When.
    static func claude(
        _ id: String, output: Int, model: String = "claude-opus-5-6", folder: String = "/work/app",
        time: String = "2026-12-20T09:15:00.123Z"
    ) -> String {
        // As it writes them, on one line.
        #"{"parentUuid":"x","cwd":"\#(folder)","sessionId":"s","type":"assistant","requestId":"r-\#(id)","#
            + #""message":{"id":"\#(id)","type":"message","model":"\#(model)","content":[{"type":"text","text":"hi"}],"#
            + #""usage":{"input_tokens":10,"cache_creation_input_tokens":300,"cache_read_input_tokens":2000,"#
            + #""cache_creation":{"ephemeral_5m_input_tokens":100,"ephemeral_1h_input_tokens":200},"#
            + #""output_tokens":\#(output),"speed":"standard"}},"timestamp":"\#(time)"}"# + "\n"
    }

    /// A long history isn't written again for every answer.
    @Test("What's known is saved now and then")
    func savesNowAndThen() async throws {
        // A log.
        let home = try LogHome()
        // Its place.
        let path = ".claude/projects/-work-app/s.jsonl"
        // One answer.
        try home.write(path, Self.claude("a", output: 40))
        // An index.
        let index = home.index()
        // Read.
        _ = await index.refresh()
        // The first time at once.
        await index.save(pause: 900)
        // Another answer.
        try home.append(path, Self.claude("b", output: 2))
        // Read.
        _ = await index.refresh()
        // Too soon.
        await index.save(pause: 900)
        // The next launch after a crash: from where it was, with both answers, once each.
        let next = home.index()
        // Read.
        #expect(await next.refresh().records.map(\.tokens.output) == [42])
        // The end saves in any case.
        await index.save()
        // Nothing is left to read, so the log isn't needed.
        try FileManager.default.removeItem(at: home.url.appendingPathComponent(path))
        // Known.
        #expect(await home.index().refresh().records.map(\.tokens.output) == [42])
    }

    /// Settings kept in a folder of their own, with links to it.
    @Test("Logs behind a link count, once", arguments: [".claude", ".claude/projects"])
    func linkedFolders(_ link: String) async throws {
        // The logs.
        let home = try LogHome()
        // Their real place, without the agent's folder in its name.
        let file = try home.write(
            "dotfiles/" + (link == ".claude" ? "projects/" : "") + "-work-app/s.jsonl", Self.claude("a", output: 40))
        // The folder above the link.
        try FileManager.default.createDirectory(
            at: home.url.appendingPathComponent(link).deletingLastPathComponent(), withIntermediateDirectories: true)
        // The link.
        try FileManager.default.createSymbolicLink(
            at: home.url.appendingPathComponent(link), withDestinationURL: home.url.appendingPathComponent("dotfiles"))
        // Everything is read.
        let index = home.index()
        // Found.
        #expect(await index.refresh().records.map(\.tokens.output) == [40])
        // One more answer.
        let handle = try FileHandle(forWritingTo: file)
        // At the end.
        try handle.seekToEnd()
        // Written.
        try handle.write(contentsOf: Data(Self.claude("b", output: 2).utf8))
        // Closed.
        try handle.close()
        // The system names the file by its real path.
        let real = FolderWatcher.realPath(file.deletingLastPathComponent()) + "/s.jsonl"
        // The agent's name for it.
        let usual = LogFolder(home.url.appendingPathComponent(".claude/projects")).usual(real)
        // By the link.
        #expect(usual == home.url.path + "/.claude/projects/-work-app/s.jsonl")
        // Only the new answer is added.
        #expect(await index.refresh([try #require(usual)]).records.map(\.tokens.output) == [42])
        // Somewhere else.
        #expect(LogFolder(home.url.appendingPathComponent(".claude/projects")).usual("/work/s.jsonl") == nil)
    }

    /// An answer written in parts counts once, with its last numbers, and only new lines are read.
    @Test("Claude Code: each answer counts once")
    func claudeCode() async throws {
        // A log.
        let home = try LogHome()
        // Its place.
        let path = ".claude/projects/-work-app/s.jsonl"
        // The same answer twice, a prompt and an answer of the program itself.
        try home.write(
            path,
            Self.claude("a", output: 5) + #"{"type":"user","message":{"content":"\"usage\":{ is a word"}}"# + "\n"
                + Self.claude("a", output: 40) + Self.claude("z", output: 9, model: "<synthetic>"))
        // Read.
        let index = home.index()
        // Once.
        let first = await index.refresh()
        // One slot.
        let record = try #require(first.records.first)
        // And no more.
        #expect(first.records.count == 1)
        // The larger numbers.
        #expect(
            record.tokens == TokenCounts(input: 10, output: 40, cacheRead: 2000, cacheWrite: 100, cacheWriteLong: 200))
        // Where.
        #expect(record.slot.project == "/work/app")
        // By whom.
        #expect(record.slot.model == "claude-opus-5-6")
        // Another answer, half of it still being written.
        try home.append(path, Self.claude("b", output: 1) + #"{"type":"assistant","message":{"usage":{"#)
        // Only the whole line counts.
        #expect(await index.refresh([home.url.appendingPathComponent(path).path]).records.first?.tokens.output == 41)
        // The rest of the line makes it no better JSON, but the next line is fine.
        try home.append(path, "}}\n" + Self.claude("c", output: 2))
        // Counted.
        #expect(await index.refresh().records.first?.tokens.output == 43)
    }

    /// A copied session, a worktree and a helper's log.
    @Test("Claude Code: copies count once and worktrees belong to their project")
    func claudeCopies() async throws {
        // Three logs.
        let home = try LogHome()
        // The first.
        try home.write(".claude/projects/a/one.jsonl", Self.claude("a", output: 5))
        // The session went on under another name, with everything copied.
        try home.write(".claude/projects/a/two.jsonl", Self.claude("a", output: 5) + Self.claude("b", output: 6))
        // A helper in a worktree.
        try home.write(
            ".claude/projects/b/two/subagents/agent-1.jsonl",
            Self.claude("c", output: 7, folder: "/work/app/.claude/worktrees/quick-fox"))
        // Together.
        let records = await home.index().refresh().records
        // All in one project.
        #expect(records.map(\.slot.project) == ["/work/app"])
        // Each once.
        #expect(records.first?.tokens.output == 18)
    }

    /// The line that says that a limit was reached.
    @Test("Claude Code: a reached limit is noticed")
    func claudeLimit() async throws {
        // A log.
        let home = try LogHome()
        // As it writes it.
        let line =
            #"{"type":"assistant","timestamp":"2026-12-20T09:15:00Z","isApiErrorMessage":true,"error":"rate_limit","#
            + #""quotaLimits":{"status":"rejected","resetsAt":1797778800,"rateLimitType":"five_hour"},"#
            + #""message":{"id":"m","model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}"# + "\n"
        // Written.
        try home.write(".claude/projects/a/one.jsonl", line)
        // Read.
        let limit = try #require(await home.index().refresh().limits.first)
        // Used up.
        #expect(limit.used == 1)
        // Five hours.
        #expect(limit.minutes == 300)
        // Until then.
        #expect(limit.resets == Date(timeIntervalSince1970: 1_797_778_800))
    }

    /// Codex's log, with a repeated line and the limits.
    @Test("Codex: requests, repeats and limits")
    func codex() async throws {
        // A log.
        let home = try LogHome()
        /// A token count.
        func count(_ total: Int, _ last: Int, percent: Double) -> String {
            // As it writes them.
            #"{"timestamp":"2026-12-20T10:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"#
                + #""total_token_usage":{"input_tokens":\#(total),"cached_input_tokens":0,"output_tokens":9,"total_tokens":\#(total)},"#
                + #""last_token_usage":{"input_tokens":\#(last),"cached_input_tokens":60,"output_tokens":5,"total_tokens":\#(last)}},"#
                + #""rate_limits":{"primary":{"used_percent":\#(percent),"window_minutes":300,"resets_at":1797778800},"#
                + #""secondary":{"used_percent":10,"window_minutes":10080,"resets_at":1798000000}}}}"# + "\n"
        }
        // The session's start.
        let start =
            #"{"timestamp":"2026-12-20T09:59:00Z","type":"session_meta","payload":{"cwd":"/work/site"}}"# + "\n"
            + #"{"timestamp":"2026-12-20T09:59:01Z","type":"turn_context","payload":{"model":"gpt-5.5-codex"}}"# + "\n"
        // Its name.
        let name = "rollout-2026-12-20T09-59-00-abc.jsonl"
        // Two requests, the first one twice.
        let file = try home.write(
            ".codex/sessions/2026/12/20/\(name)",
            start + count(100, 100, percent: 40) + count(100, 100, percent: 41) + count(300, 200, percent: 42))
        // Read.
        let index = home.index()
        // Once.
        let snapshot = await index.refresh()
        // Both requests, without what came from the cache.
        #expect(snapshot.records.map(\.tokens) == [TokenCounts(input: 180, output: 10, cacheRead: 120)])
        // Where.
        #expect(snapshot.records.first?.slot.project == "/work/site")
        // The newest numbers of both limits.
        #expect(snapshot.limits.map(\.used).sorted() == [0.1, 0.42])
        // The user puts the session away.
        let archive = home.url.appendingPathComponent(".codex/archived_sessions")
        // Another folder.
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        // The same file.
        try FileManager.default.moveItem(at: file, to: archive.appendingPathComponent(name))
        // Nothing counts twice.
        #expect(await index.refresh().records == snapshot.records)
    }

    /// Gemini CLI's chats, as one object and as lines.
    @Test("Gemini CLI: both kinds of chats")
    func gemini() async throws {
        // Two chats.
        let home = try LogHome()
        /// A message.
        func message(_ id: String, _ output: Int) -> String {
            // As it writes them.
            #"{"id":"\#(id)","timestamp":"2026-12-20T08:00:00.000Z","type":"gemini","model":"gemini-3-pro","#
                + #""tokens":{"input":100,"output":\#(output),"cached":40,"thoughts":3,"tool":0,"total":0}}"#
        }
        // The project.
        try home.write(".gemini/tmp/site/.project_root", "/work/site\n")
        // One object.
        try home.write(
            ".gemini/tmp/site/chats/session-1.json", #"{"sessionId":"1","messages":[\#(message("a", 1))]}"#)
        // Lines: the same message again, then a new list of messages.
        try home.write(
            ".gemini/tmp/site/chats/session-2.jsonl",
            #"{"sessionId":"2"}"# + "\n" + message("b", 5) + "\n" + message("b", 7) + "\n"
                + #"{"$set":{"messages":[\#(message("b", 7)),\#(message("c", 2))]}}"# + "\n")
        // Read.
        let records = await home.index().refresh().records
        // Three messages.
        #expect(records.map(\.tokens) == [TokenCounts(input: 180, output: 19, cacheRead: 120)])
        // Where.
        #expect(records.first?.slot.project == "/work/site")
    }

    /// Copilot's sessions: single records are better than totals.
    @Test("Copilot: records, or totals without them")
    func copilot() async throws {
        // Two sessions.
        let home = try LogHome()
        // The start.
        let start =
            #"{"type":"session.start","timestamp":"2026-12-20T08:00:00Z","data":{"context":{"cwd":"/work/app"}}}"#
            + "\n"
        // The end, with totals.
        let end =
            #"{"type":"session.shutdown","timestamp":"2026-12-20T08:10:00Z","data":{"modelMetrics":{"gpt-5.5":{"#
            + #""usage":{"inputTokens":50,"outputTokens":6,"cacheReadTokens":20,"cacheWriteTokens":0}}}}}"# + "\n"
        // One request.
        let request =
            #"{"type":"session.usage_record","timestamp":"2026-12-20T08:05:00Z","data":{"usage":{"model":"gpt-5.5","#
            + #""inputTokens":30,"outputTokens":4,"cacheReadTokens":10,"cacheWriteTokens":5}}}"# + "\n"
        // With records.
        try home.write(".copilot/session-state/1/events.jsonl", start + request + end)
        // Without.
        try home.write(".copilot/session-state/2/events.jsonl", start + end)
        // Read.
        let records = await home.index().refresh().records
        // The record of the first and the totals of the second.
        #expect(records.map(\.tokens) == [TokenCounts(input: 45, output: 10, cacheRead: 30, cacheWrite: 5)])
    }

    /// Cursor's database, with and without counts.
    @Test("Cursor: counts, or a guess from the text")
    func cursor() async throws {
        // A database.
        let home = try LogHome()
        // Its place.
        let path = "Library/Application Support/Cursor/User/globalStorage/state.vscdb"
        // A question of 40 letters, an answer with counts, and something else.
        try home.database(
            path,
            """
            CREATE TABLE cursorDiskKV (key TEXT UNIQUE ON CONFLICT REPLACE, value BLOB);
            INSERT INTO cursorDiskKV VALUES ('bubbleId:c:1', '{"type":1,"createdAt":"2026-12-20T08:00:00.000Z",
                "text":"0123456789012345678901234567890123456789","tokenCount":{"inputTokens":0,"outputTokens":0}}');
            INSERT INTO cursorDiskKV VALUES ('bubbleId:c:2', '{"type":2,"createdAt":"2026-12-20T08:01:00.000Z",
                "text":"x","modelInfo":{"modelName":"gpt-5.5"},"tokenCount":{"inputTokens":70,"outputTokens":8}}');
            INSERT INTO cursorDiskKV VALUES ('composerData:c', '{"x":1}');
            """)
        // Read.
        let index = home.index()
        // Two models: Cursor's own choice and a named one.
        #expect(
            await index.refresh().records.map { "\($0.slot.model) \($0.tokens.input) \($0.tokens.output)" }
                == ["auto 10 0", "gpt-5.5 70 8"])
        // The answer goes on under the same key.
        try home.database(
            path,
            """
            INSERT INTO cursorDiskKV VALUES ('bubbleId:c:2', '{"type":2,"createdAt":"2026-12-20T08:01:00.000Z",
                "text":"x","modelInfo":{"modelName":"gpt-5.5"},"tokenCount":{"inputTokens":70,"outputTokens":30}}');
            """)
        // The new numbers instead of the old ones.
        #expect(await index.refresh().records.last?.tokens.output == 30)
    }

    /// Antigravity's entries in Google's binary format.
    @Test("Antigravity: counts in a binary entry")
    func antigravity() async throws {
        /// A number in the format.
        func number(_ value: UInt64) -> Data {
            // What's left to write.
            var rest = value
            // The bytes.
            var data = Data()
            // Seven bits at a time.
            repeat {
                // The lowest ones, marked if more follow.
                data.append(UInt8(rest & 0x7f) | (rest > 0x7f ? 0x80 : 0))
                // The next ones.
                rest >>= 7
            } while rest > 0
            // Done.
            return data
        }
        /// A field with a number.
        func field(_ field: Int, _ value: UInt64) -> Data { number(UInt64(field << 3)) + number(value) }
        /// A field with bytes.
        func field(_ field: Int, _ data: Data) -> Data {
            // Their length first.
            number(UInt64(field << 3 | 2)) + number(UInt64(data.count)) + data
        }
        // The counts: read, written, put in the cache and read from it.
        let usage =
            field(1, 246) + field(2, 500) + field(3, 60) + field(4, 7) + field(5, 1000) + field(9, 20) + field(10, 40)
        // The time.
        let time = field(9, field(4, field(1, 1_797_760_000)))
        // The whole entry.
        let entry = field(1, field(4, usage) + time + field(19, Data("gemini-3-pro".utf8)))
        // A database with it.
        let home = try LogHome()
        // As SQL wants bytes.
        let hex = entry.map { String(format: "%02x", $0) }.joined()
        // Written.
        try home.database(
            ".gemini/antigravity/conversations/c.db",
            "CREATE TABLE gen_metadata (idx INTEGER, data BLOB); INSERT INTO gen_metadata VALUES (0, x'\(hex)');")
        // Read.
        let record = try #require(await home.index().refresh().records.first)
        // Everything.
        #expect(record.tokens == TokenCounts(input: 500, output: 60, cacheRead: 1000, cacheWrite: 7))
        // The name.
        #expect(record.slot.model == "gemini-3-pro")
        // The time.
        #expect(record.slot.start <= Date(timeIntervalSince1970: 1_797_760_000))
        // Garbage is no entry, and no crash.
        #expect(AntigravityLog.answer(in: Data([0x0a, 0xff, 0xff, 0xff, 0xff, 0x0f, 1, 2, 3])) == nil)
    }

    /// What's saved is used by the next launch, and old days go.
    @Test("The next launch goes on where the last one stopped")
    func saved() async throws {
        // A log.
        let home = try LogHome()
        // Its place.
        let path = ".claude/projects/a/one.jsonl"
        // One answer.
        try home.write(path, Self.claude("a", output: 5))
        // The first launch.
        let first = home.index()
        // Read.
        let before = await first.refresh()
        // Saved.
        await first.save()
        // The same answer again in another log, and a new one.
        try home.write(".claude/projects/a/two.jsonl", Self.claude("a", output: 5) + Self.claude("b", output: 1))
        // The second launch.
        let second = home.index()
        // Only the new one counts.
        #expect(await second.refresh().records.first?.tokens.output == (before.records.first?.tokens.output ?? 0) + 1)
        // Six weeks later.
        let later = home.index(now: LogHome.noon.addingTimeInterval(42 * 86400))
        // Nothing's left.
        #expect(await later.refresh().records.isEmpty)
        // Forgotten on request.
        await second.clear()
        // Read again from the start.
        #expect(await second.refresh().records.first?.tokens.output == 6)
    }

    /// Lines across the pieces a file is read in.
    @Test("Long lines are read whole")
    func longLines() throws {
        // A log.
        let home = try LogHome()
        // A line longer than a piece, between two short ones.
        let long = String(repeating: "x", count: LogLines.chunk + 1000)
        // Written.
        let file = try home.write("a.jsonl", "one key\n\(long) key\nnothing\nlast key\nkey without an end")
        // What came.
        var lengths: [Int] = []
        // Read.
        let end = LogLines.read(file, from: 0, containing: [Array("key".utf8)]) { line in
            // Its length.
            lengths.append(line.count)
            // The next one.
            return true
        }
        // The three whole ones.
        #expect(lengths == [7, long.count + 4, 8])
        // Up to the last line break.
        #expect(end == UInt64(8 + long.count + 5 + 8 + 9))
    }
}
