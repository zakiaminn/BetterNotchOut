// Foundation provides URL and Date.
import Foundation
// GRDB provides the SQLite database.
import GRDB

/// Clipboard history, saved lists and snippets in SQLite (CLIP-01, CLIP-09), through GRDB (PRD §8.4).
///
/// Every call is async and runs on GRDB's own queues, never the main thread, so image bytes never
/// pass through the UI thread. The store is `Sendable`: GRDB serializes writes and allows
/// concurrent reads.
final class ClipboardStore: Sendable {
    /// The database (a pool on disk, a queue in memory for tests).
    let writer: any DatabaseWriter

    /// What an insert did.
    struct InsertResult: Sendable, Equatable {
        /// The clip's row ID.
        var id: Int64
        /// False when the same content was already there and was moved to the top instead.
        var isNew: Bool
    }

    /// Opens (creating if needed) the store at a file URL.
    /// - Parameter url: The database file.
    static func open(at url: URL) throws -> ClipboardStore {
        // Make the folder.
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Default configuration.
        var configuration = Configuration()
        // Name the queues for debugging.
        configuration.label = "clipboard"
        // WAL pool: reads don't wait on writes.
        let pool = try DatabasePool(path: url.path, configuration: configuration)
        // Migrate and wrap.
        return try ClipboardStore(writer: pool)
    }

    /// An empty in-memory store, for tests.
    static func inMemory() throws -> ClipboardStore {
        // A memory-only queue.
        try ClipboardStore(writer: DatabaseQueue())
    }

    /// Wraps a database and brings its schema up to date.
    /// - Parameter writer: The database.
    init(writer: any DatabaseWriter) throws {
        // Keep it.
        self.writer = writer
        // Create or update the tables.
        try Self.migrator.migrate(writer)
    }

    /// The schema, one migration per version. Never edit a shipped migration; add a new one.
    private static var migrator: DatabaseMigrator {
        // Empty migrator.
        var migrator = DatabaseMigrator()
        // Version 1.
        migrator.registerMigration("v1") { db in
            // One row per distinct copy.
            try db.create(table: "clip") { table in
                // Row ID.
                table.autoIncrementedPrimaryKey("id")
                // ClipKind raw value.
                table.column("kind", .text).notNull()
                // List text.
                table.column("preview", .text).notNull()
                // Full plain text (or file paths, one per line), for search and actions.
                table.column("text", .text)
                // Content fingerprint; one row per content.
                table.column("contentHash", .text).notNull().unique()
                // Source app.
                table.column("sourceBundleID", .text)
                // First copied.
                table.column("createdAt", .double).notNull()
                // Last copied or pasted.
                table.column("copiedAt", .double).notNull().indexed()
                // Copy count.
                table.column("copyCount", .integer).notNull().defaults(to: 1)
                // Pinned clips survive trimming and clearing.
                table.column("isPinned", .boolean).notNull().defaults(to: false)
                // Small downsampled picture for image clips.
                table.column("thumbnail", .blob)
                // Fetched page title for links.
                table.column("linkTitle", .text)
            }
            // The bytes of each clip, per pasteboard item and type.
            try db.create(table: "representation") { table in
                // Owning clip; deleted with it.
                table.column("clipID", .integer).notNull().references("clip", onDelete: .cascade)
                // Pasteboard item index.
                table.column("item", .integer).notNull()
                // Type identifier.
                table.column("type", .text).notNull()
                // Bytes.
                table.column("data", .blob).notNull()
                // One row per clip, item and type.
                table.primaryKey(["clipID", "item", "type"])
            }
            // Saved lists.
            try db.create(table: "savedList") { table in
                // Row ID.
                table.autoIncrementedPrimaryKey("id")
                // Sync identity.
                table.column("uuid", .text).notNull().unique()
                // Name.
                table.column("name", .text).notNull()
                // Order.
                table.column("position", .integer).notNull().defaults(to: 0)
                // Last change.
                table.column("modifiedAt", .double).notNull()
            }
            // Saved items and snippets.
            try db.create(table: "savedItem") { table in
                // Row ID.
                table.autoIncrementedPrimaryKey("id")
                // Sync identity.
                table.column("uuid", .text).notNull().unique()
                // Owning list; deleted with it.
                table.column("listID", .integer).notNull().references("savedList", onDelete: .cascade)
                // Optional title.
                table.column("title", .text)
                // Text.
                table.column("text", .text).notNull()
                // Optional abbreviation for text expansion.
                table.column("abbreviation", .text)
                // Optional history clip for images and files; cleared if the clip goes.
                table.column("clipID", .integer).references("clip", onDelete: .setNull)
                // Order.
                table.column("position", .integer).notNull().defaults(to: 0)
                // Last change.
                table.column("modifiedAt", .double).notNull()
            }
            // Deletions, so they sync.
            try db.create(table: "tombstone") { table in
                // Deleted identity.
                table.column("uuid", .text).primaryKey()
                // When.
                table.column("deletedAt", .double).notNull()
            }
        }
        // Done.
        return migrator
    }

