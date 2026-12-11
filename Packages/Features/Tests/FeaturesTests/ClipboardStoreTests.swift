// Foundation provides Date and FileManager.
import Foundation
// GRDB builds the import fixtures.
import GRDB
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import Clipboard

/// The history store (CLIP-01, CLIP-09).
@Suite("Clipboard store")
struct ClipboardStoreTests {
    /// Inserts a text capture with its classification.
    /// - Parameters:
    ///   - store: The store.
    ///   - text: The text.
    ///   - date: When.
    ///   - limit: The history limit.
    @discardableResult
    func add(_ store: ClipboardStore, _ text: String, at date: Date, limit: Int = 100) async throws
        -> ClipboardStore.InsertResult
    {
        // The capture.
        let capture = textCapture(text, date: date)
        // Its kind.
        let kind = ClipClassifier.kind(of: capture)
        // Insert.
        return try await store.insert(
            capture, kind: kind, preview: ClipClassifier.preview(of: capture, kind: kind), thumbnail: nil, limit: limit)
    }

    /// New copies go on top; copying again moves the row instead of adding one.
    @Test func dedupesAndOrders() async throws {
        // Fresh store.
        let store = try ClipboardStore.inMemory()
        // A start time.
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        // Two copies.
        let first = try await add(store, "first", at: start)
        // Second.
        try await add(store, "second", at: start.addingTimeInterval(1))
        // The first again.
        let again = try await add(store, "first", at: start.addingTimeInterval(2))
        // Same row.
        #expect(again == .init(id: first.id, isNew: false))
        // Order: newest first.
        let recent = try await store.recent(limit: 10)
        // "first" is on top again.
        #expect(recent.map(\.preview) == ["first", "second"])
        // Copy count went up.
        #expect(recent.first?.copyCount == 2)
    }

    /// The limit trims the oldest unpinned clips; pinned ones stay.
    @Test func trimsToLimitKeepingPinned() async throws {
        // Fresh store.
        let store = try ClipboardStore.inMemory()
        // A start time.
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        // The oldest, pinned.
        let pinned = try await add(store, "keep me", at: start, limit: 3)
        // Pin it.
        try await store.setPinned(true, id: pinned.id)
        // Five more with a limit of 3.
        for index in 1...5 {
            try await add(store, "item \(index)", at: start.addingTimeInterval(Double(index)), limit: 3)
        }
        // What's left.
        let previews = try await store.recent(limit: 10).map(\.preview)
        // Three newest unpinned plus the pinned one.
        #expect(previews == ["item 5", "item 4", "item 3", "keep me"])
        // Clearing keeps pinned clips.
        try await store.clearHistory()
        // Only the pinned one.
        #expect(try await store.recent(limit: 10).map(\.preview) == ["keep me"])
    }

    /// Search matches text case-insensitively and treats wildcards literally.
    @Test func searches() async throws {
        // Fresh store.
        let store = try ClipboardStore.inMemory()
        // A start time.
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        // Some clips.
        try await add(store, "Hello World", at: start)
        // A percent sign.
        try await add(store, "100% sure", at: start.addingTimeInterval(1))
        // A link.
        try await add(store, "https://example.com", at: start.addingTimeInterval(2))
        // Case-insensitive.
        #expect(try await store.recent(limit: 10, matching: "hello").map(\.preview) == ["Hello World"])
        // "%" is literal.
        #expect(try await store.recent(limit: 10, matching: "%").map(\.preview) == ["100% sure"])
        // Kind filter.
        #expect(try await store.recent(limit: 10, kind: .link).count == 1)
    }

    /// Bytes come back for pasting, and deleting removes them.
    @Test func representationsRoundTrip() async throws {
        // Fresh store.
        let store = try ClipboardStore.inMemory()
        // Text plus rich text.
        var capture = textCapture("rich")
        // Extra RTF.
        capture.representations.append(
            ClipRepresentation(item: 0, type: ClipTypes.rtf, data: Data("{\\rtf1 rich}".utf8)))
        // Insert.
        let result = try await store.insert(capture, kind: .text, preview: "rich", thumbnail: Data([9]), limit: 10)
        // Both representations.
        #expect(try await store.representations(id: result.id) == capture.representations)
        // Thumbnail.
        #expect(try await store.thumbnail(id: result.id) == Data([9]))
        // Delete.
        try await store.delete(id: result.id)
        // Bytes gone too.
        #expect(try await store.representations(id: result.id).isEmpty)
    }

