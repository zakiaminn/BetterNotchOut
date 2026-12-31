// Foundation provides bundles and languages.
import Foundation
// os writes a problem to the log.
import os

/// The languages the app can speak (docs/adr/0013).
///
/// macOS chooses: the app has a small folder for each language it ships, so the order of languages in System
/// Settings decides, or the one set for this app only. The texts of all modules come from a compact file.
/// `App/Languages/shipped.txt` says which languages the app has; with English alone, most of this rests.
public enum Languages {
    /// A language that ships with the app.
    public struct Shipped: Identifiable, Equatable, Sendable {
        /// Its code, like "de" or "pt-BR".
        public let id: String
        /// Whether nobody has checked its translation yet.
        public let isMachineMade: Bool
        /// How much of the app is translated, from 0 to 1.
        public let share: Double

        /// What the language calls itself.
        public var name: String {
            // In its own words, with a capital letter where it has them.
            let locale = Locale(identifier: id)
            // "deutsch" becomes "Deutsch".
            return locale.localizedString(forIdentifier: id)?.capitalized(with: locale) ?? id
        }
    }

    /// The language the app runs in: the first of the user's languages that it ships, or English.
    public static let current: String = {
        // Outside the app (tests) there are no translations.
        Bundle.main.bundlePath.hasSuffix(".app")
            ? Bundle.main.preferredLocalizations.first ?? "en" : trial?.code ?? "en"
    }()

    /// The languages that ship with the app, in the order of their names. English is always there.
    public static let shipped: [Shipped] = shipped(in: Bundle.main.resourceURL)

    /// The languages in an app's resources.
    /// - Parameter resources: The folder.
    static func shipped(in resources: URL?) -> [Shipped] {
        // What the packer wrote about each language.
        struct Entry: Decodable {
            /// Whether nobody has checked it.
            let machine: Bool
            /// How much is translated.
            let share: Double
        }
        // Nothing in tests.
        let index = resources.flatMap { try? Data(contentsOf: $0.appendingPathComponent("Languages/index.json")) }
        // By code.
        let entries = index.flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
        // English is the source, so it's complete.
        let all =
            entries.map { Shipped(id: $0.key, isMachineMade: $0.value.machine, share: $0.value.share) }
            + [Shipped(id: "en", isMachineMade: false, share: 1)]
        // As the user would look for them.
        return all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// For drawing pictures of the pages in a test: `BNO_LANGUAGE=ar` and `BNO_LANGUAGE_RESOURCES`, a folder that
    /// `Scripts/languages.py pack` wrote. The app itself never looks at them.
    private static let trial: (code: String, resources: URL)? = {
        // Only programs that aren't an app.
        guard !Bundle.main.bundlePath.hasSuffix(".app"),
            // The language.
            let code = ProcessInfo.processInfo.environment["BNO_LANGUAGE"],
            // Its files.
            let folder = ProcessInfo.processInfo.environment["BNO_LANGUAGE_RESOURCES"]
        else { return nil }
        // Both.
        return (code, URL(fileURLWithPath: folder))
    }()

    /// The folder for unpacked languages, beside the app's other files.
    private static var support: URL { FeatureDataFile<String>.defaultDirectory.appendingPathComponent("languages") }

    /// Where the unpacked language is; nil for English.
    private static let unpacked: URL? = {
        // English is in the modules themselves.
        guard current != "en", let resources = trial?.resources ?? Bundle.main.resourceURL else { return nil }
        // English is better than nothing.
        do { return try unpack(current, from: resources, to: support) } catch {
            // Said once.
            Logger(subsystem: "BetterNotchOut", category: "languages").error("can't unpack \(current): \(error)")
            // The modules' own texts.
            return nil
        }
    }()

    /// Unpacks a language, unless that was done before.
    /// - Parameters:
    ///   - code: The language.
    ///   - resources: The app's resources.
    ///   - support: The folder for unpacked languages.
    /// - Returns: The folder with its bundles.
    static func unpack(_ code: String, from resources: URL, to support: URL) throws -> URL {
        // The packed files.
        let packs = resources.appendingPathComponent("Languages")
        // The English texts.
        let keys = try Data(contentsOf: packs.appendingPathComponent("keys.pack"))
        // The translations.
        let data = try Data(contentsOf: packs.appendingPathComponent("\(code).pack"))
        // An update brings new files and so a new name.
        let folder = support.appendingPathComponent("\(code)-\(LanguagePack.fingerprint(data, keys))")
        // Usually it's there.
        guard !FileManager.default.fileExists(atPath: folder.path) else { return folder }
        // Older ones aren't needed any more.
        try? FileManager.default.removeItem(at: support)
        // The folder for this one.
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        // Written once.
        try LanguagePack(data: data, keys: keys).write(code, to: folder)
        // There it is.
        return folder
    }

    /// Clears away what a language leaves behind that the app had once and doesn't have any more: somebody's choice,
    /// and its unpacked texts. Called at every start; usually there's nothing to do.
    @MainActor
    public static func removeLeftovers() {
        // This app's own.
        removeLeftovers(of: LanguageChoice(), shipped: shipped.map(\.id), current: current, support: support)
    }

    /// Clears away what a language leaves behind.
    /// - Parameters:
    ///   - choice: Where the choice is kept.
    ///   - shipped: The languages the app has.
    ///   - current: The language it runs in.
    ///   - support: The folder for unpacked languages.
    @MainActor
    static func removeLeftovers(of choice: LanguageChoice, shipped: [String], current: String, support: URL) {
        // Whoever chose it gets the Mac's language again, or English.
        choice.forgetLanguage(unlessIn: shipped)
        // Any other language is unpacked there right now, and deletes older ones itself.
        guard current == "en", FileManager.default.fileExists(atPath: support.path) else { return }
        // English is in the modules, so nobody reads these.
        do { try FileManager.default.removeItem(at: support) } catch {
            // It's only a few files that nobody needs; the next start tries again.
            Logger(subsystem: "BetterNotchOut", category: "languages").error("can't delete old texts: \(error)")
        }
    }

    /// Where a module's texts are in the language the app runs in.
    /// - Parameter module: The module's own bundle, with the English texts.
    public static func texts(for module: Bundle) -> Bundle {
        // The translation, or the module itself.
        unpacked.flatMap { texts(for: module.bundleURL, in: $0) } ?? module
    }

    /// The unpacked bundle for a module.
    /// - Parameters:
    ///   - module: Where the module's own bundle is, like "Features_Calendar.bundle".
    ///   - folder: The unpacked language.
    static func texts(for module: URL, in folder: URL) -> Bundle? {
        // "Calendar".
        let name = module.deletingPathExtension().lastPathComponent.split(separator: "_").last.map(String.init) ?? ""
        // Its own, if some of its texts mean something else there.
        return Bundle(url: folder.appendingPathComponent("\(name).bundle"))
            ?? Bundle(url: folder.appendingPathComponent("\(LanguagePack.shared).bundle"))
    }
}

/// The language and the time format for this app only (APP-04). macOS keeps both among the app's own settings and
/// reads them when the app starts; System Settings → Language & Region → Applications writes the same place.
@MainActor
public struct LanguageChoice {
    /// 12 or 24 hours.
    public enum HourCycle: String, CaseIterable, Sendable {
        /// Like the Mac.
        case automatic
        /// 3:00 PM.
        case twelve
        /// 15:00.
        case twentyFour
    }