    // MARK: - History

    /// Adds a copy, or moves the same content to the top; then trims to `limit` unpinned clips.
    /// - Parameters:
    ///   - capture: The copy.
    ///   - kind: Its kind.
    ///   - preview: Its list text.
    ///   - thumbnail: A small picture for images.
    ///   - limit: How many unpinned clips to keep.
    func insert(
        _ capture: ClipCapture, kind: ClipKind, preview: String, thumbnail: Data?, limit: Int
    ) async throws -> InsertResult {
        // The fingerprint.
        let hash = capture.contentHash
        // Searchable text: the plain text, or file paths one per line.
        let text = capture.plainText ?? capture.fileURLs.map(\.path).nilIfEmpty?.joined(separator: "\n")
        // All in one transaction.
        return try await writer.write { db in
            // Already there?
            if let existing = try Int64.fetchOne(
                db, sql: "SELECT id FROM clip WHERE contentHash = ?", arguments: [hash])
            {
                // Move it to the top and count the copy.
                try db.execute(
                    sql: "UPDATE clip SET copiedAt = ?, copyCount = copyCount + 1 WHERE id = ?",
                    arguments: [capture.date.timeIntervalSinceReferenceDate, existing])
                // Not new.
                return InsertResult(id: existing, isNew: false)
            }
            // A new row.
            try db.execute(
                sql: """
                    INSERT INTO clip (kind, preview, text, contentHash, sourceBundleID, createdAt, copiedAt, thumbnail)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    kind.rawValue, preview, text, hash, capture.sourceBundleID,
                    capture.date.timeIntervalSinceReferenceDate, capture.date.timeIntervalSinceReferenceDate,
                    thumbnail,
                ])
            // Its ID.
            let id = db.lastInsertedRowID
            // Its bytes.
            for representation in capture.representations {
                // One row per representation (duplicates of the same item and type are ignored).
                try db.execute(
                    sql: "INSERT OR IGNORE INTO representation (clipID, item, type, data) VALUES (?, ?, ?, ?)",
                    arguments: [id, representation.item, representation.type, representation.data])
            }
            // Keep the history bounded.
            try Self.trim(db, limit: limit)
            // New.
            return InsertResult(id: id, isNew: true)
        }
    }

    /// Deletes the oldest unpinned clips beyond `limit`.
    /// - Parameters:
    ///   - db: An open write transaction.
    ///   - limit: How many unpinned clips to keep.
    private static func trim(_ db: Database, limit: Int) throws {
        // Unpinned clips outside the newest `limit` go; representations cascade.
        try db.execute(
            sql: """
                DELETE FROM clip WHERE isPinned = 0 AND id NOT IN (
                    SELECT id FROM clip WHERE isPinned = 0 ORDER BY copiedAt DESC, id DESC LIMIT ?)
                """,
            arguments: [max(limit, 0)])
    }

    /// Trims to a new limit (after the user lowers it).
    /// - Parameter limit: How many unpinned clips to keep.
    func trim(limit: Int) async throws {
        // One transaction.
        try await writer.write { db in
            // Trim.
            try Self.trim(db, limit: limit)
        }
    }

    /// Moves a clip to the top (after it's pasted from history).
    /// - Parameters:
    ///   - id: The clip.
    ///   - date: The paste time.
    func bump(id: Int64, date: Date = Date()) async throws {
        // One statement.
        try await writer.write { db in
            // New time.
            try db.execute(
                sql: "UPDATE clip SET copiedAt = ? WHERE id = ?", arguments: [date.timeIntervalSinceReferenceDate, id])
        }
    }

    /// The newest clips, optionally filtered.
    /// - Parameters:
    ///   - limit: At most this many.
    ///   - query: Text to look for (case-insensitive for Latin letters), or nil for all.
    ///   - kind: Only this kind, or nil for all.
    ///   - pinnedOnly: Only pinned clips.
    func recent(
        limit: Int, matching query: String? = nil, kind: ClipKind? = nil, pinnedOnly: Bool = false
    ) async throws -> [ClipSummary] {
        // Conditions and their arguments.
        var conditions: [String] = []
        // The arguments in order.
        var arguments: StatementArguments = []
        // Search.
        if let query = query?.trimmingCharacters(in: .whitespaces), !query.isEmpty {
            // LIKE pattern with wildcards escaped.
            let pattern = "%" + Self.escapeLike(query) + "%"
            // In the text or the preview (file names).
            conditions.append("(text LIKE ? ESCAPE '\\' OR preview LIKE ? ESCAPE '\\' OR linkTitle LIKE ? ESCAPE '\\')")
            // Three uses.
            arguments += [pattern, pattern, pattern]
        }
        // Kind filter.
        if let kind {
            // Exact kind.
            conditions.append("kind = ?")
            // Its raw value.
            arguments += [kind.rawValue]
        }
        // Pinned filter.
        if pinnedOnly { conditions.append("isPinned = 1") }
        // WHERE clause, if any.
        let whereClause = conditions.isEmpty ? "" : "WHERE " + conditions.joined(separator: " AND ")
        // The limit.
        arguments += [limit]
        // The query.
        let sql = """
            SELECT id, kind, preview, text, sourceBundleID, createdAt, copiedAt, copyCount, isPinned, linkTitle
            FROM clip \(whereClause) ORDER BY copiedAt DESC, id DESC LIMIT ?
            """
        // Frozen arguments for the closure.
        let statementArguments = arguments
        // Read.
        return try await writer.read { db in
            // Map each row.
            try Row.fetchAll(db, sql: sql, arguments: statementArguments).map(Self.summary)
        }
    }

    /// One clip's summary.
    /// - Parameter id: The clip.
    func clip(id: Int64) async throws -> ClipSummary? {
        // Read.
        try await writer.read { db in
            // The row, if it exists.
            try Row.fetchOne(
                db,
                sql: """
                    SELECT id, kind, preview, text, sourceBundleID, createdAt, copiedAt, copyCount, isPinned, linkTitle
                    FROM clip WHERE id = ?
                    """, arguments: [id]
            ).map(Self.summary)
        }
    }

    /// Builds a summary from a row.
    /// - Parameter row: A row with the summary columns.
    private static func summary(_ row: Row) -> ClipSummary {
        // Each column.
        ClipSummary(
            id: row["id"], kind: ClipKind(rawValue: row["kind"]) ?? .text, preview: row["preview"], text: row["text"],
            sourceBundleID: row["sourceBundleID"],
            createdAt: Date(timeIntervalSinceReferenceDate: row["createdAt"]),
            copiedAt: Date(timeIntervalSinceReferenceDate: row["copiedAt"]), copyCount: row["copyCount"],
            isPinned: row["isPinned"], linkTitle: row["linkTitle"])
    }

    /// Escapes `%`, `_` and `\` for a LIKE pattern.
    /// - Parameter text: The literal text.
    static func escapeLike(_ text: String) -> String {
        // Backslash first, then the wildcards.
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    /// A clip's bytes, for pasting it.
    /// - Parameter id: The clip.
    func representations(id: Int64) async throws -> [ClipRepresentation] {
        // Read.
        try await writer.read { db in
            // In item and type order.
            try Row.fetchAll(
                db, sql: "SELECT item, type, data FROM representation WHERE clipID = ? ORDER BY item, rowid",
                arguments: [id]
            ).map { row in
                // Build each.
                ClipRepresentation(item: row["item"], type: row["type"], data: row["data"])
            }
        }
    }

    /// A clip's thumbnail.
    /// - Parameter id: The clip.
    func thumbnail(id: Int64) async throws -> Data? {
        // Read one column.
        try await writer.read { db in
            // The blob, or nil.
            try Data.fetchOne(db, sql: "SELECT thumbnail FROM clip WHERE id = ?", arguments: [id])
        }
    }

    /// Pins or unpins a clip.
    /// - Parameters:
    ///   - pinned: The new state.
    ///   - id: The clip.
    func setPinned(_ pinned: Bool, id: Int64) async throws {
        // One statement.
        try await writer.write { db in
            // Set it.
            try db.execute(sql: "UPDATE clip SET isPinned = ? WHERE id = ?", arguments: [pinned, id])
        }
    }

    /// Stores a fetched page title for a link (CLIP-06).
    /// - Parameters:
    ///   - title: The title.
    ///   - id: The clip.
    func setLinkTitle(_ title: String?, id: Int64) async throws {
        // One statement.
        try await writer.write { db in
            // Set it.
            try db.execute(sql: "UPDATE clip SET linkTitle = ? WHERE id = ?", arguments: [title, id])
        }
    }

    /// Stores a fetched link preview (CLIP-06): the title, and the icon as the clip's thumbnail.
    /// - Parameters:
    ///   - preview: The preview.
    ///   - id: The clip.
    func setLinkPreview(_ preview: LinkPreview, id: Int64) async throws {
        // One statement.
        try await writer.write { db in
            // Title and icon; keep an existing icon if none came back.
            try db.execute(
                sql: "UPDATE clip SET linkTitle = ?, thumbnail = COALESCE(?, thumbnail) WHERE id = ?",
                arguments: [preview.title, preview.icon, id])
        }
    }

    /// Deletes one clip.
    /// - Parameter id: The clip.
    func delete(id: Int64) async throws {
        // One statement; representations cascade.
        try await writer.write { db in
            // Delete it.
            try db.execute(sql: "DELETE FROM clip WHERE id = ?", arguments: [id])
        }
    }

    /// Deletes every unpinned clip. Pinned and saved clips stay.
    /// - Returns: How many were deleted.
    @discardableResult
    func clearHistory() async throws -> Int {
        // One transaction.
        try await writer.write { db in
            // Delete them.
            try db.execute(sql: "DELETE FROM clip WHERE isPinned = 0")
            // How many.
            return db.changesCount
        }
    }

    /// How many clips there are.
    func count() async throws -> Int {
        // Read.
        try await writer.read { db in
            // Count rows.
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM clip") ?? 0
        }
    }

    /// Adds clips from another app's history (CLIP-03), keeping their dates; duplicates are skipped.
    /// - Parameters:
    ///   - clips: The imported clips, any order.
    ///   - limit: The history limit to trim to afterwards.
    /// - Returns: How many were added.
    func importClips(_ clips: [ClipCapture], limit: Int) async throws -> Int {
        // Classified outside the transaction.
        let prepared = clips.map { capture -> (ClipCapture, ClipKind, String) in
            // Kind.
            let kind = ClipClassifier.kind(of: capture)
            // Preview.
            return (capture, kind, ClipClassifier.preview(of: capture, kind: kind))
        }
        // One transaction.
        return try await writer.write { db in
            // Count added rows.
            var added = 0
            // Oldest first, so copiedAt order matches.
            for (capture, kind, preview) in prepared.sorted(by: { $0.0.date < $1.0.date }) {
                // The fingerprint.
                let hash = capture.contentHash
                // Skip duplicates.
                guard try Int64.fetchOne(db, sql: "SELECT id FROM clip WHERE contentHash = ?", arguments: [hash]) == nil
                else { continue }
                // Searchable text.
                let text = capture.plainText ?? capture.fileURLs.map(\.path).nilIfEmpty?.joined(separator: "\n")
                // The row.
                try db.execute(
                    sql: """
                        INSERT INTO clip (kind, preview, text, contentHash, sourceBundleID, createdAt, copiedAt)
                        VALUES (?, ?, ?, ?, ?, ?, ?)
                        """,
                    arguments: [
                        kind.rawValue, preview, text, hash, capture.sourceBundleID,
                        capture.date.timeIntervalSinceReferenceDate, capture.date.timeIntervalSinceReferenceDate,
                    ])
                // Its ID.
                let id = db.lastInsertedRowID
                // Its bytes.
                for representation in capture.representations {
                    // Store each.
                    try db.execute(
                        sql: "INSERT OR IGNORE INTO representation (clipID, item, type, data) VALUES (?, ?, ?, ?)",
                        arguments: [id, representation.item, representation.type, representation.data])
                }
                // Count it.
                added += 1
            }
            // Respect the limit.
            try Self.trim(db, limit: limit)
            // Done.
            return added
        }
    }

    // MARK: - Saved lists and snippets

    /// Every saved list, in order; creates "Saved" the first time.
    func lists() async throws -> [SavedList] {
        // A write, because the first call creates the default list.
        try await writer.write { db in
            // Make the default list if there are none.
            if try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM savedList") == 0 {
                // Insert it.
                try Self.insertList(db, name: String(localized: "Saved", bundle: .module), position: 0)
            }
            // All lists.
            return try Row.fetchAll(db, sql: "SELECT * FROM savedList ORDER BY position, id").map(Self.list)
        }
    }

    /// Inserts a list.
    /// - Parameters:
    ///   - db: An open write transaction.
    ///   - name: The name.
    ///   - position: The order.
    ///   - uuid: The sync identity (a new one by default).
    ///   - modifiedAt: The change time.
    @discardableResult
    private static func insertList(
        _ db: Database, name: String, position: Int, uuid: String = UUID().uuidString, modifiedAt: Date = Date()
    ) throws -> Int64 {
        // Insert.
        try db.execute(
            sql: "INSERT INTO savedList (uuid, name, position, modifiedAt) VALUES (?, ?, ?, ?)",
            arguments: [uuid, name, position, modifiedAt.timeIntervalSinceReferenceDate])
        // Its ID.
        return db.lastInsertedRowID
    }

    /// Builds a list from a row.
    /// - Parameter row: A savedList row.
    private static func list(_ row: Row) -> SavedList {
        // Each column.
        SavedList(
            id: row["id"], uuid: row["uuid"], name: row["name"], position: row["position"],
            modifiedAt: Date(timeIntervalSinceReferenceDate: row["modifiedAt"]))
    }

    /// Creates a list at the end.
    /// - Parameter name: Its name.
    func createList(name: String) async throws -> SavedList {
        // One transaction.
        try await writer.write { db in
            // After the last one.
            let position = try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM savedList") ?? 0
            // Insert.
            let id = try Self.insertList(db, name: name, position: position)
            // Read it back.
            return try Row.fetchOne(db, sql: "SELECT * FROM savedList WHERE id = ?", arguments: [id]).map(Self.list)
                ?? SavedList(id: id, uuid: "", name: name, position: position, modifiedAt: Date())
        }
    }

    /// Renames a list.
    /// - Parameters:
    ///   - id: The list.
    ///   - name: The new name.
    func renameList(id: Int64, name: String) async throws {
        // One statement.
        try await writer.write { db in
            // Rename and stamp.
            try db.execute(
                sql: "UPDATE savedList SET name = ?, modifiedAt = ? WHERE id = ?",
                arguments: [name, Date().timeIntervalSinceReferenceDate, id])
        }
    }

    /// Deletes a list and its items, leaving tombstones so the deletion syncs.
    /// - Parameter id: The list.
    func deleteList(id: Int64) async throws {
        // One transaction.
        try await writer.write { db in
            // The identities going away.
            let uuids =
                try String.fetchAll(db, sql: "SELECT uuid FROM savedItem WHERE listID = ?", arguments: [id])
                + String.fetchAll(db, sql: "SELECT uuid FROM savedList WHERE id = ?", arguments: [id])
            // Tombstones.
            try Self.bury(db, uuids)
            // Delete; items cascade.
            try db.execute(sql: "DELETE FROM savedList WHERE id = ?", arguments: [id])
        }
    }

    /// Records deletions.
    /// - Parameters:
    ///   - db: An open write transaction.
    ///   - uuids: The deleted identities.
    private static func bury(_ db: Database, _ uuids: [String]) throws {
        // Now.
        let now = Date().timeIntervalSinceReferenceDate
        // One tombstone each.
        for uuid in uuids {
            // Insert or refresh.
            try db.execute(
                sql: "INSERT OR REPLACE INTO tombstone (uuid, deletedAt) VALUES (?, ?)", arguments: [uuid, now])
        }
    }

    /// Items in a list, or in every list.
    /// - Parameter listID: The list, or nil for all.
    func savedItems(listID: Int64? = nil) async throws -> [SavedItem] {
        // Read.
        try await writer.read { db in
            // Filtered or not.
            if let listID {
                // One list.
                return try Row.fetchAll(
                    db, sql: "SELECT * FROM savedItem WHERE listID = ? ORDER BY position, id", arguments: [listID]
                ).map(Self.item)
            }
            // All lists.
            return try Row.fetchAll(db, sql: "SELECT * FROM savedItem ORDER BY listID, position, id").map(Self.item)
        }
    }

    /// Builds an item from a row.
    /// - Parameter row: A savedItem row.
    private static func item(_ row: Row) -> SavedItem {
        // Each column.
        SavedItem(
            id: row["id"], uuid: row["uuid"], listID: row["listID"], title: row["title"], text: row["text"],
            abbreviation: row["abbreviation"], clipID: row["clipID"], position: row["position"],
            modifiedAt: Date(timeIntervalSinceReferenceDate: row["modifiedAt"]))
    }

    /// Adds a text snippet to a list.
    /// - Parameters:
    ///   - text: The text.
    ///   - title: An optional title.
    ///   - abbreviation: An optional abbreviation for text expansion.
    ///   - listID: The list.
    @discardableResult
    func addSnippet(text: String, title: String?, abbreviation: String?, listID: Int64) async throws -> SavedItem {
        // One transaction.
        try await writer.write { db in
            // Insert at the end.
            let id = try Self.insertItem(
                db, listID: listID, title: title, text: text, abbreviation: abbreviation, clipID: nil)
            // Read it back.
            return try Row.fetchOne(db, sql: "SELECT * FROM savedItem WHERE id = ?", arguments: [id]).map(Self.item)
                ?? SavedItem(
                    id: id, uuid: "", listID: listID, title: title, text: text, abbreviation: abbreviation,
                    clipID: nil, position: 0, modifiedAt: Date())
        }
    }

    /// Inserts an item at the end of a list.
    /// - Parameters:
    ///   - db: An open write transaction.
    ///   - listID: The list.
    ///   - title: Optional title.
    ///   - text: Text.
    ///   - abbreviation: Optional abbreviation.
    ///   - clipID: Optional history clip.
    ///   - uuid: Sync identity.
    ///   - modifiedAt: Change time.
    ///   - position: Explicit position, or nil for the end.
    @discardableResult
    private static func insertItem(
        _ db: Database, listID: Int64, title: String?, text: String, abbreviation: String?, clipID: Int64?,
        uuid: String = UUID().uuidString, modifiedAt: Date = Date(), position: Int? = nil
    ) throws -> Int64 {
        // After the last item unless told otherwise.
        let resolvedPosition =
            try position
            ?? Int.fetchOne(
                db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM savedItem WHERE listID = ?", arguments: [listID])
            ?? 0
        // Insert.
        try db.execute(
            sql: """
                INSERT INTO savedItem (uuid, listID, title, text, abbreviation, clipID, position, modifiedAt)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                uuid, listID, title, text, abbreviation?.nilIfBlank, clipID, resolvedPosition,
                modifiedAt.timeIntervalSinceReferenceDate,
            ])
        // Its ID.
        return db.lastInsertedRowID
    }