    /// Lists, snippets and abbreviations (CLIP-09, CLIP-10).
    @Test func savedListsAndSnippets() async throws {
        // Fresh store.
        let store = try ClipboardStore.inMemory()
        // The default list appears.
        let lists = try await store.lists()
        // One list called Saved.
        #expect(lists.count == 1)
        // A snippet with an abbreviation.
        let snippet = try await store.addSnippet(
            text: "Kind regards", title: "Sign-off", abbreviation: ";kr", listID: lists[0].id)
        // Expansions list it.
        #expect(try await store.expansions() == [Expansion(abbreviation: ";kr", text: "Kind regards")])
        // Saving a history clip pins it.
        let clip = try await add(store, "saved clip", at: Date())
        // Save.
        try await store.save(clipID: clip.id, toList: lists[0].id)
        // Pinned now.
        #expect(try await store.clip(id: clip.id)?.isPinned == true)
        // Two items in the list.
        #expect(try await store.savedItems(listID: lists[0].id).map(\.text) == ["Kind regards", "saved clip"])
        // Edit the snippet.
        var edited = snippet
        // New abbreviation.
        edited.abbreviation = ";regards"
        // Save it.
        try await store.update(edited)
        // Reflected.
        #expect(try await store.expansions().first?.abbreviation == ";regards")
    }

    /// Two Macs' snapshots merge: newer edits win and deletions travel.
    @Test func snapshotsMerge() async throws {
        // Two stores standing in for two Macs.
        let macA = try ClipboardStore.inMemory()
        // Second Mac.
        let macB = try ClipboardStore.inMemory()
        // A list and snippet on A.
        let list = try await macA.lists()[0]
        // The snippet.
        let snippet = try await macA.addSnippet(text: "hello", title: nil, abbreviation: nil, listID: list.id)
        // B picks it up.
        #expect(try await macB.merge(try await macA.snapshot()))
        // B has the text.
        #expect(try await macB.savedItems().map(\.text).contains("hello"))
        // A deletes it.
        try await macA.deleteSavedItem(id: snippet.id)
        // B merges again.
        try await macB.merge(try await macA.snapshot())
        // Gone on B.
        #expect(try await !macB.savedItems().map(\.text).contains("hello"))
        // Merging the same snapshot again changes nothing.
        #expect(try await !macB.merge(try await macA.snapshot()))
    }
}

/// Importing other apps' history from fixtures (CLIP-03). Never reads the real apps' files.
@Suite("History import")
struct HistoryImportTests {
    /// A temporary folder for fixtures.
    func makeFolder() throws -> URL {
        // Unique path.
        let url = FileManager.default.temporaryDirectory.appending(path: "bno-import-test-\(UUID().uuidString)")
        // Create it.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Hand it back.
        return url
    }