    /// macOS's name for the languages.
    static let languagesKey = "AppleLanguages"
    /// macOS's names for the time formats.
    static let hourKeys: [HourCycle: String] = [
        .twelve: "AppleICUForce12HourTime", .twentyFour: "AppleICUForce24HourTime",
    ]

    /// The app's settings.
    private let defaults: UserDefaults
    /// Whose settings they are.
    private let domain: String

    /// Creates the choice.
    /// - Parameters:
    ///   - defaults: The app's settings.
    ///   - domain: Whose settings they are.
    public init(defaults: UserDefaults = .standard, domain: String = AppIdentity.current.bundleID) {
        // Kept.
        self.defaults = defaults
        // Kept.
        self.domain = domain
    }

    /// The language that was chosen for this app; nil for the Mac's.
    public var language: String? {
        // Only what's stored for the app: asking for the key alone would answer with the Mac's languages.
        (defaults.persistentDomain(forName: domain)?[Self.languagesKey] as? [String])?.first
    }

    /// Chooses a language.
    /// - Parameter code: The language; nil for the Mac's.
    public func setLanguage(_ code: String?) {
        // The same form as System Settings.
        if let code {
            // Only this one; macOS falls back to English by itself.
            defaults.set([code], forKey: Self.languagesKey)
        } else {
            // The Mac's again.
            defaults.removeObject(forKey: Self.languagesKey)
        }
    }

    /// Removes the choice of a language that the app doesn't have. Without this it would stay for good: there's no
    /// picker for it any more, and macOS would go on telling the app that it's the user's language.
    /// - Parameter shipped: The languages the app has.
    func forgetLanguage(unlessIn shipped: [String]) {
        // Nothing was chosen. This looks at the value itself, so one that makes no sense goes too.
        guard defaults.persistentDomain(forName: domain)?[Self.languagesKey] != nil else { return }
        // The language without its country, because System Settings writes "en-GB" where the app has "en".
        func family(_ code: String) -> String? { Locale.Language(identifier: code).languageCode?.identifier }
        // One that the app has stays as it was chosen.
        if let language, shipped.contains(where: { family($0) == family(language) }) { return }
        // The Mac's again.
        setLanguage(nil)
    }

    /// The time format that was chosen for this app.
    public var hourCycle: HourCycle {
        // Only what's stored for the app.
        let own = defaults.persistentDomain(forName: domain) ?? [:]
        // The one that's set.
        return Self.hourKeys.first { own[$0.value] as? Bool == true }?.key ?? .automatic
    }

    /// Chooses a time format.
    /// - Parameter cycle: The format.
    public func setHourCycle(_ cycle: HourCycle) {
        // Never both.
        for (other, key) in Self.hourKeys {
            // Set or removed.
            if other == cycle { defaults.set(true, forKey: key) } else { defaults.removeObject(forKey: key) }
        }
    }
}
