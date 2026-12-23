// Foundation provides data.
import Foundation
// NotchKit changes other programs' files safely.
import NotchKit

/// Our entries in an agent's hook settings. Both agents use the same shape:
///
/// ```
/// { "hooks": { "PermissionRequest": [ { "hooks": [ { "type": "command", "command": "…" } ] } ] } }
/// ```
///
/// Only our own characters are put in and taken out; see `JSONText`.
struct HookFile {
    /// The command an entry runs.
    let command: String
    /// What our command contains and no other does: the path of our script.
    let mark: String
    /// How long the agent waits for it, in seconds.
    let timeout: Int
    /// The events it's for.
    let events: [String]

    /// Puts our entries in.
    /// - Parameter content: The file without them, or nil if there's no file.
    func adding(to content: Data?) throws -> Data {
        // An empty file counts as an empty object.
        let isEmpty = content.map { String(decoding: $0, as: UTF8.self).allSatisfy(\.isWhitespace) } ?? true
        // Something to start with.
        var data = isEmpty ? Data("{}\n".utf8) : Data(content ?? Data())
        // One event after the other; everything moves a little each time, so it's read again.
        for event in events { data = try adding(event, to: data) }
        // Done.
        return data
    }

    /// Takes our entries out.
    /// - Parameters:
    ///   - content: The file.
    ///   - original: What it was before we came, or nil if there was no file.
    /// - Returns: The file without our entries, or nil if nothing else is in it and it's ours.
    func removing(from content: Data, original: Data?) throws -> Data? {
        // The script's name, which is never written with escapes.
        let name = (mark as NSString).lastPathComponent
        // Nothing of ours can be in it; then its mistakes aren't our business either.
        guard content.range(of: Data(name.utf8)) != nil else { return content }
        // The file now.
        var data = Data(content)
        // One entry after the other.
        while let range = try firstEntry(in: data) { data.removeSubrange(range) }
        // None of ours were in it.
        guard data != content else { return content }
        // What was there before.
        let before = original.flatMap { try? JSONText.parse($0) }
        // Lists that we made and that are empty now.
        for event in events where before?["hooks"]?[event] == nil {
            // Read again.
            let root = try Self.parse(data)
            // Only if nobody put something in.
            guard let hooks = root["hooks"], hooks[event]?.items?.isEmpty == true else { continue }
            // Taken out.
            if let range = Self.removal(of: event, from: hooks, in: data) { data.removeSubrange(range) }
        }
        // The same for the object around them.
        let root = try Self.parse(data)
        // Ours, and empty.
        if before?["hooks"] == nil, case .object(let members, _)? = root["hooks"], members.isEmpty,
            let range = Self.removal(of: "hooks", from: root, in: data)
        {
            // Taken out.
            data.removeSubrange(range)
        }
        // A file that we made goes if nothing's left in it.
        if original == nil, case .object(let members, _) = try Self.parse(data), members.isEmpty { return nil }
        // The rest is the user's.
        return data
    }

    /// Whether our entries are in the file for every event.
    /// - Parameter content: The file.
    func isIn(_ content: Data) -> Bool {
        // It has hooks.
        guard let hooks = (try? JSONText.parse(content))?["hooks"] else { return false }
        // All of them.
        return events.allSatisfy { event in
            // Any group with our command.
            hooks[event]?.items?.contains { group in
                // Any hook of the group.
                group["hooks"]?.items?.contains { isOurs($0) } == true
            } == true
        }
    }

    // MARK: Putting in

    /// Puts one entry in.
    /// - Parameters:
    ///   - event: Its event.
    ///   - data: The file.
    private func adding(_ event: String, to data: Data) throws -> Data {
        // The file as it is.
        let root = try Self.parse(data)
        // The indentation this file uses.
        let unit = Self.indentation(of: root, in: data)
        // One group with one hook.
        let group: Block = .object([
            (
                "hooks",
                .list([
                    .object([("type", .text("command")), ("command", .text(command)), ("timeout", .number(timeout))])
                ])
            )
        ])
        // Where it goes.
        if let hooks = root["hooks"] {
            // It has to be an object.
            guard case .object = hooks else { throw ConfigFileEditor.Problem.malformed }
            // The event has entries already.
            if let list = hooks[event] {
                // They have to be a list.
                guard case .array = list else { throw ConfigFileEditor.Problem.malformed }
                // One more at the end.
                return Self.inserting(group, named: nil, into: list, of: data, unit: unit)
            }
            // The first one of this event.
            return Self.inserting(.list([group]), named: event, into: hooks, of: data, unit: unit)
        }
        // The first hook at all.
        return Self.inserting(.object([(event, .list([group]))]), named: "hooks", into: root, of: data, unit: unit)
    }