    /// Saves a history clip into a list and pins it so trimming never removes it.
    /// - Parameters:
    ///   - clipID: The clip.
    ///   - listID: The list.
    func save(clipID: Int64, toList listID: Int64) async throws {
        // One transaction.
        try await writer.write { db in
            // The clip's text (empty for images; they're pasted from the clip).
            let text = try String.fetchOne(db, sql: "SELECT text FROM clip WHERE id = ?", arguments: [clipID]) ?? ""
            // The clip's kind.
            let kind = try String.fetchOne(db, sql: "SELECT kind FROM clip WHERE id = ?", arguments: [clipID])
            // Text-like clips are saved as plain text (and sync); others keep a link to the clip.
            let isTextual =
                kind == ClipKind.text.rawValue || kind == ClipKind.link.rawValue
                || kind == ClipKind.color.rawValue
            // Insert.
            try Self.insertItem(
                db, listID: listID, title: nil, text: isTextual ? text : "", abbreviation: nil, clipID: clipID)
            // Pin the clip.
            try db.execute(sql: "UPDATE clip SET isPinned = 1 WHERE id = ?", arguments: [clipID])
        }
    }

    /// Changes an item's title, text or abbreviation.
    /// - Parameter item: The edited item.
    func update(_ item: SavedItem) async throws {
        // One statement.
        try await writer.write { db in
            // Write every editable column and stamp the change.
            try db.execute(
                sql:
                    "UPDATE savedItem SET title = ?, text = ?, abbreviation = ?, listID = ?, modifiedAt = ? WHERE id = ?",
                arguments: [
                    item.title?.nilIfBlank, item.text, item.abbreviation?.nilIfBlank, item.listID,
                    Date().timeIntervalSinceReferenceDate, item.id,
                ])
        }
    }

