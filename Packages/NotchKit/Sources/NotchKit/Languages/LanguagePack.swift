// CryptoKit names an unpacked language after its contents.
import CryptoKit
// Foundation unpacks and writes.
import Foundation

/// One language in its compact form (docs/adr/0013).
///
/// The app ships two files per language's worth of text: the English texts once for all languages, and each
/// language's translations in the same order. macOS can only look texts up in folders, so a language is written
/// out as a small bundle the first time it's used. `Scripts/languages.py` makes the files.
struct LanguagePack: Equatable, Sendable {
    /// A translated text.
    enum Text: Equatable, Sendable {
        /// The same for every number.
        case plain(String)
        /// One per plural form ("one", "few", "other"…), and which of the text's arguments counts, from 1.
        case plural([String: String], argument: Int)

        /// Reads a text from a pack.
        /// - Parameter value: A string, or a dictionary with the plural forms.
        init?(_ value: Any) {
            // The usual case.
            if let text = value as? String {
                // As it is.
                self = .plain(text)
            } else if let forms = value as? [String: Any], forms["other"] is String {
                // "other" is what every language has.
                self = .plural(forms.compactMapValues { $0 as? String }, argument: forms["argument"] as? Int ?? 1)
            } else {
                // Not translated.
                return nil
            }
        }
    }

    /// The translations every module uses, by their English text.
    var texts: [String: Text] = [:]
    /// Modules in which some English texts mean something else, with their own translations of those.
    var modules: [String: [String: Text]] = [:]

    /// Creates a pack from its parts.
    /// - Parameters:
    ///   - texts: The translations.
    ///   - modules: The exceptions.
    init(texts: [String: Text] = [:], modules: [String: [String: Text]] = [:]) {
        // Kept.
        self.texts = texts
        // Kept.
        self.modules = modules
    }

    /// Reads a pack.
    /// - Parameters:
    ///   - data: The language's file.
    ///   - keys: The file with the English texts.
    init(data: Data, keys: Data) throws {
        // Both are JSON inside.
        guard let english = try Self.unpack(keys) as? [String],
            let content = try Self.unpack(data) as? [String: Any], let values = content["texts"] as? [Any],
            values.count == english.count
        else { throw CocoaError(.fileReadCorruptFile) }
        // In the same order.
        for (key, value) in zip(english, values) { texts[key] = Text(value) }
        // The exceptions have their English text with them.
        for (module, exceptions) in content["modules"] as? [String: [String: Any]] ?? [:] {
            // Read the same way.
            modules[module] = exceptions.compactMapValues(Text.init)
        }
    }

    /// Unpacks a file and reads the JSON in it.
    /// - Parameter data: The file.
    private static func unpack(_ data: Data) throws -> Any {
        // LZMA, which Python writes and macOS reads.
        try JSONSerialization.jsonObject(with: (data as NSData).decompressed(using: .lzma) as Data)
    }

    /// Writes the language as bundles that macOS can look texts up in.
    /// - Parameters:
    ///   - code: The language, like "de".
    ///   - folder: Where to; it appears at once or not at all.
    func write(_ code: String, to folder: URL) throws {
        // The file system.
        let files = FileManager.default
        // Beside the final place, so moving it is one step.
        let draft = folder.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString)")
        // Never left behind.
        defer { try? files.removeItem(at: draft) }
        // For all modules.
        try write(texts, code, to: draft.appendingPathComponent("\(Self.shared).bundle"))
        // For those with exceptions, which win.
        for (module, exceptions) in modules {
            // Everything they may need in one bundle.
            try write(
                texts.merging(exceptions) { $1 }, code, to: draft.appendingPathComponent("\(module).bundle"))
        }
        // In place. Another copy of the app may have been faster.
        do { try files.moveItem(at: draft, to: folder) } catch  where files.fileExists(atPath: folder.path) {}
    }

    /// The bundle that all modules without exceptions use.
    static let shared = "Shared"

    /// Writes one bundle.
    /// - Parameters:
    ///   - texts: Its texts.
    ///   - code: The language.
    ///   - bundle: Where to.
    private func write(_ texts: [String: Text], _ code: String, to bundle: URL) throws {
        // The folder macOS looks in.
        let folder = bundle.appendingPathComponent("\(code).lproj")
        // With its parents.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Texts without a number.
        var strings: [String: String] = [:]
        // Texts with one.
        var plurals: [String: Any] = [:]
        // Each into its file.
        for (key, text) in texts {
            // By kind.
            switch text {
            // As it is.
            case .plain(let value): strings[key] = value
            // In the form the plural rules are read from.
            case .plural(let forms, let argument): plurals[key] = Self.rules(forms, argument: argument)
            }
        }
        // Property lists are what macOS makes of these files too.
        for (name, content) in [
            ("Localizable.strings", strings as [String: Any]), ("Localizable.stringsdict", plurals),
        ]
        where !content.isEmpty {
            // Binary is read fastest.
            try PropertyListSerialization.data(fromPropertyList: content, format: .binary, options: 0)
                .write(to: folder.appendingPathComponent(name))
        }
    }

    /// A text's plural forms as a `.stringsdict` has them.
    /// - Parameters:
    ///   - forms: A whole text for each form.
    ///   - argument: Which argument counts.
    private static func rules(_ forms: [String: String], argument: Int) -> [String: Any] {
        // The whole text is the variable, so languages can move the number around.
        [
            "NSStringLocalizedFormatKey": "%\(argument)$#@text@",
            "text": forms.merging([
                // Apple's name for it.
                "NSStringFormatSpecTypeKey": "NSStringPluralRuleType",
                // Swift's integers.
                "NSStringFormatValueTypeKey": "lld",
            ]) { $1 },
        ]
    }

    /// A name that changes whenever one of the files does.
    /// - Parameters:
    ///   - data: The language's file.
    ///   - keys: The file with the English texts.
    static func fingerprint(_ data: Data, _ keys: Data) -> String {
        // Both.
        let digest = SHA256.hash(data: keys + data)
        // Enough of it to never meet by chance.
        return digest.prefix(6).map { String(format: "%02x", $0) }.joined()
    }
}
