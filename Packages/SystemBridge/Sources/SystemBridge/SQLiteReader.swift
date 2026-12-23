// Foundation provides Data and URL.
import Foundation
// SQLite3 is the system's SQLite.
import SQLite3

/// A value in a database row.
public enum SQLiteValue: Equatable, Sendable {
    /// Nothing.
    case null
    /// A whole number.
    case integer(Int64)
    /// A decimal number.
    case real(Double)
    /// Text.
    case text(String)
    /// Bytes.
    case blob(Data)

    /// The number, if it is one.
    public var number: Int64? {
        // Whole numbers, and decimals cut to one.
        switch self {
        // As it is.
        case .integer(let value): value
        // Cut; numbers too large for it are nothing.
        case .real(let value): Int64(exactly: value.rounded(.towardZero))
        // No number.
        default: nil
        }
    }

    /// The decimal number, if it is a number.
    public var double: Double? {
        // Both kinds.
        switch self {
        // Widened.
        case .integer(let value): Double(value)
        // As it is.
        case .real(let value): value
        // No number.
        default: nil
        }
    }

    /// The text, if it is some.
    public var string: String? {
        // Only text.
        if case .text(let value) = self { value } else { nil }
    }

    /// The bytes, if it is some.
    public var data: Data? {
        // Only bytes.
        if case .blob(let value) = self { value } else { nil }
    }
}

/// Reads another program's SQLite database without ever changing it.
///
/// Opened, asked and closed in one go, so no lock is held on a database macOS is using.
public enum SQLiteReader {
    /// How long to wait for the owner to finish writing, in milliseconds.
    private static let busyTimeout: Int32 = 250
    /// SQLite copies bound values itself (`SQLITE_TRANSIENT`, which Swift can't import).
    private static let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// Runs one query.
    /// - Parameters:
    ///   - sql: The query, with `?` for values; never put values into the text itself.
    ///   - values: The values for the `?`s.
    ///   - file: The database.
    /// - Returns: The rows, or nil when the database can't be read or isn't what the query expects.
    public static func rows(_ sql: String, _ values: [SQLiteValue] = [], in file: URL) -> [[SQLiteValue]]? {
        // The connection.
        var connection: OpaquePointer?
        // Closed whatever happens; closing nothing is fine too.
        defer { sqlite3_close_v2(connection) }
        // Reading only, for one thread. Without permission this fails here.
        guard sqlite3_open_v2(file.path, &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK
        else { return nil }
        // A writer is done soon.
        sqlite3_busy_timeout(connection, busyTimeout)
        // The prepared query.
        var statement: OpaquePointer?
        // Freed whatever happens.
        defer { sqlite3_finalize(statement) }
        // A database with other tables fails here.
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK else { return nil }
        // Its values.
        for (index, value) in values.enumerated() { bind(value, at: Int32(index + 1), in: statement) }
        // What came back.
        var rows: [[SQLiteValue]] = []
        // One row at a time.
        while true {
            // The next.
            switch sqlite3_step(statement) {
            // A row: each of its columns.
            case SQLITE_ROW: rows.append((0..<sqlite3_column_count(statement)).map { column($0, of: statement) })
            // That's all.
            case SQLITE_DONE: return rows
            // Something's wrong.
            default: return nil
            }
        }
    }

    /// Puts a value into a query.
    /// - Parameters:
    ///   - value: The value.
    ///   - index: Which `?`, from 1.
    ///   - statement: The query.
    private static func bind(_ value: SQLiteValue, at index: Int32, in statement: OpaquePointer?) {
        // By its kind.
        switch value {
        // Nothing.
        case .null: sqlite3_bind_null(statement, index)
        // A whole number.
        case .integer(let number): sqlite3_bind_int64(statement, index, number)
        // A decimal number.
        case .real(let number): sqlite3_bind_double(statement, index, number)
        // Text.
        case .text(let text): sqlite3_bind_text(statement, index, text, -1, copied)
        // Bytes.
        case .blob(let data):
            // Copied.
            _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(data.count), copied) }
        }
    }

    /// Reads one column.
    /// - Parameters:
    ///   - index: Which, from 0.
    ///   - statement: The query, on a row.
    private static func column(_ index: Int32, of statement: OpaquePointer?) -> SQLiteValue {
        // By its kind.
        switch sqlite3_column_type(statement, index) {
        // A whole number.
        case SQLITE_INTEGER: .integer(sqlite3_column_int64(statement, index))
        // A decimal number.
        case SQLITE_FLOAT: .real(sqlite3_column_double(statement, index))
        // Text.
        case SQLITE_TEXT: sqlite3_column_text(statement, index).map { .text(String(cString: $0)) } ?? .null
        // Bytes.
        case SQLITE_BLOB:
            // Copied out; empty ones have no address.
            sqlite3_column_blob(statement, index).map {
                // As many as there are.
                .blob(Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, index))))
            } ?? .blob(Data())
        // Nothing.
        default: .null
        }
    }
}

