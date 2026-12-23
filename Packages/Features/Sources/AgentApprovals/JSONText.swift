// Foundation provides data.
import Foundation

/// JSON with the place of everything in it, so that a few characters can be changed and all others stay.
///
/// Writing a file again with a JSON library would change its spacing and the order of its keys. This is the
/// user's file, so only what has to change does.
struct JSONText {
    /// A value and where it is.
    indirect enum Node {
        /// An object: its members in order.
        case object([Member], Range<Int>)
        /// A list.
        case array([Node], Range<Int>)
        /// Text, without its escapes.
        case text(String, Range<Int>)
        /// A number, true, false or null.
        case other(Range<Int>)

        /// Where it is.
        var range: Range<Int> {
            // Each has one.
            switch self {
            // The same for all.
            case .object(_, let range), .array(_, let range), .text(_, let range), .other(let range): range
            }
        }

        /// A member's value.
        /// - Parameter key: Its name.
        subscript(key: String) -> Node? {
            // Only objects have members.
            guard case .object(let members, _) = self else { return nil }
            // By name.
            return members.first { $0.key == key }?.value
        }

        /// The items of a list.
        var items: [Node]? {
            // Only of a list.
            if case .array(let items, _) = self { items } else { nil }
        }

        /// The text.
        var string: String? {
            // Only of text.
            if case .text(let text, _) = self { text } else { nil }
        }
    }

    /// A member of an object.
    struct Member {
        /// Its name.
        var key: String
        /// Its value.
        var value: Node
        /// Where it starts: at its name.
        var start: Int

        /// Where all of it is.
        var range: Range<Int> {
            // From the name to the end of the value.
            start..<value.range.upperBound
        }
    }

    /// Why some text isn't what we can work with.
    enum Mistake: Error {
        /// It isn't JSON.
        case invalid
        /// A name comes twice; nobody can say which one counts.
        case duplicate
    }

    /// How deep values may be inside each other.
    private static let deepest = 128

    /// The bytes.
    private let bytes: [UInt8]
    /// The next byte.
    private var position = 0

    /// Starts at the beginning.
    /// - Parameter data: The text.
    private init(_ data: Data) {
        // As bytes.
        bytes = Array(data)
    }

    /// Reads a whole file.
    /// - Parameter data: Its content.
    static func parse(_ data: Data) throws -> Node {
        // From the start.
        var text = JSONText(data)
        // One value.
        let node = try text.value(depth: 0)
        // Nothing after it.
        text.skipSpace()
        // At the end.
        guard text.position == text.bytes.count else { throw Mistake.invalid }
        // Read.
        return node
    }

    /// Skips spaces and line breaks.
    private mutating func skipSpace() {
        // The four that JSON allows.
        while position < bytes.count, [0x20, 0x0a, 0x0d, 0x09].contains(bytes[position]) { position += 1 }
    }

    /// Takes a character that has to come now.
    /// - Parameter character: The character.
    private mutating func take(_ character: Character) throws {
        // This one.
        guard position < bytes.count, bytes[position] == character.asciiValue else { throw Mistake.invalid }
        // The next one.
        position += 1
    }

    /// Whether a character comes now; it isn't taken.
    /// - Parameter character: The character.
    private func isNext(_ character: Character) -> Bool {
        // This one.
        position < bytes.count && bytes[position] == character.asciiValue
    }

    /// Reads a value.
    /// - Parameter depth: How many others it's inside of.
    private mutating func value(depth: Int) throws -> Node {
        // Not endlessly.
        guard depth < Self.deepest else { throw Mistake.invalid }
        // Up to the value.
        skipSpace()
        // There has to be one.
        guard position < bytes.count else { throw Mistake.invalid }
        // Where it starts.
        let start = position
        // By its first character.
        switch bytes[position] {
        // An object.
        case UInt8(ascii: "{"): return try object(from: start, depth: depth)
        // A list.
        case UInt8(ascii: "["): return try array(from: start, depth: depth)
        // Text.
        case UInt8(ascii: "\""):
            // With its quotes.
            let text = try string()
            // Up to here.
            return .text(text, start..<position)
        // A number or a word.
        default:
            // Up to something else.
            while position < bytes.count, !Self.ends.contains(bytes[position]) { position += 1 }
            // As JSON knows it.
            guard Self.isScalar(bytes[start..<position]) else { throw Mistake.invalid }
            // Up to here.
            return .other(start..<position)
        }
    }

    /// The characters that end a number or a word.
    private static let ends = Set(" \n\r\t,]}[{\":".utf8)

    /// Whether some bytes are a number, true, false or null.
    /// - Parameter bytes: The bytes.
    private static func isScalar(_ bytes: ArraySlice<UInt8>) -> Bool {
        // As text.
        let text = String(decoding: bytes, as: UTF8.self)
        // A word, or a number the way JSON writes it.
        return ["true", "false", "null"].contains(text)
            || text.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?$"#, options: .regularExpression) != nil
    }

    /// Reads an object.
    /// - Parameters:
    ///   - start: Where it starts.
    ///   - depth: How many others it's inside of.
    private mutating func object(from start: Int, depth: Int) throws -> Node {
        // Its bracket.
        try take("{")
        // Its members.
        var members: [Member] = []
        // Up to the first one.
        skipSpace()
        // Until it ends.
        while !isNext("}") {
            // Between two members.
            if !members.isEmpty {
                // A comma.
                try take(",")
                // Up to the next one.
                skipSpace()
            }
            // Where it starts.
            let first = position
            // Its name.
            let key = try string()
            // Only once.
            guard !members.contains(where: { $0.key == key }) else { throw Mistake.duplicate }
            // Up to the colon.
            skipSpace()
            // There.
            try take(":")
            // Its value.
            members.append(Member(key: key, value: try value(depth: depth + 1), start: first))
            // Up to a comma or the end.
            skipSpace()
        }
        // Its other bracket.
        try take("}")
        // Read.
        return .object(members, start..<position)
    }

    /// Reads a list.
    /// - Parameters:
    ///   - start: Where it starts.
    ///   - depth: How many others it's inside of.
    private mutating func array(from start: Int, depth: Int) throws -> Node {
        // Its bracket.
        try take("[")
        // Its items.
        var items: [Node] = []
        // Up to the first one.
        skipSpace()
        // Until it ends.
        while !isNext("]") {
            // Between two items.
            if !items.isEmpty { try take(",") }
            // The item.
            items.append(try value(depth: depth + 1))
            // Up to a comma or the end.
            skipSpace()
        }
        // Its other bracket.
        try take("]")
        // Read.
        return .array(items, start..<position)
    }

    /// Reads text in quotes.
    private mutating func string() throws -> String {
        // Where it starts.
        let start = position
        // Its quote.
        try take("\"")
        // Until the other one.
        while !isNext("\"") {
            // The file ends in the middle.
            guard position < bytes.count else { throw Mistake.invalid }
            // An escape is two characters long, at least.
            position += bytes[position] == UInt8(ascii: "\\") ? 2 : 1
        }
        // The other quote.
        try take("\"")
        // Foundation knows the escapes, and which characters aren't allowed.
        guard
            let text = try? JSONSerialization.jsonObject(
                with: Data(bytes[start..<position]), options: .fragmentsAllowed) as? String
        else { throw Mistake.invalid }
        // Read.
        return text
    }
}