    /// A value to write.
    private indirect enum Block {
        /// An object.
        case object([(String, Block)])
        /// A list.
        case list([Block])
        /// Text.
        case text(String)
        /// A number.
        case number(Int)

        /// Writes it.
        /// - Parameters:
        ///   - indent: The indentation of its first line.
        ///   - unit: One more level; nil to write it on one line.
        func written(indent: String, unit: String?) -> String {
            // Between the brackets and the parts.
            let inner = unit.map { "\n" + indent + $0 } ?? ""
            // Before the last bracket.
            let outer = unit == nil ? "" : "\n" + indent
            // Between two parts.
            let comma = unit == nil ? ", " : ","
            // One level further in.
            let next = indent + (unit ?? "")
            // By kind.
            switch self {
            // Name and value.
            case .object(let members):
                // Each on its own line.
                return "{" + inner
                    + members.map { "\(HookFile.quoted($0)): \($1.written(indent: next, unit: unit))" }
                    .joined(separator: comma + inner) + outer + "}"
            // Values.
            case .list(let items):
                // Each on its own line.
                return "[" + inner + items.map { $0.written(indent: next, unit: unit) }.joined(separator: comma + inner)
                    + outer + "]"
            // In quotes.
            case .text(let text): return HookFile.quoted(text)
            // As it is.
            case .number(let number): return "\(number)"
            }
        }
    }