    /// Deletes an item, leaving a tombstone so the deletion syncs.
    /// - Parameter id: The item.
    func deleteSavedItem(id: Int64) async throws {
        // One transaction.
        try await writer.write { db in
            // Its identity.
            let uuids = try String.fetchAll(db, sql: "SELECT uuid FROM savedItem WHERE id = ?", arguments: [id])
            // Tombstone.
            try Self.bury(db, uuids)
            // Delete.
            try db.execute(sql: "DELETE FROM savedItem WHERE id = ?", arguments: [id])
        }
    }

    /// Every snippet with an abbreviation (CLIP-10).
    func expansions() async throws -> [Expansion] {
        // Read.
        try await writer.read { db in
            // Text items with an abbreviation.
            try Row.fetchAll(
                db, sql: "SELECT abbreviation, text FROM savedItem WHERE abbreviation IS NOT NULL AND text != ''"
            ).map { Expansion(abbreviation: $0["abbreviation"], text: $0["text"]) }
        }
    }

    // MARK: - Sync

    /// The saved lists and text items, for writing to iCloud Drive.
    func snapshot() async throws -> SavedSnapshot {
        // Read.
        try await writer.read { db in
            // Lists by ID, for item list identities.
            let lists = try Row.fetchAll(db, sql: "SELECT * FROM savedList ORDER BY position, id").map(Self.list)
            // ID → identity.
            let listUUIDs = Dictionary(uniqueKeysWithValues: lists.map { ($0.id, $0.uuid) })
            // Text items only (saved images stay on this Mac).
            let items = try Row.fetchAll(db, sql: "SELECT * FROM savedItem WHERE text != '' ORDER BY position, id")
                .map(Self.item)
            // Tombstones.
            let tombstones = try Row.fetchAll(db, sql: "SELECT uuid, deletedAt FROM tombstone").map {
                SavedSnapshot.Tombstone(
                    uuid: $0["uuid"], deletedAt: Date(timeIntervalSinceReferenceDate: $0["deletedAt"]))
            }
            // Assemble.
            return SavedSnapshot(
                lists: lists.map {
                    SavedSnapshot.List(uuid: $0.uuid, name: $0.name, position: $0.position, modifiedAt: $0.modifiedAt)
                },
                items: items.compactMap { item in
                    // Skip items whose list vanished mid-read.
                    guard let listUUID = listUUIDs[item.listID] else { return nil }
                    // Copy the fields.
                    return SavedSnapshot.Item(
                        uuid: item.uuid, listUUID: listUUID, title: item.title, text: item.text,
                        abbreviation: item.abbreviation, position: item.position, modifiedAt: item.modifiedAt)
                },
                tombstones: tombstones)
        }
    }

