// Foundation provides dates.
import Foundation

/// The coding agents whose logs can be read.
public enum AgentTool: String, CaseIterable, Codable, Sendable, Comparable {
    /// Anthropic's.
    case claudeCode
    /// OpenAI's.
    case codex
    /// The editor.
    case cursor
    /// GitHub's, in the terminal.
    case copilot
    /// Google's editor.
    case antigravity
    /// Google's, in the terminal.
    case gemini

    /// Its name. Product names aren't translated.
    public var displayName: String {
        // One each.
        switch self {
        // Claude Code.
        case .claudeCode: "Claude Code"
        // Codex.
        case .codex: "Codex"
        // Cursor.
        case .cursor: "Cursor"
        // Copilot.
        case .copilot: "GitHub Copilot"
        // Antigravity.
        case .antigravity: "Antigravity"
        // Gemini.
        case .gemini: "Gemini CLI"
        }
    }

    /// In the order they're listed.
    public static func < (lhs: AgentTool, rhs: AgentTool) -> Bool {
        // As declared.
        (allCases.firstIndex(of: lhs) ?? 0) < (allCases.firstIndex(of: rhs) ?? 0)
    }
}

/// How many tokens were used, by what they cost.
public struct TokenCounts: Codable, Equatable, Sendable {
    /// Read for the first time.
    public var input = 0
    /// Written, thinking included.
    public var output = 0
    /// Read again from the cache.
    public var cacheRead = 0
    /// Put in the cache for a few minutes.
    public var cacheWrite = 0
    /// Put in the cache for an hour.
    public var cacheWriteLong = 0

    /// Counts tokens.
    /// - Parameters:
    ///   - input: Read for the first time.
    ///   - output: Written, thinking included.
    ///   - cacheRead: Read again from the cache.
    ///   - cacheWrite: Put in the cache for a few minutes.
    ///   - cacheWriteLong: Put in the cache for an hour.
    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0, cacheWriteLong: Int = 0) {
        // Logs are never trusted to be sane.
        self.input = max(0, input)
        // Never below zero.
        self.output = max(0, output)
        // Never below zero.
        self.cacheRead = max(0, cacheRead)
        // Never below zero.
        self.cacheWrite = max(0, cacheWrite)
        // Never below zero.
        self.cacheWriteLong = max(0, cacheWriteLong)
    }

    /// Everything Claude, GPT or Gemini read for one answer.
    public var prompt: Int {
        // Cached or not.
        input &+ cacheRead &+ cacheWrite &+ cacheWriteLong
    }

    /// Every token.
    public var total: Int {
        // Read and written.
        prompt &+ output
    }

    /// Both together.
    public static func + (lhs: TokenCounts, rhs: TokenCounts) -> TokenCounts {
        // Kind by kind.
        lhs.combined(rhs, &+)
    }

    /// Adds some.
    public static func += (lhs: inout TokenCounts, rhs: TokenCounts) {
        // In place.
        lhs = lhs + rhs
    }

    /// Without some; never below zero.
    public static func - (lhs: TokenCounts, rhs: TokenCounts) -> TokenCounts {
        // Kind by kind.
        lhs.combined(rhs, &-)
    }

    /// The larger of each kind: a log can repeat an answer with fuller numbers.
    /// - Parameter other: The other counts.
    func larger(_ other: TokenCounts) -> TokenCounts {
        // Kind by kind.
        combined(other, max)
    }

    /// Combines two counts.
    /// - Parameters:
    ///   - other: The other counts.
    ///   - combine: What to do with each kind.
    private func combined(_ other: TokenCounts, _ combine: (Int, Int) -> Int) -> TokenCounts {
        // Kind by kind.
        TokenCounts(
            input: combine(input, other.input), output: combine(output, other.output),
            cacheRead: combine(cacheRead, other.cacheRead), cacheWrite: combine(cacheWrite, other.cacheWrite),
            cacheWriteLong: combine(cacheWriteLong, other.cacheWriteLong))
    }
}

/// Where tokens are counted: one half hour of one agent in one project with one model.
public struct UsageSlot: Hashable, Codable, Sendable {
    /// Seconds in a slot; half an hour, so that days start right in India too.
    static let length: TimeInterval = 1800

