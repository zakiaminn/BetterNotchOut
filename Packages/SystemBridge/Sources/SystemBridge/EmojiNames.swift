// Foundation reads the name lists.
import Foundation

/// Names every emoji the system has. The app reads macOS's own list; tests use their own.
public protocol EmojiNaming: Sendable {
    /// Every emoji with its names: in the user's language first, then in English.
    func names() async -> [String: [String]]
}

/// Emoji and names from memory, for tests.
public struct MemoryEmojiNames: EmojiNaming {
    /// The names by emoji.
    private let table: [String: [String]]

    /// Creates the list.
    /// - Parameter table: The names by emoji.
    public init(_ table: [String: [String]]) {
        // Kept.
        self.table = table
    }

    /// The names by emoji.
    public func names() async -> [String: [String]] {
        // As given.
        table
    }
}

/// Reads macOS's list of emoji names, which has every emoji of this system in every language
/// (INP-05).
///
/// The list is a resource of a private framework: nothing in it is loaded or called, only the
/// file is read. With the kill switch on, or if a macOS moves the file, the names come from the
/// public Unicode tables instead: English only, and without joined emoji such as families.
public struct SystemEmojiNames: EmojiNaming {
    /// The bridge's kill switch (`SystemBridge.EmojiNames.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "EmojiNames")
    /// The framework with the lists.
    static let frameworkPath = "/System/Library/PrivateFrameworks/CoreEmoji.framework"
    /// The list's name in each language's folder.
    static let listName = "AppleName"

    /// The languages to read, best first.
    private let languages: [String]
    /// Whether the kill switch is on.
    private let isKilled: @Sendable () -> Bool

    /// Creates the reader.
    /// - Parameters:
    ///   - languages: The user's languages, best first.
    ///   - isKilled: Whether the kill switch is on.
    public init(
        languages: [String] = Locale.preferredLanguages,
        isKilled: @escaping @Sendable () -> Bool = { SystemEmojiNames.killSwitch.isEngaged() }
    ) {
        // Kept.
        self.languages = languages
        // Kept.
        self.isKilled = isKilled
    }

    /// Reads the lists off the main thread; the Unicode names when there are none.
    public func names() async -> [String: [String]] {
        // Turned off, or moved by a macOS update.
        guard !isKilled(), let bundle = Bundle(path: Self.frameworkPath) else { return Self.unicodeNames() }
        // The user's language, then English: people know many emoji by their English name.
        let wanted =
            Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: languages).prefix(1) + ["en"]
        // By emoji.
        var names: [String: [String]] = [:]
        // Each language once.
        for language in Set(wanted).sorted(by: { first, _ in first == wanted.first }) {
            // Its list.
            guard
                let url = bundle.url(
                    forResource: Self.listName, withExtension: "strings", subdirectory: nil, localization: language),
                let data = try? Data(contentsOf: url),
                let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: String]
            else { continue }
            // Added after the names before it.
            for (emoji, name) in list { names[emoji, default: []].append(name) }
        }
        // Something, always.
        return names.isEmpty ? Self.unicodeNames() : names
    }

    /// The single-character emoji and flags in the public Unicode tables, with their English names.
    static func unicodeNames() -> [String: [String]] {
        // By emoji.
        var names: [String: [String]] = [:]
        // Every place emoji live.
        for value in Array(0x203C...0x3299) + Array(0x1F000...0x1FAFF) {
            // A character shown in color by itself.
            guard let scalar = Unicode.Scalar(UInt32(value)), scalar.properties.isEmojiPresentation,
                // Not the letters flags are made of, or bare skin tones.
                !(0x1F1E6...0x1F1FF).contains(value), !scalar.properties.isEmojiModifier,
                let name = scalar.properties.name
            else { continue }
            // "GRINNING FACE" reads better small.
            names[String(Character(scalar))] = [name.lowercased()]
        }
        // Each country's flag is its two letters.
        for region in Locale.Region.isoRegions where region.identifier.count == 2 {
            // The letters as flag letters.
            let flag = region.identifier.unicodeScalars.compactMap { Unicode.Scalar($0.value + 0x1F1E6 - 65) }
            // Its country.
            guard let country = Locale(identifier: "en").localizedString(forRegionCode: region.identifier) else {
                continue
            }
            // "flag of Canada".
            names[String(String.UnicodeScalarView(flag))] = ["flag of \(country)"]
        }
        // All of them.
        return names
    }
}