/// Tells when files change. macOS calls when they do, so watching costs nothing.
@MainActor
public final class FileWatcher {
    /// How long to wait for a burst of writes to end.
    private static let settleDelay: Duration = .milliseconds(200)

    /// The files and folders.
    private let urls: [URL]
    /// Called after a change.
    private let onChange: @MainActor () -> Void
    /// One source per file.
    private var sources: [any DispatchSourceFileSystemObject] = []
    /// A call waiting for the writes to end.
    private var pending: Task<Void, Never>?

    /// Starts watching.
    /// - Parameters:
    ///   - urls: Files and folders; ones that can't be opened are left out.
    ///   - onChange: Called after a change, once the writes have settled.
    public init(_ urls: [URL], onChange: @escaping @MainActor () -> Void) {
        // Kept.
        self.urls = urls
        // Kept.
        self.onChange = onChange
        // Started.
        open()
    }

    /// Whether anything is being watched; false without permission.
    public var isWatching: Bool {
        // Any source.
        !sources.isEmpty
    }

    /// Stops watching.
    public func cancel() {
        // No call any more.
        pending?.cancel()
        // Forget it.
        pending = nil
        // Each source closes its file.
        for source in sources { source.cancel() }
        // Forget them.
        sources = []
    }

    /// Opens every file.
    private func open() {
        // Each.
        sources = urls.compactMap { url in
            // For events only.
            let descriptor = Darwin.open(url.path, O_EVTONLY)
            // Missing, or not allowed.
            guard descriptor >= 0 else { return nil }
            // Writes, and the file being replaced.
            let source = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: [.write, .extend, .rename, .delete], queue: .main)
            // On change.
            source.setEventHandler { [weak self] in
                // The main queue is the main actor's.
                MainActor.assumeIsolated {
                    // Gone or renamed: the path may lead to a new file.
                    self?.changed(reopen: !source.data.isDisjoint(with: [.rename, .delete]))
                }
            }
            // Close the file with the source.
            source.setCancelHandler { close(descriptor) }
            // Started.
            source.resume()
            // Kept.
            return source
        }
    }

    /// Calls once the writes have settled.
    /// - Parameter reopen: Open the paths again, because a file was replaced.
    private func changed(reopen: Bool) {
        // A burst counts once.
        guard pending == nil || reopen else { return }
        // Replaces a waiting call.
        pending?.cancel()
        // Wait, then call.
        pending = Task { [weak self] in
            // Let the writes finish.
            try? await Task.sleep(for: Self.settleDelay)
            // Stopped meanwhile.
            guard !Task.isCancelled, let self else { return }
            // The next change starts a new wait.
            pending = nil
            // The new files.
            if reopen {
                // Close the old ones.
                for source in sources { source.cancel() }
                // Open the new ones.
                open()
            }
            // Tell.
            onChange()
        }
    }
}
