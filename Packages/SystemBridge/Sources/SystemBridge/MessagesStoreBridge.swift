// Foundation provides files and dates.
import Foundation

/// A message that came in.
public struct IncomingMessage: Identifiable, Equatable, Sendable {
    /// Its number; later ones are higher.
    public let id: Int64
    /// The sender's phone number or email address.
    public let handle: String
    /// What it says; empty for a picture or another attachment alone.
    public let text: String
    /// Whether it comes with a picture or another file.
    public let hasAttachment: Bool
    /// The conversation, as Messages' scripting names it.
    public let chatID: String
    /// The group's name, "" for a group without one, or nil outside groups.
    public let groupName: String?
    /// "iMessage", "SMS" or "RCS".
    public let service: String
    /// When it came.
    public let date: Date

    /// Creates a message.
    public init(
        id: Int64, handle: String, text: String, hasAttachment: Bool = false, chatID: String, groupName: String? = nil,
        service: String = "iMessage", date: Date
    ) {
        // Kept.
        self.id = id
        // Kept.
        self.handle = handle
        // Kept.
        self.text = text
        // Kept.
        self.hasAttachment = hasAttachment
        // Kept.
        self.chatID = chatID
        // Kept.
        self.groupName = groupName
        // Kept.
        self.service = service
        // Kept.
        self.date = date
    }
}

/// What came in after a message.
public struct MessageNews: Equatable, Sendable {
    /// Messages from others, oldest first.
    public let messages: [IncomingMessage]
    /// The numbers of what else came from others, oldest first: a reaction, or a message with nothing in it that could be
    /// shown. macOS is expected to have a banner for that.
    public let notices: [Int64]

    /// Creates the news.
    public init(messages: [IncomingMessage], notices: [Int64] = []) {
        // Kept.
        self.messages = messages
        // Kept.
        self.notices = notices
    }
}

/// Reads incoming messages.
public protocol MessagesStoreReading: Sendable {
    /// The number of the newest message, or nil when the messages can't be read.
    func latestID() async -> Int64?
    /// What came from others after a number; nil when it can't be read.
    /// - Parameter id: The number.
    func news(after id: Int64) async -> MessageNews?
    /// The files to watch for new ones.
    var files: [URL] { get }
}

/// Reads Messages' database, which needs Full Disk Access (NOTI-04). Only messages that arrive
/// while the feature runs are looked at, and nothing of them is kept.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.MessagesStore.disabled -bool YES`.
public actor MessagesStoreBridge: MessagesStoreReading {
    /// The shared instance.
    public static let shared = MessagesStoreBridge()
    /// The bridge's kill switch (`SystemBridge.MessagesStore.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "MessagesStore")
    /// How many rows one look reads at most (after a night's sleep there can be many).
    private static let limit: Int64 = 20
    /// The conversation style Messages gives to groups.
    private static let groupStyle: Int64 = 43
    /// The kinds of rows that say something about another message, by `associated_message_type`: from 1000 a sticker on
    /// it, from 2000 a reaction to it. From 3000 one is taken back, which nobody is told about. Apple doesn't document
    /// these numbers, so what has another one is no notice; macOS's banner for that is noticed by itself.
    private static let reactions: Range<Int64> = 1000..<3000
    /// What came from others. Junk, and what was read on another device already, are left out.
    private static let query = """
        SELECT message.ROWID, handle.id, message.text, message.attributedBody, message.cache_has_attachments,
            chat.guid, chat.style, chat.display_name, message.service, message.date, chat.properties,
            message.item_type, message.associated_message_type
        FROM message
        LEFT JOIN handle ON handle.ROWID = message.handle_id
        LEFT JOIN chat_message_join ON chat_message_join.message_id = message.ROWID
        LEFT JOIN chat ON chat.ROWID = chat_message_join.chat_id
        WHERE message.ROWID > ? AND message.is_from_me = 0 AND message.is_read = 0
            AND IFNULL(chat.is_filtered, 0) < 2
        ORDER BY message.ROWID DESC LIMIT ?
        """

    /// The database.
    private let database: URL
    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults

    /// Creates a bridge.
    /// - Parameters:
    ///   - database: The database; nil means the user's own.
    ///   - defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(database: URL? = nil, defaultsSuiteName: String? = nil) {
        // The user's own, unless told otherwise.
        self.database =
            database
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Messages/chat.db")
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// New rows go to the write-ahead log first.
    public nonisolated var files: [URL] {
        // The log; its folder would also tell of every attachment.
        [URL(fileURLWithPath: database.path + "-wal"), database]
    }

    /// The number of the newest message.
    public func latestID() -> Int64? {
        // Switched off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return nil }
        // The highest; none yet counts as 0.
        return SQLiteReader.rows("SELECT MAX(ROWID) FROM message", in: database).map { $0.first?.first?.number ?? 0 }
    }

    /// What came from others after a number.
    /// - Parameter id: The number.
    public func news(after id: Int64) -> MessageNews? {
        // Switched off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return nil }
        // The newest few.
        guard let rows = SQLiteReader.rows(Self.query, [.integer(id), .integer(Self.limit)], in: database)
        else { return nil }
        // Turned around, each for what it is.
        let kinds = rows.reversed().compactMap(Self.parse)
        // Apart.
        return MessageNews(
            messages: kinds.compactMap { kind in
                // The messages.
                if case .message(let message) = kind { message } else { nil }
            },
            notices: kinds.compactMap { kind in
                // The rest.
                if case .notice(let id) = kind { id } else { nil }
            })
    }

    /// What a row is.
    enum Kind: Equatable {
        /// A message.
        case message(IncomingMessage)
        /// Something else that macOS is expected to have a banner for, with its number.
        case notice(Int64)
    }

    /// Makes sense of a row.
    /// - Parameter row: The columns of `query`.
    /// - Returns: What it is, or nil for what nobody is told about.
    static func parse(_ row: [SQLiteValue]) -> Kind? {
        // It has a number.
        guard row.count == 13, let id = row[0].number else { return nil }
        // A conversation with "Hide Alerts" stays quiet here too.
        guard !hidesAlerts(row[10].data) else { return nil }
        // A notice like "named the conversation".
        guard row[11].number == 0, let about = row[12].number else { return nil }
        // About another message: a reaction, or nothing to tell.
        guard about == 0 else { return reactions.contains(about) ? .notice(id) : nil }
        // A message has a sender and a conversation. Without them it can't be shown, and macOS's banner is all there is.
        guard let handle = row[1].string, let chatID = row[5].string else { return .notice(id) }
        // Newer versions of macOS often leave the plain text out.
        let raw = row[2].string ?? row[3].data.flatMap(AttributedBody.text) ?? ""
        // A placeholder character stands for each attachment.
        let text = raw.replacingOccurrences(of: "\u{FFFC}", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        // Whether there's a file.
        let hasAttachment = (row[4].number ?? 0) != 0
        // Nothing to show here, whatever it is; macOS's banner says something.
        guard !text.isEmpty || hasAttachment else { return .notice(id) }
        // Nanoseconds since macOS's reference date; seconds in databases from before macOS 10.13.
        let stamp = row[9].double ?? 0
        // As seconds.
        let seconds = stamp > 1_000_000_000_000 ? stamp / 1_000_000_000 : stamp
        // Together.
        return .message(
            IncomingMessage(
                id: id, handle: handle, text: text, hasAttachment: hasAttachment, chatID: chatID,
                groupName: row[6].number == groupStyle ? row[7].string ?? "" : nil,
                service: row[8].string ?? "iMessage", date: Date(timeIntervalSinceReferenceDate: seconds)))
    }

    /// Whether a conversation has its alerts turned off.
    /// - Parameter properties: What Messages remembers about it, a property list.
    private static func hidesAlerts(_ properties: Data?) -> Bool {
        // A dictionary.
        let list = properties.flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) }
        // The switch, stored as a number.
        return ((list as? [String: Any])?["ignoreAlertsFlag"] as? NSNumber)?.boolValue ?? false
    }
}

