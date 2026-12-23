// Foundation provides dates and files.
import Foundation
// NotchKit knows where folders really are.
import NotchKit

/// What's known about one log: how far it's read and what it added up to.
struct LogState: Codable, Sendable {
    /// One answer that may be written again with fuller numbers.
    struct Answer: Codable, Sendable {
        /// Which one.
        var id: UInt64
        /// Where it was counted.
        var slot: UsageSlot
        /// How much.
        var tokens: TokenCounts
    }

    /// How many answers are remembered.
    static let remembered = 48

    /// The log's size when it was read.
    var size: UInt64 = 0
    /// When it was changed, in seconds since 1970.
    var changed: Double = 0
    /// Where to go on reading.
    var offset: UInt64 = 0
    /// The project's folder, once known.
    var project: String?
    /// The model in use, for logs that say it only when it changes.
    var model: String?
    /// The last answers.
    var answers: [Answer] = []
    /// What the log adds up to.
    var records: [UsageRecord] = []

    /// Adds tokens to a slot.
    /// - Parameters:
    ///   - tokens: How much.
    ///   - slot: Where.
    mutating func add(_ tokens: TokenCounts, to slot: UsageSlot) {
        // Usually the last slot again.
        if let index = records.lastIndex(where: { $0.slot == slot }) {
            // More of it.
            records[index].tokens += tokens
        } else if tokens.total > 0 {
            // A new one.
            records.append(UsageRecord(slot: slot, tokens: tokens))
        }
    }

    /// Counts an answer once, however often it's written.
    /// - Parameters:
    ///   - id: Which answer.
    ///   - tokens: How much.
    ///   - slot: Where.
    ///   - seen: Every answer counted so far, in any log.
    ///   - replaces: Whether newer numbers take the place of older ones, instead of the larger ones counting.
    mutating func count(
        _ id: UInt64, _ tokens: TokenCounts, in slot: UsageSlot, seen: inout SeenAnswers, replaces: Bool = false
    ) {
        // Written again.
        if let index = answers.lastIndex(where: { $0.id == id }) {
            // The numbers now.
            let newer = replaces ? tokens : answers[index].tokens.larger(tokens)
            // The same.
            guard newer != answers[index].tokens else { return }
            // Without the old ones.
            if let place = records.firstIndex(where: { $0.slot == answers[index].slot }) {
                // Taken out.
                records[place].tokens = records[place].tokens - answers[index].tokens
            }
            // With the new ones, where the answer began.
            add(newer, to: answers[index].slot)
            // Remembered.
            answers[index].tokens = newer
            // Done.
            return
        }
        // Counted long ago, or copied from another log.
        guard seen.insert(id) else { return }
        // Counted.
        add(tokens, to: slot)
        // Remembered.
        answers.append(Answer(id: id, slot: slot, tokens: tokens))
        // Not forever.
        if answers.count > Self.remembered { answers.removeFirst(answers.count - Self.remembered) }
    }
}

/// The answers that were counted, so that none counts twice. Those from long ago are forgotten.
struct SeenAnswers: Sendable {
    /// Those of the last weeks.
    private(set) var recent: Set<UInt64> = []
    /// Those of the weeks before.
    private(set) var older: Set<UInt64> = []
    /// When the last weeks began.
    private(set) var since: Date

    /// Starts with some answers.
    /// - Parameters:
    ///   - recent: Those of the last weeks, eight bytes each.
    ///   - older: Those of the weeks before, eight bytes each.
    ///   - since: When the last weeks began.
    init(recent: Data = Data(), older: Data = Data(), since: Date = .distantPast) {
        // Read.
        self.recent = Self.unpacked(recent)
        // Read.
        self.older = Self.unpacked(older)
        // Kept.
        self.since = since
    }

    /// Notes an answer.
    /// - Parameter id: Which one.
    /// - Returns: Whether it's new.
    mutating func insert(_ id: UInt64) -> Bool {
        // In neither.
        !older.contains(id) && recent.insert(id).inserted
    }