    /// Text the way JSON wants it.
    /// - Parameter text: The text.
    static func quoted(_ text: String) -> String {
        // Writes slashes as they are.
        let encoder = JSONEncoder()
        // Easier to read.
        encoder.outputFormatting = .withoutEscapingSlashes
        // Text always works.
        return (try? encoder.encode(text)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\""
    }

    /// Puts a value at the end of an object or a list.
    /// - Parameters:
    ///   - block: The value.
    ///   - name: Its name, in an object.
    ///   - container: The object or the list.
    ///   - data: The file.
    ///   - unit: The file's indentation, or nil if it's all on one line.
    private static func inserting(
        _ block: Block, named name: String?, into container: JSONText.Node, of data: Data, unit: String?
    ) -> Data {
        // What's in it.
        let parts = parts(of: container)
        // The file.
        var data = data
        // Its name in front.
        let label = name.map { quoted($0) + ": " } ?? ""
        // After the last one.
        if let first = parts.first, let last = parts.last {
            // What's between the bracket and the first one is what goes before each.
            let space = text(data, (container.range.lowerBound + 1)..<first.lowerBound)
            // On lines of their own, or all on one line.
            let isSpread = space.contains(where: \.isNewline)
            // The indentation of each.
            let indent = space.lastIndex(where: \.isNewline).map { String(space[space.index(after: $0)...]) } ?? ""
            // Written the same way.
            let written = block.written(indent: indent, unit: isSpread ? unit ?? "  " : nil)
            // After a comma.
            insert("," + (isSpread ? space : " ") + label + written, at: last.upperBound, into: &data)
        } else {
            // The indentation of the line it's on.
            let outer = lineIndentation(at: container.range.lowerBound, in: data)
            // One level further in.
            let inner = outer + (unit ?? "")
            // On lines of their own, or all on one line.
            let written = label + block.written(indent: inner, unit: unit)
            // Between the brackets, in place of what space is there.
            data.replaceSubrange(
                (container.range.lowerBound + 1)..<(container.range.upperBound - 1),
                with: Data((unit == nil ? written : "\n" + inner + written + "\n" + outer).utf8))
        }
        // Done.
        return data
    }

    // MARK: Taking out

    /// The place of the first entry of ours, with everything that belongs to it.
    /// - Parameter data: The file.
    private func firstEntry(in data: Data) throws -> Range<Int>? {
        // The hooks of every event, also of ones that an older version used.
        guard case .object(let events, _)? = try Self.parse(data)["hooks"] else { return nil }
        // Each group of each event.
        for groups in events.map(\.value) {
            // As a list.
            for (index, group) in (groups.items ?? []).enumerated() {
                // The hooks of the group.
                guard let list = group["hooks"], let hooks = list.items, let place = hooks.firstIndex(where: isOurs)
                else { continue }
                // The whole group if there's nothing else in it.
                return hooks.count == 1 ? Self.removal(of: index, from: groups) : Self.removal(of: place, from: list)
            }
        }
        // None.
        return nil
    }

    /// Whether a hook is ours.
    /// - Parameter hook: The hook.
    private func isOurs(_ hook: JSONText.Node) -> Bool {
        // It runs our script.
        hook["command"]?.string?.contains(mark) == true
    }

    /// What to delete so that a member is gone, with its comma.
    /// - Parameters:
    ///   - name: The member.
    ///   - object: Its object.
    ///   - data: The file.
    private static func removal(of name: String, from object: JSONText.Node, in data: Data) -> Range<Int>? {
        // Its place.
        guard case .object(let members, _) = object, let index = members.firstIndex(where: { $0.key == name }) else {
            // Not in it.
            return nil
        }
        // With its comma.
        return removal(of: index, from: object)
    }

    /// What to delete so that one part is gone, with its comma and its line.
    /// - Parameters:
    ///   - index: Which part.
    ///   - container: The object or the list.
    private static func removal(of index: Int, from container: JSONText.Node) -> Range<Int> {
        // All parts.
        let parts = parts(of: container)
        // The only one: everything between the brackets.
        if parts.count == 1 { return (container.range.lowerBound + 1)..<(container.range.upperBound - 1) }
        // The last one goes with the comma before it, others with the one after.
        return index == parts.count - 1
            ? parts[index - 1].upperBound..<parts[index].upperBound
            : parts[index].lowerBound..<parts[index + 1].lowerBound
    }

    // MARK: Reading

    /// Reads a file that has to be an object.
    /// - Parameter data: The file.
    private static func parse(_ data: Data) throws -> JSONText.Node {
        // As JSON.
        guard let root = try? JSONText.parse(data), case .object = root else {
            throw ConfigFileEditor.Problem.malformed
        }
        // An object.
        return root
    }

    /// Where the members or items are.
    /// - Parameter container: The object or the list.
    private static func parts(of container: JSONText.Node) -> [Range<Int>] {
        // Either.
        switch container {
        // With their names.
        case .object(let members, _): members.map(\.range)
        // As they are.
        case .array(let items, _): items.map(\.range)
        // Nothing in it.
        default: []
        }
    }

    /// One level of the file's indentation, or nil if it's all on one line.
    /// - Parameters:
    ///   - root: The file's object.
    ///   - data: The file.
    private static func indentation(of root: JSONText.Node, in data: Data) -> String? {
        // The first member shows it.
        guard let first = parts(of: root).first else { return "  " }
        // What's before it.
        let space = text(data, (root.range.lowerBound + 1)..<first.lowerBound)
        // On the same line.
        guard let line = space.lastIndex(where: \.isNewline) else { return nil }
        // Its indentation.
        let indent = String(space[space.index(after: line)...])
        // None is unusual but fine.
        return indent
    }

    /// The indentation of the line a place is on.
    /// - Parameters:
    ///   - place: The place.
    ///   - data: The file.
    private static func lineIndentation(at place: Int, in data: Data) -> String {
        // The line up to there.
        let line = text(data, 0..<place).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? ""
        // Its spaces.
        return String(line.prefix { $0 == " " || $0 == "\t" })
    }

    /// A part of the file as text.
    /// - Parameters:
    ///   - data: The file.
    ///   - range: The part.
    private static func text(_ data: Data, _ range: Range<Int>) -> String {
        // From its bytes.
        String(
            decoding: data[(data.startIndex + range.lowerBound)..<(data.startIndex + range.upperBound)], as: UTF8.self)
    }

    /// Puts text into the file.
    /// - Parameters:
    ///   - text: The text.
    ///   - place: Where.
    ///   - data: The file.
    private static func insert(_ text: String, at place: Int, into data: inout Data) {
        // As bytes.
        data.insert(contentsOf: Data(text.utf8), at: data.startIndex + place)
    }
}
