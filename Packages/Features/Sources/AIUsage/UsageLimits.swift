// Foundation provides dates.
import Foundation

/// How close a limit is.
enum LimitLevel: Int, Codable, Comparable, Sendable {
    /// Enough left.
    case fine
    /// Running low.
    case low
    /// Used up.
    case out

    /// By how close it is.
    static func < (lhs: LimitLevel, rhs: LimitLevel) -> Bool {
        // As numbers.
        lhs.rawValue < rhs.rawValue
    }
}

/// A limit as it is now: an agent's window, the user's own budget or credit with a company.
struct UsageLimit: Identifiable, Equatable, Sendable {
    /// Which one.
    var id: String
    /// Its name: "Codex, 5 hours".
    var name: String
    /// The short name in the menu bar: "Codex".
    var short: String
    /// How much is used, from 0 to 1.
    var used: Double
    /// When it starts again.
    var resets: Date?
    /// What's left, when it's not a part of something: "$3.20".
    var left: String?

    /// How close it is.
    /// - Parameter lowAt: From where on it's low.
    func level(lowAt: Double) -> LimitLevel {
        // Used up, low or fine.
        used >= 1 ? .out : used >= lowAt ? .low : .fine
    }

    /// A limit from a log as it is now: what's past its reset is unused.
    /// - Parameters:
    ///   - reading: The newest reading.
    ///   - now: The current time.
    init(_ reading: LimitReading, now: Date) {
        // The window's name.
        let window = Self.windowName(minutes: reading.minutes)
        // It started again since.
        let isOver = reading.resets.map { $0 <= now } ?? false
        // Together.
        self.init(
            id: reading.id, name: "\(reading.tool.displayName), \(window)", short: reading.tool.displayName,
            used: isOver ? 0 : reading.used, resets: isOver ? nil : reading.resets)
    }

    /// Describes a limit.
    /// - Parameters:
    ///   - id: Which one.
    ///   - name: Its name.
    ///   - short: The short name in the menu bar.
    ///   - used: How much is used, from 0 to 1.
    ///   - resets: When it starts again.
    ///   - left: What's left, when it's not a part of something.
    init(id: String, name: String, short: String, used: Double, resets: Date? = nil, left: String? = nil) {
        // Kept.
        self.id = id
        // Kept.
        self.name = name
        // Kept.
        self.short = short
        // Kept.
        self.used = used
        // Kept.
        self.resets = resets
        // Kept.
        self.left = left
    }

    /// The credit with a company as a limit: it counts as low below the user's line and out at zero.
    /// - Parameters:
    ///   - provider: The company.
    ///   - report: What it says.
    ///   - line: The credit below which the user wants to know.
    ///   - lowAt: From where on a limit is low.
    init?(_ provider: UsageProvider, _ report: ProviderReport, line: Double, lowAt: Double) {
        // Nothing to run out of.
        guard let left = report.left else { return nil }
        // A key with a limit has a real share; credit is measured against the user's line.
        let used =
            if let limit = report.limit, limit > 0 {
                // The share.
                1 - left / limit
            } else {
                // At the line it's exactly low.
                line > 0 ? 1 - left / line * (1 - lowAt) : (left > 0 ? 0 : 1)
            }
        // Together.
        self.init(
            id: "account.\(provider.rawValue)",
            name: String(localized: "\(provider.displayName) credit", bundle: .module),
            short: provider.displayName, used: min(max(used, 0), 1),
            left: UsageText.money(left, currency: report.currency))
    }

    /// The user's own budget for a day.
    /// - Parameters:
    ///   - budget: The budget in dollars.
    ///   - spent: Today's cost.
    ///   - midnight: When the next day starts.
    init?(budget: Double, spent: Double, midnight: Date?) {
        // None.
        guard budget > 0 else { return nil }
        // Together.
        self.init(
            id: "budget", name: String(localized: "Daily budget", bundle: .module),
            short: String(localized: "Budget", bundle: .module), used: spent / budget, resets: midnight)
    }

    /// The name of a window: "5 hours", "7 days".
    /// - Parameter minutes: Its length; 0 when it isn't known.
    static func windowName(minutes: Int) -> String {
        // Not known.
        guard minutes > 0 else { return String(localized: "limit", bundle: .module) }
        // In days, if it's whole days.
        if minutes % 1440 == 0 { return String(localized: "\(minutes / 1440) days", bundle: .module) }
        // Or in hours.
        return String(localized: "\(max(1, minutes / 60)) hours", bundle: .module)
    }
}

/// Something to say about a limit.
struct LimitNews: Equatable, Sendable {
    /// What happened.
    enum Kind: Equatable, Sendable {
        /// It's running low.
        case low
        /// It's used up.
        case out
        /// It has started again.
        case reset
    }

    /// What happened.
    var kind: Kind
    /// To which limit.
    var limit: UsageLimit
}

/// Notices when a limit runs low, runs out or starts again, and says each of them once.
struct LimitWatch: Codable, Equatable, Sendable {
    /// How close each limit was, as far as it was said.
    private(set) var said: [String: LimitLevel] = [:]

    /// Compares the limits with what was said before.
    /// - Parameters:
    ///   - limits: The limits now.
    ///   - lowAt: From where on a limit is low.
    /// - Returns: What's new.
    mutating func update(_ limits: [UsageLimit], lowAt: Double) -> [LimitNews] {
        // What's new.
        var news: [LimitNews] = []
        // Each limit.
        for limit in limits {
            // How close it is.
            let level = limit.level(lowAt: lowAt)
            // How close it was.
            let before = said[limit.id] ?? .fine
            // Closer.
            if level > before {
                // Low or out.
                news.append(LimitNews(kind: level == .out ? .out : .low, limit: limit))
            } else if level == .fine, before != .fine {
                // Hovering around the line isn't news, and must not lead to the same warning twice.
                guard limit.used < lowAt * 0.9 else { continue }
                // Started again; a little less than before isn't worth a word.
                if limit.used < lowAt / 2 || limit.left != nil { news.append(LimitNews(kind: .reset, limit: limit)) }
            }
            // Said. From out to low is no news: a rolling window lets go bit by bit.
            said[limit.id] = level == .fine ? nil : max(level, before)
        }
        // A limit that's gone (a removed account, no budget) is forgotten.
        said = said.filter { id, _ in limits.contains { $0.id == id } }
        // In the limits' order.
        return news
    }

    /// The moment the next limit starts again that was low or out.
    /// - Parameter limits: The limits now.
    func nextReset(of limits: [UsageLimit]) -> Date? {
        // The first one.
        limits.filter { said[$0.id] != nil }.compactMap(\.resets).min()
    }
}