    /// Forgets the oldest ones once in a while.
    /// - Parameters:
    ///   - now: The current time.
    ///   - span: How long an answer must be remembered at least.
    mutating func age(now: Date, span: TimeInterval) {
        // Not yet.
        guard now.timeIntervalSince(since) > span else { return }
        // Those before the last weeks go.
        older = recent
        // A fresh start.
        recent = []
        // From now on.
        since = now
    }

    /// Answers as eight bytes each.
    /// - Parameter answers: The answers.
    static func packed(_ answers: Set<UInt64>) -> Data {
        // One after the other.
        Array(answers).withUnsafeBytes { Data($0) }
    }

    /// Reads answers.
    /// - Parameter data: Eight bytes each.
    private static func unpacked(_ data: Data) -> Set<UInt64> {
        // Wherever they lie in memory.
        data.withUnsafeBytes { bytes in
            // Each eight.
            Set(
                stride(from: 0, to: bytes.count - 7, by: 8).map {
                    bytes.loadUnaligned(fromByteOffset: $0, as: UInt64.self)
                })
        }
    }
}

/// What reading logs brings to light.
struct LogFindings: Sendable {
    /// Every answer counted so far, in any log.
    var seen = SeenAnswers()
    /// The newest reading of each limit.
    var limits: [String: LimitReading] = [:]

    /// Keeps a reading if it's the newest one.
    /// - Parameter reading: The reading.
    mutating func note(_ reading: LimitReading) {
        // Logs are read in any order.
        if let known = limits[reading.id], known.seen > reading.seen { return }
        // The newest.
        limits[reading.id] = reading
    }
}

/// Reads one agent's logs.
protocol UsageLog: Sendable {
    /// The agent.
    var tool: AgentTool { get }
    /// The folders its logs are in.
    /// - Parameter home: The user's home folder.
    func folders(in home: URL) -> [URL]
    /// Whether a file is one of its logs.
    /// - Parameter path: The file.
    func owns(_ path: String) -> Bool
    /// What stays the same when a log is moved.
    /// - Parameter file: The log.
    func name(of file: URL) -> String
    /// Reads what's new in a log.
    /// - Parameters:
    ///   - file: The log.
    ///   - state: What's known about it.
    ///   - findings: What reading brings to light.
    func read(_ file: URL, state: inout LogState, findings: inout LogFindings)
}

/// A folder with logs. It may be a link to somewhere else, or be inside one, as in a folder of settings that's
/// shared between computers. A log keeps its usual name all the same, so that it's recognized and counted once.
struct LogFolder: Sendable {
    /// Where the agent has it.
    let path: String
    /// Where it really is, which is how the system names what's in it.
    let real: String

    /// Looks where a folder really is.
    /// - Parameter folder: The folder, where the agent has it.
    init(_ folder: URL) {
        // As it is.
        path = folder.path
        // Every link followed.
        real = FolderWatcher.realPath(folder)
    }

    /// A file's usual path.
    /// - Parameter file: Its path, by either name.
    /// - Returns: Nil if it isn't in this folder.
    func usual(_ file: String) -> String? {
        // By its real name, with the usual beginning.
        if file.hasPrefix(real + "/") { return path + file.dropFirst(real.count) }
        // The usual one already, or somewhere else.
        return file.hasPrefix(path + "/") ? file : nil
    }
}

extension UsageLog {
    /// Its path, for logs that stay where they are.
    func name(of file: URL) -> String {
        // The whole path.
        file.path
    }
}

/// The readers of every agent.
enum UsageLogs {
    /// One each.
    static let all: [any UsageLog] = [
        ClaudeCodeLog(), CodexLog(), CursorLog(), CopilotLog(), AntigravityLog(), GeminiLog(),
    ]

    /// The project a folder belongs to: a worktree of Claude Code's counts for its repository.
    /// - Parameter folder: The folder from the log.
    static func project(of folder: String) -> String {
        // Before "/.claude/worktrees/…".
        guard let range = folder.range(of: "/.claude/worktrees/") else { return folder }
        // The repository.
        return String(folder[..<range.lowerBound])
    }
}
