// Foundation provides files and property lists.
import Foundation
// SQLite3 makes the test databases.
import SQLite3
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import SystemBridge

/// Reading macOS's notification list and Messages' database (NOTI-01, NOTI-04), on made-up copies.
@Suite("Notification and message stores")
struct StoreReadingTests {
    /// Makes a database in a new folder.
    /// - Parameter sql: What it's made of.
    private func makeDatabase(_ sql: String) throws -> URL {
        // A folder of its own.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stores-\(UUID().uuidString)")
        // Made.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The file.
        let file = folder.appendingPathComponent("db")
        // The connection.
        var connection: OpaquePointer?
        // Closed afterwards.
        defer { sqlite3_close_v2(connection) }
        // Opened.
        try #require(sqlite3_open(file.path, &connection) == SQLITE_OK)
        // Filled.
        try #require(sqlite3_exec(connection, sql, nil, nil, nil) == SQLITE_OK)
        // Where it is.
        return file
    }

    /// Bytes as SQL.
    private func hex(_ data: Data) -> String {
        // x'…'.
        "x'" + data.map { String(format: "%02x", $0) }.joined() + "'"
    }

    /// Every kind of value comes back, and values are never part of the query.
    @Test func readsValues() throws {
        // One row of everything.
        let file = try makeDatabase(
            "CREATE TABLE t (a, b, c, d, e); INSERT INTO t VALUES (1, 2.5, 'x', x'0102', NULL);")
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // Read.
        let rows = SQLiteReader.rows("SELECT * FROM t WHERE c = ?", [.text("x")], in: file)
        // As written.
        #expect(rows == [[.integer(1), .real(2.5), .text("x"), .blob(Data([1, 2])), .null]])
        // A value that looks like a query is only a value.
        #expect(SQLiteReader.rows("SELECT * FROM t WHERE c = ?", [.text("x' OR 1=1 --")], in: file) == [])
        // Writing is refused.
        #expect(SQLiteReader.rows("DELETE FROM t", in: file) == nil)
        // Still there.
        #expect(SQLiteReader.rows("SELECT COUNT(*) FROM t", in: file) == [[.integer(1)]])
        // Another table.
        #expect(SQLiteReader.rows("SELECT * FROM u", in: file) == nil)
        // No file, and none made by asking.
        let missing = file.deletingLastPathComponent().appendingPathComponent("missing")
        // Unreadable.
        #expect(SQLiteReader.rows("SELECT 1", in: missing) == nil)
        // Not made.
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    /// Notifications come back newest first, with their app and banner.
    @Test func readsNotifications() async throws {
        // What an app asked to show.
        func contents(_ title: String, _ body: String) throws -> Data {
            // As macOS keeps it.
            try PropertyListSerialization.data(
                fromPropertyList: ["app": "com.apple.mail", "req": ["titl": title, "subt": "Sub", "body": body]],
                format: .binary, options: 0)
        }
        // Its identifier.
        let banner = UUID()
        // As bytes.
        let bytes = withUnsafeBytes(of: banner.uuid) { Data($0) }
        // Three: a normal one, a silent one and a newer one.
        let file = try makeDatabase(
            """
            CREATE TABLE app (app_id INTEGER PRIMARY KEY, identifier TEXT);
            CREATE TABLE record (rec_id INTEGER PRIMARY KEY, app_id INTEGER, uuid BLOB, data BLOB, delivered_date REAL);
            INSERT INTO app VALUES (7, 'com.apple.mail');
            INSERT INTO record VALUES (1, 7, \(hex(bytes)), \(hex(try contents("Anna", "Lunch?"))), 100);
            INSERT INTO record VALUES (2, 7, x'00', \(hex(try contents("", ""))), 101);
            INSERT INTO record VALUES (3, 7, x'00', \(hex(try contents("Ben", "Hi"))), 102);
            INSERT INTO record VALUES (4, 7, x'00', x'00', 103);
            """)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // The bridge on it.
        let store = NotificationStoreBridge(database: file, defaultsSuiteName: "test.\(UUID().uuidString)")
        // Read.
        let list = try #require(await store.recent(10))
        // The silent and the broken one are left out.
        #expect(list.map(\.title) == ["Ben", "Anna"])
        // The banner on screen can be matched.
        #expect(list.last?.bannerID == banner.uuidString && list.last?.bundleID == "com.apple.mail")
        // The rest.
        #expect(list.last?.subtitle == "Sub" && list.last?.date == Date(timeIntervalSinceReferenceDate: 100))
        // Without permission.
        #expect(await NotificationStoreBridge(database: file.appendingPathExtension("no")).recent(10) == nil)
    }

    /// An entry says which request it answers and whether the app wanted a banner.
    @Test func readsTheRequest() throws {
        // What the bridge makes of a request with these fields.
        func parse(_ fields: [String: Any]) throws -> StoredNotification? {
            // Every one has words.
            let request = fields.merging(["titl": "Call nearby"]) { own, _ in own }
            // As macOS keeps it.
            let data = try PropertyListSerialization.data(
                fromPropertyList: ["app": "com.apple.FaceTime", "req": request], format: .binary, options: 0)
            // A row of the list.
            return NotificationStoreBridge.parse([
                .integer(1), .blob(Data()), .text("com.apple.FaceTime"), .blob(data), .real(100),
            ])
        }
        // Only for the lock screen and Notification Center, as FaceTime sends a call nearby.
        let quiet = try #require(try parse(["iden": "conversation-handoff-nearby", "dest": 6]))
        // Known by its name, and without a banner.
        #expect(quiet.requestID == "conversation-handoff-nearby" && !quiet.wantsBanner)
        // Everywhere, as most apps ask; a Focus doesn't change that.
        #expect(try parse(["iden": "message", "dest": 15])?.wantsBanner == true)
        // Only a banner.
        #expect(try parse(["dest": 1])?.wantsBanner == true)
        // An older way to send one, without a name or places.
        let old = try #require(try parse([:]))
        // No name, and a banner as always.
        #expect(old.requestID.isEmpty && old.wantsBanner)
    }

    /// Messages from others come back oldest first, and own ones don't. A reaction, or something that can't be shown, is
    /// only a number; what nobody is told about is left out.
    @Test func readsMessages() async throws {
        // A text only in the archive, as macOS 14 and later write it.
        let archive =
            Data([0x04, 0x0B]) + Data("streamtyped".utf8) + Data("NSString".utf8)
            + Data([0x01, 0x94, 0x84, 0x01, 0x2B, 0x05]) + Data("Hello".utf8) + Data([0x86])
        // A conversation whose alerts are hidden.
        let muted = try PropertyListSerialization.data(
            fromPropertyList: ["ignoreAlertsFlag": 1], format: .binary, options: 0)
        // A made-up copy.
        let file = try makeDatabase(
            """
            CREATE TABLE message (ROWID INTEGER PRIMARY KEY, text TEXT, attributedBody BLOB, handle_id INTEGER,
                cache_has_attachments INTEGER, service TEXT, date INTEGER, is_from_me INTEGER, item_type INTEGER,
                associated_message_type INTEGER, is_read INTEGER);
            CREATE TABLE handle (ROWID INTEGER PRIMARY KEY, id TEXT);
            CREATE TABLE chat (ROWID INTEGER PRIMARY KEY, guid TEXT, style INTEGER, display_name TEXT, properties BLOB,
                is_filtered INTEGER);
            CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
            INSERT INTO handle VALUES (1, 'anna@example.com');
            INSERT INTO chat VALUES (1, 'any;-;anna@example.com', 45, NULL, NULL, 0),
                (2, 'any;+;chat1', 43, 'Team', NULL, 1), (3, 'any;+;chat2', 43, 'Muted', \(hex(muted)), 0),
                (4, 'any;-;junk', 45, NULL, NULL, 2);
            INSERT INTO message VALUES (10, 'Old', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 0, 0);
            INSERT INTO message VALUES (11, NULL, \(hex(archive)), 1, 0, 'iMessage', 5000000000000, 0, 0, 0, 0);
            INSERT INTO message VALUES (12, 'Mine', NULL, 1, 0, 'iMessage', 5000000000000, 1, 0, 0, 0);
            INSERT INTO message VALUES (13, 'Loved', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 2000, 0);
            INSERT INTO message VALUES (14, char(65532), NULL, 1, 1, 'SMS', 5000000000000, 0, 0, 0, 0);
            INSERT INTO message VALUES (15, 'Muted', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 0, 0);
            INSERT INTO message VALUES (16, 'Read', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 0, 1);
            INSERT INTO message VALUES (17, 'Junk', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 0, 0);
            INSERT INTO message VALUES (18, 'Sticker', NULL, 1, 1, 'iMessage', 5000000000000, 0, 0, 1000, 0),
                (19, 'Not loved', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 3000, 0),
                (20, 'New name', NULL, 1, 0, 'iMessage', 5000000000000, 0, 2, 0, 0),
                (21, char(65532), NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 0, 0),
                (22, 'Nobody', NULL, 0, 0, 'iMessage', 5000000000000, 0, 0, 0, 0),
                (23, 'My heart', NULL, 1, 0, 'iMessage', 5000000000000, 1, 0, 2000, 0),
                (24, 'Muted heart', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 2000, 0),
                (25, 'Read heart', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 2000, 1),
                (26, 'Junk heart', NULL, 1, 0, 'iMessage', 5000000000000, 0, 0, 2000, 0);
            INSERT INTO chat_message_join VALUES (1, 10), (1, 11), (1, 12), (1, 13), (2, 14), (3, 15), (1, 16),
                (4, 17), (1, 18), (1, 19), (2, 20), (1, 21), (1, 22), (1, 23), (3, 24), (1, 25), (4, 26);
            """)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // The bridge on it.
        let store = MessagesStoreBridge(database: file, defaultsSuiteName: "test.\(UUID().uuidString)")
        // The newest.
        #expect(await store.latestID() == 26)
        // After the first.
        let news = try #require(await store.news(after: 10))
        // A heart, a sticker on a message, one with nothing in it, and one from nobody.
        #expect(news.notices == [13, 18, 21, 22])
        // The messages.
        let list = news.messages
        // The archived text, then the picture.
        #expect(list.map(\.text) == ["Hello", ""] && list.map(\.id) == [11, 14])
        // One person.
        #expect(list.first?.groupName == nil && list.first?.chatID == "any;-;anna@example.com")
        // A group.
        #expect(list.last?.groupName == "Team" && list.last?.hasAttachment == true && list.last?.service == "SMS")
        // Nanoseconds.
        #expect(list.first?.date == Date(timeIntervalSinceReferenceDate: 5_000))
        // Nothing but a sticker.
        #expect(await store.news(after: 17) == MessageNews(messages: [], notices: [18, 21, 22]))
        // Only what nobody is told about.
        #expect(await store.news(after: 22) == MessageNews(messages: []))
    }

    /// Long texts carry a longer length, and broken archives read as nothing.
    @Test func readsArchivedText() {
        // The start of every archive.
        let start = Data("NSString".utf8) + Data([0x01, 0x94, 0x84, 0x01, 0x2B])
        // 300 characters need two bytes.
        let long = String(repeating: "é", count: 150)
        // With its length.
        #expect(AttributedBody.text(start + Data([0x81, 0x2C, 0x01]) + Data(long.utf8)) == long)
        // Cut off.
        #expect(AttributedBody.text(start + Data([0x81, 0x2C, 0x01]) + Data("short".utf8)) == nil)
        // Cut off in the length.
        #expect(AttributedBody.text(start + Data([0x82, 0x2C])) == nil)
        // Cut off before it.
        #expect(AttributedBody.text(start) == nil)
        // Something else.
        #expect(AttributedBody.text(Data("nothing".utf8)) == nil)
    }

    /// The kill switches make both unreadable.
    @Test func killSwitches() async throws {
        // A private suite.
        let name = "test.\(UUID().uuidString)"
        // Opened.
        let defaults = try #require(UserDefaults(suiteName: name))
        // Removed afterwards.
        defer { defaults.removePersistentDomain(forName: name) }
        // Off.
        NotificationStoreBridge.killSwitch.setEngaged(true, in: defaults)
        // Off.
        MessagesStoreBridge.killSwitch.setEngaged(true, in: defaults)
        // An empty database, which could be read.
        let file = try makeDatabase("CREATE TABLE message (text TEXT);")
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // Nothing.
        #expect(await NotificationStoreBridge(database: file, defaultsSuiteName: name).recent(1) == nil)
        // Nothing.
        #expect(await MessagesStoreBridge(database: file, defaultsSuiteName: name).latestID() == nil)
    }

    /// A watched file tells once per burst, also after it's replaced.
    @MainActor @Test func watchesFiles() async throws {
        // A file.
        let file = try makeDatabase("CREATE TABLE t (a);")
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        // How often it changed.
        var count = 0
        // Watched, with one that isn't there.
        let watcher = FileWatcher([file, file.appendingPathExtension("no")]) { count += 1 }
        // The one that is.
        #expect(watcher.isWatching)
        // A burst.
        for number in 0..<3 { try Data([UInt8(number)]).write(to: file) }
        // Settled.
        for _ in 0..<100 where count == 0 { try await Task.sleep(for: .milliseconds(20)) }
        // Once.
        #expect(count == 1)
        // Stopped.
        watcher.cancel()
        // Nothing left.
        #expect(!watcher.isWatching)
    }
}
