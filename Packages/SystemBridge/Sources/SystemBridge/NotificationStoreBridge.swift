// Foundation provides property lists and files.
import Foundation

/// A notification macOS has delivered, from its own list.
public struct StoredNotification: Identifiable, Equatable, Sendable {
    /// Its number; later ones are higher.
    public let id: Int64
    /// The identifier its banner has on screen.
    public let bannerID: String
    /// The app's bundle ID.
    public let bundleID: String
    /// The first line.
    public let title: String
    /// The second line, or empty.
    public let subtitle: String
    /// The text, or empty.
    public let body: String
    /// When it came.
    public let date: Date
    /// The name the app gave it, or empty. When an app asks again under the same name, macOS takes the
    /// old entry out and makes a new one, with a new number and a new banner identifier.
    public let requestID: String
    /// Whether the app wanted a banner; without one it's only on the lock screen and in Notification
    /// Center. What a Focus silences did want one.
    public let wantsBanner: Bool

    /// Creates a notification.
    public init(
        id: Int64, bannerID: String, bundleID: String, title: String, subtitle: String = "", body: String = "",
        date: Date, requestID: String = "", wantsBanner: Bool = true
    ) {
        // Kept.
        self.id = id
        // Kept.
        self.bannerID = bannerID
        // Kept.
        self.bundleID = bundleID
        // Kept.
        self.title = title
        // Kept.
        self.subtitle = subtitle
        // Kept.
        self.body = body
        // Kept.
        self.date = date
        // Kept.
        self.requestID = requestID
        // Kept.
        self.wantsBanner = wantsBanner
    }
}

/// Reads the notifications macOS has delivered.
public protocol NotificationStoreReading: Sendable {
    /// The newest notifications, newest first; nil when the list can't be read.
    /// - Parameter limit: At most this many.
    func recent(_ limit: Int) async -> [StoredNotification]?
    /// The files to watch for new ones.
    var files: [URL] { get }
}

/// Reads macOS's notification database, which needs Full Disk Access (NOTI-01). It holds what
/// Notification Center lists, including what came quietly during a Focus.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.NotificationStore.disabled -bool YES`.
public actor NotificationStoreBridge: NotificationStoreReading {
    /// The shared instance.
    public static let shared = NotificationStoreBridge()
    /// The bridge's kill switch (`SystemBridge.NotificationStore.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "NotificationStore")
    /// The newest rows with their app's bundle ID.
    private static let query = """
        SELECT record.rec_id, record.uuid, app.identifier, record.data, record.delivered_date
        FROM record JOIN app ON app.app_id = record.app_id
        ORDER BY record.rec_id DESC LIMIT ?
        """
    /// The bit for a banner among the places an app wants a notification in (`UNNotificationRequest`'s
    /// destinations). The lock screen is 2, Notification Center 4, CarPlay 8; 15 is the usual.
    private static let bannerPlace = 1

    /// The database.
    private let database: URL
    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults

    /// Creates a bridge.
    /// - Parameters:
    ///   - database: The database; nil means macOS's own.
    ///   - defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(database: URL? = nil, defaultsSuiteName: String? = nil) {
        // macOS's own, unless told otherwise.
        self.database = database ?? Self.systemDatabase()
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Where macOS keeps it: in a group container since macOS 15, before that in the user's cache folder.
    static func systemDatabase() -> URL {
        // Since macOS 15.
        if #available(macOS 15, *) {
            // In the home folder.
            return FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
        }
        // The per-user folder next to the temporary one.
        return FileManager.default.temporaryDirectory.deletingLastPathComponent()
            .appendingPathComponent("0/com.apple.notificationcenter/db2/db")
    }

    /// New rows go to the write-ahead log first.
    public nonisolated var files: [URL] {
        // The log, and the folder for when the log is made anew.
        [URL(fileURLWithPath: database.path + "-wal"), database.deletingLastPathComponent()]
    }

    /// The newest notifications, newest first; nil when the list can't be read.
    /// - Parameter limit: At most this many.
    public func recent(_ limit: Int) -> [StoredNotification]? {
        // Switched off.
        guard !Self.killSwitch.isEngaged(in: defaults) else { return nil }
        // Read; rows that make no sense are left out.
        return SQLiteReader.rows(Self.query, [.integer(Int64(limit))], in: database)?.compactMap(Self.parse)
    }

    /// Makes sense of a row.
    /// - Parameter row: The columns of `query`.
    static func parse(_ row: [SQLiteValue]) -> StoredNotification? {
        // Its number, app and contents, a binary property list.
        guard row.count == 5, let id = row[0].number, let bundleID = row[2].string, let data = row[3].data,
            let contents = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            // What the app asked to show.
            let request = contents["req"] as? [String: Any]
        else { return nil }
        // The first line.
        let title = text(request["titl"])
        // The text.
        let body = text(request["body"])
        // Silent ones have neither.
        guard !title.isEmpty || !body.isEmpty else { return nil }
        // Its identifier, 16 bytes.
        let bannerID = row[1].data.flatMap(uuid)?.uuidString ?? ""
        // When it came, from macOS's reference date; else now.
        let seconds = row[4].double ?? (contents["date"] as? Double) ?? Date.timeIntervalSinceReferenceDate
        // The places the app wants it in; one that names none gets a banner as always.
        let places = request["dest"] as? Int ?? bannerPlace
        // Together.
        return StoredNotification(
            id: id, bannerID: bannerID, bundleID: bundleID, title: title, subtitle: text(request["subt"]), body: body,
            date: Date(timeIntervalSinceReferenceDate: seconds), requestID: request["iden"] as? String ?? "",
            wantsBanner: places & bannerPlace != 0)
    }

    /// The text in a field: plain, or a list with the format first and its values after it.
    /// - Parameter value: The field.
    private static func text(_ value: Any?) -> String {
        // Usually plain.
        if let plain = value as? String { return plain }
        // Localized by the system from a format.
        if let list = value as? [Any], let format = list.first as? String { return format }
        // Nothing.
        return ""
    }

    /// Reads 16 bytes as a UUID.
    /// - Parameter data: The bytes.
    private static func uuid(_ data: Data) -> UUID? {
        // Exactly 16.
        guard data.count == 16 else { return nil }
        // As they are.
        return data.withUnsafeBytes { UUID(uuid: $0.loadUnaligned(as: uuid_t.self)) }
    }
}

/// Stored notifications a test makes up.
public actor MemoryNotificationStore: NotificationStoreReading {
    /// What's stored, newest first; nil when it can't be read.
    private var list: [StoredNotification]?

    /// Creates the double.
    /// - Parameter list: What's stored.
    public init(_ list: [StoredNotification]? = []) {
        // Kept.
        self.list = list
    }

    /// Nothing to watch.
    public nonisolated var files: [URL] {
        // None.
        []
    }

    /// Changes what's stored.
    /// - Parameter list: What's stored.
    public func set(_ list: [StoredNotification]?) {
        // Kept.
        self.list = list
    }

    /// The newest.
    /// - Parameter limit: At most this many.
    public func recent(_ limit: Int) -> [StoredNotification]? {
        // Cut.
        list.map { Array($0.prefix(limit)) }
    }
}