/// Finds the text in a message's `attributedBody`: an attributed string in the old "typed stream"
/// archive format, which only Objective-C classes that Apple has retired can read whole.
enum AttributedBody {
    /// The name of the class that holds the text.
    private static let marker = Data("NSString".utf8)
    /// Starts a run of text.
    private static let textMark: UInt8 = 0x2B
    /// How far after the class name the text starts at most.
    private static let reach = 16

    /// The text, or nil when there is none.
    /// - Parameter data: The archive.
    static func text(_ data: Data) -> String? {
        // The class name comes just before the text.
        guard let name = data.range(of: marker),
            // Then a few type marks, then the text's.
            let mark = data[name.upperBound...].prefix(reach).firstIndex(of: textMark)
        else { return nil }
        // The length follows.
        var index = data.index(after: mark)
        // One byte at least.
        guard index < data.endIndex else { return nil }
        // Short lengths are the byte itself; longer ones say how many bytes the length has.
        let first = data[index]
        // Past it.
        index = data.index(after: index)
        // How many bytes.
        let width = first == 0x81 ? 2 : first == 0x82 ? 4 : 0
        // Cut off.
        guard data.distance(from: index, to: data.endIndex) >= width else { return nil }
        // Least significant byte first.
        let length =
            width == 0
            ? Int(first)
            : data[index..<index + width].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        // Past it.
        index += width
        // Cut off.
        guard length > 0, data.distance(from: index, to: data.endIndex) >= length else { return nil }
        // The text.
        return String(bytes: data[index..<index + length], encoding: .utf8)
    }
}

/// Messages a test makes up.
public actor MemoryMessagesStore: MessagesStoreReading {
    /// What came in, oldest first; nil when it can't be read.
    private var list: [IncomingMessage]?
    /// The numbers of what came in and isn't a message, oldest first.
    private var notices: [Int64] = []

    /// Creates the double.
    /// - Parameter list: What came in.
    public init(_ list: [IncomingMessage]? = []) {
        // Kept.
        self.list = list
    }

    /// Nothing to watch.
    public nonisolated var files: [URL] {
        // None.
        []
    }

    /// Changes what came in.
    /// - Parameters:
    ///   - list: What came in.
    ///   - notices: The numbers of what came in and isn't a message, such as a reaction.
    public func set(_ list: [IncomingMessage]?, notices: [Int64] = []) {
        // Kept.
        self.list = list
        // Kept.
        self.notices = notices
    }

    /// The highest number.
    public func latestID() -> Int64? {
        // 0 without messages.
        list.map { ($0.map(\.id) + notices).max() ?? 0 }
    }

    /// Those after a number.
    /// - Parameter id: The number.
    public func news(after id: Int64) -> MessageNews? {
        // Later ones.
        list.map { list in MessageNews(messages: list.filter { $0.id > id }, notices: notices.filter { $0 > id }) }
    }
}
