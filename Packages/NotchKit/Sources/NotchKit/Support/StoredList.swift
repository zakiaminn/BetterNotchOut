// Foundation provides the JSON coders.
import Foundation

/// Keeps a short, user-edited list (snap zones, pinned apps) in one text setting as JSON.
///
/// Settings hold plain values, so a list of small structs is stored as text. Bulk data belongs in a
/// file or a database instead.
public enum StoredList {
    /// Reads a list; empty or damaged text gives nil, so the caller can use its own defaults.
    /// - Parameters:
    ///   - type: The element's type.
    ///   - text: The stored text.
    public static func decode<Element: Decodable>(_ type: Element.Type, from text: String) -> [Element]? {
        // Nothing stored.
        guard !text.isEmpty else { return nil }
        // Parsed, or nil when it isn't what we wrote.
        return try? JSONDecoder().decode([Element].self, from: Data(text.utf8))
    }

    /// Writes a list as text; the keys are sorted so equal lists give equal text.
    /// - Parameter elements: The list.
    public static func encode<Element: Encodable>(_ elements: [Element]) -> String {
        // The coder.
        let encoder = JSONEncoder()
        // Stable output.
        encoder.outputFormatting = [.sortedKeys]
        // Plain values never fail to encode.
        guard let data = try? encoder.encode(elements) else { return "" }
        // As text.
        return String(decoding: data, as: UTF8.self)
    }

    /// A list with one element moved up or down; moves past either end change nothing.
    /// - Parameters:
    ///   - elements: The list.
    ///   - index: The element to move.
    ///   - offset: How far: -1 for up, 1 for down.
    public static func moving<Element>(_ elements: [Element], from index: Int, by offset: Int) -> [Element] {
        // Both places must exist.
        guard elements.indices.contains(index), elements.indices.contains(index + offset) else { return elements }
        // A copy to change.
        var changed = elements
        // Traded places.
        changed.swapAt(index, index + offset)
        // The new order.
        return changed
    }
}
