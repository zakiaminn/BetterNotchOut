// Foundation provides files.
import Foundation
// SystemBridge reads other programs' databases.
import SystemBridge

/// Cursor's chats, in the editor's own database.
///
/// Cursor bills through its website and leaves the token counts here at zero most of the time. The length
/// of the text is all there is then, so its numbers are a rough lower bound; the app says so.
struct CursorLog: UsageLog {
    /// Cursor.
    let tool = AgentTool.cursor
    /// How many of the newest rows are looked at the first time; the database can have many gigabytes.
    private static let firstRows: Int64 = 20_000
    /// How many characters make a token, roughly.
    private static let charactersPerToken = 4

    /// One folder, with the database in it.
    func folders(in home: URL) -> [URL] {
        // The editor's.
        [home.appendingPathComponent("Library/Application Support/Cursor/User/globalStorage")]
    }

    /// The database, or the file next to it that it writes to first.
    func owns(_ path: String) -> Bool {
        // By name.
        path.hasSuffix("/Cursor/User/globalStorage/state.vscdb")
    }

    /// Reads the rows added since last time. A message that's still being written is added again and again
    /// under the same key.
    func read(_ file: URL, state: inout LogState, findings: inout LogFindings) {
        // The newest row.
        guard let newest = SQLiteReader.rows("SELECT max(rowid) FROM cursorDiskKV", in: file)?.first?.first?.number
        else { return }
        // Not everything the first time, nor when the database was made new.
        if state.offset == 0 || UInt64(max(0, newest)) < state.offset {
            // Only the end.
            state.offset = UInt64(max(0, newest - Self.firstRows))
        }
        // The messages after the last one we saw.
        let rows = SQLiteReader.rows(
            """
            SELECT rowid, key, json_extract(value, '$.type'), json_extract(value, '$.createdAt'),
                json_extract(value, '$.modelInfo.modelName'), json_extract(value, '$.tokenCount.inputTokens'),
                json_extract(value, '$.tokenCount.outputTokens'), length(json_extract(value, '$.text'))
            FROM cursorDiskKV
            WHERE rowid > ? AND key >= 'bubbleId:' AND key < 'bubbleId;' AND json_valid(value)
            ORDER BY rowid
            """, [.integer(Int64(state.offset))], in: file)
        // Another version of the database.
        guard let rows else { return }
        // Each message.
        for row in rows {
            // With a key and a time.
            guard let key = row[1].string, let time = Self.time(row[3]) else { continue }
            // Its length in tokens.
            let length = Int(row[7].number ?? 0) / Self.charactersPerToken
            // What Cursor counted, which is usually nothing.
            var tokens = TokenCounts(input: Int(row[5].number ?? 0), output: Int(row[6].number ?? 0))
            // 1 is the user's message, 2 the answer.
            if tokens.total == 0 {
                // By its length.
                tokens = row[2].number == 1 ? TokenCounts(input: length) : TokenCounts(output: length)
            }
            // The model; "default" is whatever Cursor picks.
            let model = row[4].string.flatMap { $0 == "default" ? nil : $0 } ?? "auto"
            // Where.
            let slot = UsageSlot(time: time, tool: .cursor, project: "", model: model)
            // The newest version counts.
            state.count(LogLines.fingerprint(key), tokens, in: slot, seen: &findings.seen, replaces: true)
        }
        // Here next time.
        state.offset = UInt64(max(0, newest))
    }

    /// A time as text, or in milliseconds since 1970.
    /// - Parameter value: The column.
    private static func time(_ value: SQLiteValue) -> Date? {
        // As text, or as a number.
        value.string.flatMap(LogTime.date) ?? value.double.map { Date(timeIntervalSince1970: $0 / 1000) }
    }
}

/// Antigravity's chats: a database for each one, with an entry in Google's binary format for each answer.
struct AntigravityLog: UsageLog {
    /// Antigravity.
    let tool = AgentTool.antigravity

    /// The editor's, the terminal's and a few others.
    func folders(in home: URL) -> [URL] {
        // Each variant has its own folder.
        ["antigravity", "antigravity-cli", "antigravity-ide"].map {
            // With the chats in it.
            home.appendingPathComponent(".gemini/\($0)/conversations")
        }
    }

    /// The databases in them.
    func owns(_ path: String) -> Bool {
        // By their place and ending.
        path.contains("/.gemini/antigravity") && path.contains("/conversations/") && path.hasSuffix(".db")
    }

    /// Reads the whole chat again.
    func read(_ file: URL, state: inout LogState, findings: inout LogFindings) {
        // An entry per answer; other versions have other tables.
        guard let rows = SQLiteReader.rows("SELECT data FROM gen_metadata ORDER BY idx", in: file) else { return }
        // Counted from nothing.
        state.records = []
        // Each answer.
        for row in rows {
            // That can be read.
            guard let data = row.first?.data, let answer = Self.answer(in: data) else { continue }
            // The model.
            let model = ModelPrices.marked(answer.model, prompt: answer.tokens.prompt)
            // Counted; an entry without a time counts for when the file was last changed.
            state.add(
                answer.tokens,
                to: UsageSlot(
                    time: answer.time ?? Date(timeIntervalSince1970: state.changed), tool: .antigravity, project: "",
                    model: model))
        }
    }