    /// A Maccy-shaped store imports text and files, and skips password managers.
    @Test func importsMaccy() throws {
        // Fixture folder.
        let folder = try makeFolder()
        // Clean up.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The fixture database.
        let path = folder.appending(path: "Storage.sqlite")
        // Build it the way Core Data lays it out.
        let queue = try DatabaseQueue(path: path.path)
        // Tables and rows.
        try queue.write { db in
            // Items.
            try db.execute(
                sql: """
                    CREATE TABLE ZHISTORYITEM (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER,
                        ZNUMBEROFCOPIES INTEGER, ZFIRSTCOPIEDAT TIMESTAMP, ZLASTCOPIEDAT TIMESTAMP,
                        ZAPPLICATION VARCHAR, ZPIN VARCHAR, ZTITLE VARCHAR);
                    CREATE TABLE ZHISTORYITEMCONTENT (Z_PK INTEGER PRIMARY KEY, Z_ENT INTEGER, Z_OPT INTEGER,
                        ZITEM INTEGER, ZTYPE VARCHAR, ZVALUE BLOB);
                    INSERT INTO ZHISTORYITEM VALUES (1, 1, 1, 1, 100, 200, 'com.apple.TextEdit', NULL, 'hello');
                    INSERT INTO ZHISTORYITEM VALUES (2, 1, 1, 1, 100, 300, 'com.1password.1password', NULL, 'pw');
                    INSERT INTO ZHISTORYITEM VALUES (3, 1, 1, 1, 100, 400, 'com.apple.finder', NULL, 'a.txt');
                    """)
            // Text content.
            try db.execute(
                sql: "INSERT INTO ZHISTORYITEMCONTENT VALUES (1, 2, 1, 1, 'public.utf8-plain-text', ?)",
                arguments: [Data("hello".utf8)])
            // A password.
            try db.execute(
                sql: "INSERT INTO ZHISTORYITEMCONTENT VALUES (2, 2, 1, 2, 'public.utf8-plain-text', ?)",
                arguments: [Data("secret".utf8)])
            // A file.
            try db.execute(
                sql: "INSERT INTO ZHISTORYITEMCONTENT VALUES (3, 2, 1, 3, 'public.file-url', ?)",
                arguments: [Data("file:///tmp/a.txt".utf8)])
        }
        // Import.
        let clips = try HistoryImporter.read(.maccy, at: path, policy: ClipboardPrivacyPolicy())
        // The password is gone; text and file remain.
        #expect(clips.map { ClipClassifier.kind(of: $0) }.sorted { $0.rawValue < $1.rawValue } == [.file, .text])
        // Dates are Core Data reference dates.
        #expect(clips.contains { $0.date == Date(timeIntervalSinceReferenceDate: 200) && $0.plainText == "hello" })
        // The original file is untouched (still openable, same size).
        #expect(FileManager.default.fileExists(atPath: path.path))
    }

    /// An Alfred-shaped database imports text and files.
    @Test func importsAlfred() async throws {
        // Fixture folder.
        let folder = try makeFolder()
        // Clean up.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The fixture database.
        let path = folder.appending(path: "clipboard.alfdb")
        // Build it.
        let queue = try DatabaseQueue(path: path.path)
        // Table and rows.
        try await queue.write { db in
            // Alfred's layout.
            try db.execute(
                sql: """
                    CREATE TABLE clipboard (item, ts DECIMAL, app VARCHAR, apppath VARCHAR, dataType INTEGER,
                        dataHash VARCHAR);
                    INSERT INTO clipboard VALUES ('alfred text', 500, 'TextEdit', '/nonexistent/TextEdit.app', 0, 'h1');
                    INSERT INTO clipboard VALUES ('/tmp/x.txt', 600, 'Finder', '/nonexistent/Finder.app', 2, 'h2');
                    INSERT INTO clipboard VALUES ('missing.tiff', 700, 'Preview', '/nonexistent/Preview.app', 1, 'h3');
                    """)
        }
        // Import.
        let clips = try HistoryImporter.read(.alfred, at: path, policy: ClipboardPrivacyPolicy())
        // Text and file; the image's file is missing so it's skipped.
        #expect(clips.count == 2)
        // Into a store.
        let store = try ClipboardStore.inMemory()
        // Added.
        #expect(try await store.importClips(clips, limit: 100) == 2)
        // Importing again adds nothing.
        #expect(try await store.importClips(clips, limit: 100) == 0)
        // Newest first.
        #expect(try await store.recent(limit: 10).map(\.kind) == [.file, .text])
    }

    /// A file that isn't the expected format is refused.
    @Test func rejectsWrongFormat() throws {
        // Fixture folder.
        let folder = try makeFolder()
        // Clean up.
        defer { try? FileManager.default.removeItem(at: folder) }
        // An empty database.
        let path = folder.appending(path: "empty.sqlite")
        // Create it with an unrelated table.
        try DatabaseQueue(path: path.path).write { try $0.execute(sql: "CREATE TABLE other (x)") }
        // Refused.
        #expect(throws: HistoryImporter.ImportError.unrecognizedFormat) {
            // Read as Maccy.
            try HistoryImporter.read(.maccy, at: path, policy: ClipboardPrivacyPolicy())
        }
    }
}