    /// Merges another Mac's snapshot: newer changes win, deletions apply to older items.
    /// - Parameter remote: The other snapshot.
    /// - Returns: Whether anything changed here.
    @discardableResult
    func merge(_ remote: SavedSnapshot) async throws -> Bool {
        // One transaction.
        try await writer.write { db in
            // Whether anything changed.
            var changed = false
            // Local tombstones, to avoid resurrecting what was deleted here.
            let localTombstones = Dictionary(
                try Row.fetchAll(db, sql: "SELECT uuid, deletedAt FROM tombstone").map {
                    (String($0["uuid"] as String), Date(timeIntervalSinceReferenceDate: $0["deletedAt"]))
                }, uniquingKeysWith: max)
            // Remote deletions first.
            for tombstone in remote.tombstones {
                // Lists modified before the deletion go.
                try db.execute(
                    sql: "DELETE FROM savedList WHERE uuid = ? AND modifiedAt <= ?",
                    arguments: [tombstone.uuid, tombstone.deletedAt.timeIntervalSinceReferenceDate])
                // Note a change.
                changed = changed || db.changesCount > 0
                // Items too.
                try db.execute(
                    sql: "DELETE FROM savedItem WHERE uuid = ? AND modifiedAt <= ?",
                    arguments: [tombstone.uuid, tombstone.deletedAt.timeIntervalSinceReferenceDate])
                // Note a change.
                changed = changed || db.changesCount > 0
                // Remember it so it travels on.
                try db.execute(
                    sql: "INSERT OR IGNORE INTO tombstone (uuid, deletedAt) VALUES (?, ?)",
                    arguments: [tombstone.uuid, tombstone.deletedAt.timeIntervalSinceReferenceDate])
            }
            // Lists.
            for list in remote.lists {
                // Deleted here after its last change: skip.
                if let deleted = localTombstones[list.uuid], deleted >= list.modifiedAt { continue }
                // The local copy, if any.
                if let local = try Row.fetchOne(
                    db, sql: "SELECT * FROM savedList WHERE uuid = ?", arguments: [list.uuid]
                )
                .map(Self.list) {
                    // Newer remote wins.
                    guard list.modifiedAt > local.modifiedAt else { continue }
                    // Update.
                    try db.execute(
                        sql: "UPDATE savedList SET name = ?, position = ?, modifiedAt = ? WHERE id = ?",
                        arguments: [list.name, list.position, list.modifiedAt.timeIntervalSinceReferenceDate, local.id])
                } else {
                    // New here.
                    try Self.insertList(
                        db, name: list.name, position: list.position, uuid: list.uuid, modifiedAt: list.modifiedAt)
                }
                // Changed.
                changed = true
            }
            // Items.
            for item in remote.items {
                // Deleted here after its last change: skip.
                if let deleted = localTombstones[item.uuid], deleted >= item.modifiedAt { continue }
                // Its list must exist here.
                guard
                    let listID = try Int64.fetchOne(
                        db, sql: "SELECT id FROM savedList WHERE uuid = ?", arguments: [item.listUUID])
                else { continue }
                // The local copy, if any.
                if let local = try Row.fetchOne(
                    db, sql: "SELECT * FROM savedItem WHERE uuid = ?", arguments: [item.uuid]
                )
                .map(Self.item) {
                    // Newer remote wins.
                    guard item.modifiedAt > local.modifiedAt else { continue }
                    // Update.
                    try db.execute(
                        sql: """
                            UPDATE savedItem SET listID = ?, title = ?, text = ?, abbreviation = ?, position = ?,
                            modifiedAt = ? WHERE id = ?
                            """,
                        arguments: [
                            listID, item.title, item.text, item.abbreviation, item.position,
                            item.modifiedAt.timeIntervalSinceReferenceDate, local.id,
                        ])
                } else {
                    // New here.
                    try Self.insertItem(
                        db, listID: listID, title: item.title, text: item.text, abbreviation: item.abbreviation,
                        clipID: nil, uuid: item.uuid, modifiedAt: item.modifiedAt, position: item.position)
                }
                // Changed.
                changed = true
            }
            // Done.
            return changed
        }
    }
}

extension Array {
    /// Nil when empty, so `?.joined` reads naturally.
    var nilIfEmpty: Self? {
        // Empty → nil.
        isEmpty ? nil : self
    }
}

extension String {
    /// Nil when only whitespace.
    var nilIfBlank: String? {
        // Blank → nil.
        trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self
    }
}