    /// Reads one entry.
    /// - Parameter data: The entry.
    static func answer(in data: Data) -> (model: String, tokens: TokenCounts, time: Date?)? {
        // The chat model's part.
        guard let chat = ProtoMessage(data).message(1), let usage = chat.message(4) else { return nil }
        // Its tokens.
        var tokens = counts(usage)
        // And the ones of attempts that failed.
        for retry in chat.messages(17) { if let more = retry.message(2) { tokens += counts(more) } }
        // Its name; older entries only have a number.
        let model = chat.text(19) ?? chat.text(21) ?? (usage.number(1) ?? chat.number(3)).map { "antigravity-\($0)" }
        // When it was done.
        let time = chat.message(9)?.message(4)?.number(1).map { Date(timeIntervalSince1970: Double($0)) }
        // Without the effort in its name: "gemini-3.8-flash-high" costs the same as the plain one.
        return (model ?? "antigravity", tokens, time)
    }

    /// Reads token counts.
    /// - Parameter usage: The part with the counts.
    private static func counts(_ usage: ProtoMessage) -> TokenCounts {
        // A number that fits.
        func number(_ field: Int) -> Int { usage.number(field).flatMap(Int.init(exactly:)) ?? 0 }
        // Everything written, or its two parts.
        let output = max(number(3), number(9) + number(10))
        // Kind by kind.
        return TokenCounts(input: number(2), output: output, cacheRead: number(5), cacheWrite: number(4))
    }
}

/// A message in Google's binary format (protocol buffers), read without knowing its definition.
struct ProtoMessage {
    /// A field's value.
    private enum Value {
        /// A whole number.
        case number(UInt64)
        /// Text, bytes or another message.
        case bytes(Data)
    }

    /// The fields, in order.
    private var fields: [(field: Int, value: Value)] = []

    /// Reads a message; whatever follows a mistake is left out.
    /// - Parameter data: The bytes.
    init(_ data: Data) {
        // Byte by byte.
        var bytes = data[...]
        // Reads one number.
        func number() -> UInt64? {
            // From nothing.
            var value: UInt64 = 0
            // Seven bits at a time.
            for shift in stride(from: 0, to: 64, by: 7) {
                // One more.
                guard let byte = bytes.popFirst() else { return nil }
                // Added.
                value |= UInt64(byte & 0x7f) << UInt64(shift)
                // The last one.
                if byte & 0x80 == 0 { return value }
            }
            // Too long.
            return nil
        }
        // Field after field.
        while let tag = number() {
            // Which one.
            let field = Int(truncatingIfNeeded: tag >> 3)
            // How it's written.
            switch tag & 7 {
            // A number.
            case 0:
                // Whole.
                guard let value = number() else { return }
                // Kept.
                fields.append((field, .number(value)))
            // Bytes, with their length first.
            case 2:
                // As many as there are.
                guard let length = number(), length <= UInt64(bytes.count) else { return }
                // Kept.
                fields.append((field, .bytes(Data(bytes.prefix(Int(length))))))
                // After them.
                bytes = bytes.dropFirst(Int(length))
            // Eight bytes or four; none that we need.
            case 1: bytes = bytes.dropFirst(8)
            // Four.
            case 5: bytes = bytes.dropFirst(4)
            // Not this format.
            default: return
            }
        }
    }

    /// A number.
    /// - Parameter field: Its field; the last one counts.
    func number(_ field: Int) -> UInt64? {
        // From the end.
        for entry in fields.reversed() where entry.field == field {
            // Only numbers.
            if case .number(let value) = entry.value { return value }
        }
        // None.
        return nil
    }

    /// The bytes of a field.
    /// - Parameter field: The field.
    private func bytes(_ field: Int) -> [Data] {
        // Every one.
        fields.compactMap { entry in
            // Only bytes.
            if entry.field == field, case .bytes(let data) = entry.value { data } else { nil }
        }
    }

    /// Some text.
    /// - Parameter field: Its field.
    func text(_ field: Int) -> String? {
        // Real text that says something.
        bytes(field).first.flatMap { String(data: $0, encoding: .utf8) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A message inside.
    /// - Parameter field: Its field.
    func message(_ field: Int) -> ProtoMessage? {
        // The first one.
        bytes(field).first.map(ProtoMessage.init)
    }

    /// Every message inside.
    /// - Parameter field: Their field.
    func messages(_ field: Int) -> [ProtoMessage] {
        // Each.
        bytes(field).map(ProtoMessage.init)
    }
}