    /// Half hours since 1970.
    public var index: Int
    /// The agent.
    public var tool: AgentTool
    /// The project's folder, or empty when the log doesn't say.
    public var project: String
    /// The model, as the log calls it.
    public var model: String

    /// Names a slot.
    /// - Parameters:
    ///   - time: Any moment in it.
    ///   - tool: The agent.
    ///   - project: The project's folder.
    ///   - model: The model.
    public init(time: Date, tool: AgentTool, project: String, model: String) {
        // The half hour.
        index = Int((time.timeIntervalSince1970 / Self.length).rounded(.down))
        // Kept.
        self.tool = tool
        // Kept.
        self.project = project
        // Kept.
        self.model = model
    }

    /// When it starts.
    public var start: Date {
        // From the index.
        Date(timeIntervalSince1970: Double(index) * Self.length)
    }
}

/// What was used in one slot.
public struct UsageRecord: Codable, Equatable, Sendable {
    /// Where.
    public var slot: UsageSlot
    /// How much.
    public var tokens: TokenCounts

    /// Pairs a slot with its tokens.
    /// - Parameters:
    ///   - slot: Where.
    ///   - tokens: How much.
    public init(slot: UsageSlot, tokens: TokenCounts) {
        // Kept.
        self.slot = slot
        // Kept.
        self.tokens = tokens
    }
}

/// How full one of an agent's limits was, as its log tells.
struct LimitReading: Codable, Equatable, Sendable {
    /// The agent.
    var tool: AgentTool
    /// How long the window is, in minutes; 0 when the log doesn't say.
    var minutes: Int
    /// How much is used, from 0 to 1 (and above, if it's over).
    var used: Double
    /// When it starts again.
    var resets: Date?
    /// When the log said so.
    var seen: Date

    /// Tells one limit from another.
    var id: String {
        // The agent and the window.
        "\(tool.rawValue).\(minutes)"
    }
}

/// Reads the times in logs: "2026-12-23T12:34:56.789Z". Logs have hundreds of thousands of them, and
/// Foundation's own reader takes its time.
enum LogTime {
    /// The moment, or nil when it isn't one.
    /// - Parameter text: The text.
    static func date(_ text: String) -> Date? {
        // As bytes.
        var text = text
        // Without copying.
        return text.withUTF8 { bytes -> Date? in
            // Date and time, to the second.
            guard bytes.count >= 20, bytes[4] == 45, bytes[7] == 45, bytes[13] == 58, bytes[16] == 58 else {
                return nil
            }
            // A number in the text.
            func number(_ from: Int, _ count: Int) -> Int? {
                // From nothing.
                var value = 0
                // Digit by digit.
                for byte in bytes[from..<(from + count)] {
                    // Only digits.
                    guard byte >= 48, byte <= 57 else { return nil }
                    // Added.
                    value = value * 10 + Int(byte) - 48
                }
                // Read.
                return value
            }
            // The parts.
            guard let year = number(0, 4), let month = number(5, 2), let day = number(8, 2), let hour = number(11, 2),
                let minute = number(14, 2), let second = number(17, 2), (1...12).contains(month)
            else { return nil }
            // Not in Greenwich: the slow way.
            guard bytes.last == 90 else { return try? Date(String(decoding: bytes, as: UTF8.self), strategy: .iso8601) }
            // The days since 1970, counting years from March so that leap days come last.
            let shifted = month > 2 ? year : year - 1
            // The 400-year cycle.
            let era = shifted / 400
            // The year in it.
            let yearOfEra = shifted - era * 400
            // The day in the year.
            let dayOfYear = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
            // The day in the cycle.
            let dayOfEra = yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear
            // The days.
            let days = era * 146_097 + dayOfEra - 719_468
            // The fraction.
            var fraction = 0.0
            // After the dot, if there is one.
            if bytes[19] == 46, let digits = number(20, bytes.count - 21) {
                // As many digits as there are.
                fraction = Double(digits) / pow(10, Double(bytes.count - 21))
            }
            // Together.
            return Date(timeIntervalSince1970: Double(days * 86400 + hour * 3600 + minute * 60 + second) + fraction)
        }
    }
}
