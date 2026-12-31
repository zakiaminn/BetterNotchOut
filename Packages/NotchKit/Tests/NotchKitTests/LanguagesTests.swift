// Foundation provides bundles and files.
import Foundation
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import NotchKit

/// Tests for the languages (APP-04, docs/adr/0013).
@Suite("Languages")
struct LanguagesTests {
    /// The repository this test was built from.
    private static let repository = AppTracesTests.packages.deletingLastPathComponent()

    /// A new temporary folder.
    private static func makeFolder() throws -> URL {
        // Its own for each test.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("languages-\(UUID().uuidString)")
        // Ready to write to.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // This one.
        return folder
    }

    /// Runs the packer, the way the build does.
    /// - Parameter arguments: The command and its arguments.
    /// - Returns: How it ended and what it said.
    private static func runScript(_ arguments: [String]) throws -> (status: Int32, output: String) {
        // Apple's Python, as in the build.
        let process = Process()
        // Not whatever else is installed.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        // The script.
        process.arguments = [repository.appendingPathComponent("Scripts/languages.py").path] + arguments
        // What it says.
        let pipe = Pipe()
        // Both kinds.
        (process.standardOutput, process.standardError) = (pipe, pipe)
        // Go.
        try process.run()
        // Until it closes its output.
        let output = String(bytes: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        // Until it ends.
        process.waitUntilExit()
        // Both.
        return (process.terminationStatus, output)
    }

    /// Every translation has the placeholders of its English text, and belongs to a text that exists.
    @Test func translationsHaveNoMistakes() throws {
        // The same check as in CI.
        let result = try Self.runScript(["check"])
        // With the list of mistakes, if there are any.
        #expect(result.status == 0, "\(result.output)")
    }

    /// Every language in the repository, whether it ships or not, without English.
    private static func translations() throws -> [String] {
        // One file each.
        try FileManager.default.contentsOfDirectory(atPath: repository.appendingPathComponent("App/Languages").path)
            // Named after its code.
            .filter { $0.hasSuffix(".json") }.map { String($0.dropLast(5)) }.sorted()
    }

    /// The languages that ship, as the list has them.
    private static func list() throws -> [String] {
        // One code per line.
        try String(contentsOf: repository.appendingPathComponent("App/Languages/shipped.txt"), encoding: .utf8)
            // Without the lines that explain it.
            .split(separator: "\n").filter { !$0.hasPrefix("#") }.map(String.init)
    }

    /// An app gets the languages on the list and no others, also when an earlier build had more.
    @Test func onlyTheListShips() throws {
        // Stands for the built app.
        let app = try Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: app) }
        // Its resources.
        let resources = app.appendingPathComponent("Contents/Resources")
        // A library that brings languages of its own.
        let library = resources.appendingPathComponent("Library.bundle/Contents/Resources")
        // As they come: with a script, with a country, and the one without a language.
        for code in ["en", "Base", "de", "ar", "zh_TW", "pt-BR"] {
            // A folder each.
            try FileManager.default.createDirectory(
                at: library.appendingPathComponent("\(code).lproj"), withIntermediateDirectories: true)
        }
        // What every app has.
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleName": "Test"], format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Contents/Info.plist"))
        // What's on the list.
        let list = try Self.list()
        // Never without English.
        #expect(list.contains("en"))
        // An earlier build with everything there is.
        #expect(try Self.runScript(["pack", resources.path] + Self.translations()).status == 0)
        // It has them all.
        #expect(try Set(Languages.shipped(in: resources).map(\.id)) == Set(Self.translations() + ["en"]))
        // The usual build, over it.
        #expect(try Self.runScript(["pack", resources.path]).status == 0)
        // Those on the list are left.
        #expect(Set(Languages.shipped(in: resources).map(\.id)) == Set(list))
        // macOS sees the same ones.
        #expect(try Set(#require(Bundle(url: app)).localizations).subtracting(["Base"]) == Set(list))
        // The library has English and what it falls back to, and nothing that isn't on the list.
        let left = try Set(FileManager.default.contentsOfDirectory(atPath: library.path))
        // Both are there.
        #expect(left.isSuperset(of: ["en.lproj", "Base.lproj"]))
        // The check agrees.
        let good = try Self.runScript(["verify", app.path])
        // With its reasons, if it doesn't.
        #expect(good.status == 0, "\(good.output)")
        // A language that nobody put on the list, deep inside.
        try FileManager.default.createDirectory(
            at: library.appendingPathComponent("tlh.lproj"), withIntermediateDirectories: true)
        // It's noticed.
        let bad = try Self.runScript(["verify", app.path])
        // By name.
        #expect(bad.status == 1 && bad.output.contains("tlh.lproj"))
    }

    /// What the packer writes, the app can read, and macOS finds the texts in it. Also in languages that don't ship.
    @Test func packedLanguagesAreRead() throws {
        // Stands for the app's resources.
        let resources = try Self.makeFolder()
        // Stands for the app's data.
        let support = try Self.makeFolder()
        // Gone afterwards.
        defer { for folder in [resources, support] { try? FileManager.default.removeItem(at: folder) } }
        // Packed, whatever the list says.
        #expect(try Self.runScript(["pack", resources.path] + Self.translations()).status == 0)
        // English and the others.
        let shipped = Languages.shipped(in: resources)
        // At least one that's read from the right.
        #expect(Set(shipped.map(\.id)).isSuperset(of: ["en", "de", "ar"]))
        // Each of them.
        for language in shipped where language.id != "en" {
            // Unpacked.
            let folder = try Languages.unpack(language.id, from: resources, to: support)
            // The Settings page's bundle.
            let bundle = try #require(
                Languages.texts(for: URL(fileURLWithPath: "/NotchKit_NotchKit.bundle"), in: folder))
            // A text that's translated everywhere.
            #expect(String(localized: "Appearance", bundle: bundle) != "Appearance")
            // In a sentence that's read from the right, the keys still come in their own order.
            #expect(
                String(localized: "Press ⌃⌥⌘⎋ to unlock now", bundle: bundle).contains("\u{2066}⌃⌥⌘⎋\u{2069}")
                    == (Locale.Language(identifier: language.id).characterDirection == .rightToLeft))
            // macOS knows the language from the app's own folders.
            #expect(Bundle(url: resources)?.localizations.contains(language.id) == true)
            // Nobody mistakes these for checked translations.
            #expect(language.share > 0.9 && language.share <= 1)
        }
    }

    /// Plurals follow the language's own rules, arguments may change places, and modules have their exceptions.
    @Test func pluralsAndExceptions() throws {
        // Stands for the app's data.
        let support = try Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: support) }
        // A few texts.
        let pack = LanguagePack(
            texts: [
                "Open": .plain("Öffnen"), "%lld of %@": .plain("%2$@: %1$lld"),
                "%lld songs": .plural(["one": "ein Lied", "other": "%lld Lieder"], argument: 1),
                "%@ has %lld files": .plural(
                    ["one": "%2$lld Datei in %1$@", "other": "%2$lld Dateien in %1$@"], argument: 2),
            ], modules: ["Calls": ["Open": .plain("Offen")]])
        // Written out.
        let folder = support.appendingPathComponent("de-test")
        // As the app does.
        try pack.write("de", to: folder)
        // Again, as a second copy of the app would.
        try pack.write("de", to: folder)
        // No drafts left.
        #expect(try FileManager.default.contentsOfDirectory(atPath: support.path) == ["de-test"])
        // Most modules.
        let shared = try #require(Languages.texts(for: URL(fileURLWithPath: "/Features_Timers.bundle"), in: folder))
        // One with another meaning.
        let calls = try #require(Languages.texts(for: URL(fileURLWithPath: "/Features_Calls.bundle"), in: folder))
        // German rules.
        let german = Locale(identifier: "de")
        // Each its own.
        #expect(String(localized: "Open", bundle: shared) == "Öffnen")
        // The exception.
        #expect(String(localized: "Open", bundle: calls) == "Offen")
        // Exceptions don't lose the rest.
        #expect(String(localized: "\(2) songs", bundle: calls, locale: german) == "2 Lieder")
        // One is special.
        #expect(String(localized: "\(1) songs", bundle: shared, locale: german) == "ein Lied")
        // The other way round.
        #expect(String(localized: "\(3) of \("x")", bundle: shared, locale: german) == "x: 3")
        // The second argument counts.
        #expect(String(localized: "\("Ordner") has \(1) files", bundle: shared, locale: german) == "1 Datei in Ordner")
        // And in the plural.
        #expect(
            String(localized: "\("Ordner") has \(5) files", bundle: shared, locale: german) == "5 Dateien in Ordner")
        // Without a translation it's English.
        #expect(String(localized: "Not translated", bundle: shared) == "Not translated")
    }

    /// Arabic has six plural forms.
    @Test func arabicPlurals() throws {
        // Stands for the app's data.
        let support = try Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: support) }
        // Every form says its name.
        let forms = Dictionary(uniqueKeysWithValues: ["zero", "one", "two", "few", "many", "other"].map { ($0, $0) })
        // Written out.
        let folder = support.appendingPathComponent("ar-test")
        // One text.
        try LanguagePack(texts: ["%lld songs": .plural(forms, argument: 1)]).write("ar", to: folder)
        // Read by macOS.
        let bundle = try #require(Languages.texts(for: URL(fileURLWithPath: "/Features_A.bundle"), in: folder))
        // The form of each number.
        let found = [0, 1, 2, 3, 11, 100].map {
            // With Arabic rules.
            String(localized: "\($0) songs", bundle: bundle, locale: Locale(identifier: "ar"))
        }
        // As the language wants it.
        #expect(found == ["zero", "one", "two", "few", "many", "other"])
    }

    /// A damaged file is noticed instead of showing texts in the wrong places.
    @Test func damagedPacks() throws {
        // Packed like the script does it.
        func pack(_ value: Any) throws -> Data {
            // JSON in LZMA.
            try (JSONSerialization.data(withJSONObject: value) as NSData).compressed(using: .lzma) as Data
        }
        // Two English texts.
        let keys = try pack(["A", "B"])
        // Right.
        #expect(
            try LanguagePack(data: pack(["texts": ["a", 0]]), keys: keys).texts == ["A": .plain("a")])
        // One translation too few.
        #expect(throws: (any Error).self) { try LanguagePack(data: pack(["texts": ["a"]]), keys: keys) }
        // Not a pack at all.
        #expect(throws: (any Error).self) { try LanguagePack(data: Data("x".utf8), keys: keys) }
        // Another file, another name.
        #expect(LanguagePack.fingerprint(keys, keys) != LanguagePack.fingerprint(Data(), keys))
    }

    /// Whoever chose a language that isn't in the app any more gets English, and nothing of it stays.
    @MainActor @Test(arguments: [["de"], ["ar"], ["de-DE", "en-DE"], ["xx"], []])
    func leftoversGo(chosen: [String]) throws {
        // Stands for the app's data.
        let data = try Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: data) }
        // The folder for unpacked languages.
        let support = data.appendingPathComponent("languages")
        // With one in it.
        try LanguagePack(texts: ["Open": .plain("Öffnen")]).write(
            "de", to: support.appendingPathComponent("de-0123456789ab"))
        // Something else of the app's, beside it.
        try Data("x".utf8).write(to: data.appendingPathComponent("other"))
        // Made-up settings.
        let defaults = MemoryDefaults()
        // As System Settings and the app's own picker write it.
        defaults.set(chosen, forKey: "AppleLanguages")
        // One of the app's settings.
        defaults.set(true, forKey: "island.openOnHover")
        // The choice.
        let choice = LanguageChoice(defaults: defaults, domain: "test")
        // With 24 hours.
        choice.setHourCycle(.twentyFour)
        // The app starts, with English alone.
        Languages.removeLeftovers(of: choice, shipped: ["en"], current: "en", support: support)
        // No choice any more, neither for the app nor for macOS.
        #expect(choice.language == nil && defaults.object(forKey: "AppleLanguages") == nil)
        // The hours stay, and so does everything else.
        #expect(choice.hourCycle == .twentyFour && defaults.bool(forKey: "island.openOnHover"))
        // The texts are gone, the other file isn't.
        #expect(try FileManager.default.contentsOfDirectory(atPath: data.path) == ["other"])
        // The next start finds nothing to do.
        Languages.removeLeftovers(of: choice, shipped: ["en"], current: "en", support: support)
        // The same.
        #expect(defaults.dictionaryRepresentation().count == 2)
    }

    /// The choice of a language that the app has stays, also with a country, and so do its texts.
    @MainActor @Test func goodChoicesStay() throws {
        // Stands for the folder for unpacked languages.
        let support = try Self.makeFolder()
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: support) }
        // Each with the languages of the app.
        for (chosen, shipped) in [
            // The only one, also as System Settings writes it.
            ("en", ["en"]), ("en-GB", ["en"]),
            // One of several, also from another country.
            ("de", ["en", "de"]), ("pt-PT", ["en", "pt-BR"]),
        ] {
            // Made-up settings.
            let choice = LanguageChoice(defaults: MemoryDefaults(), domain: "test")
            // Chosen.
            choice.setLanguage(chosen)
            // The app starts in another language than English.
            Languages.removeLeftovers(of: choice, shipped: shipped, current: "de", support: support)
            // As it was.
            #expect(choice.language == chosen)
        }
        // Whatever is in use stays, too.
        #expect(FileManager.default.fileExists(atPath: support.path))
    }

    /// With one language, the page and the search only know the time format; with several, everything is there.
    @MainActor @Test func pageFollowsTheLanguages() {
        // English.
        let english = Languages.Shipped(id: "en", isMachineMade: false, share: 1)
        // Two others.
        let others = ["de", "ar"].map { Languages.Shipped(id: $0, isMachineMade: true, share: 1) }
        // As the search sees a page.
        func catalog(_ languages: [Languages.Shipped]) -> SettingsCatalog {
            // An empty one.
            let catalog = SettingsCatalog()
            // With this page.
            catalog.register(CoreSettingsPages.language(languages: languages))
            // Ready.
            return catalog
        }
        // One language.
        let one = catalog([english])
        // Only the hours, on the page that links know.
        #expect(one.page(id: CorePageID.language)?.rows.map(\.id) == ["hourCycle"])
        // Nothing promises another language.
        for word in ["language", "translation", "deutsch", "العربية", "english"] {
            // Not found.
            #expect(one.search(word).isEmpty)
        }
        // The hours are.
        #expect(one.search("24").contains { $0.id == "language#hourCycle" })
        // Several.
        let several = catalog([english] + others)
        // The language, the hours and how to help.
        #expect(several.page(id: CorePageID.language)?.rows.map(\.id) == ["language", "hourCycle", "translate"])
        // Each is found by its own name.
        for word in ["deutsch", "العربية", "english"] {
            // The picker.
            #expect(several.search(word).map(\.id) == ["language#language"])
        }
    }

    /// The choice for this app is kept where macOS looks, and nothing else is touched.
    @MainActor @Test func choices() {
        // Its own settings.
        let domain = "io.github.zakiaminn.betternotchout.test-\(UUID().uuidString)"
        // Always there.
        let defaults = UserDefaults(suiteName: domain) ?? .standard
        // Gone afterwards.
        defer {
            // Its contents.
            defaults.removePersistentDomain(forName: domain)
            // Written, so the empty file can go too.
            CFPreferencesAppSynchronize(domain as CFString)
            // Nothing stays in the real folder.
            try? FileManager.default.removeItem(
                at: URL.libraryDirectory.appendingPathComponent("Preferences/\(domain).plist"))
        }
        // As the page does.
        let choice = LanguageChoice(defaults: defaults, domain: domain)
        // The Mac's languages aren't the app's choice.
        #expect(choice.language == nil && choice.hourCycle == .automatic)
        // Arabic with 24 hours.
        choice.setLanguage("ar")
        // The hours.
        choice.setHourCycle(.twentyFour)
        // Kept.
        #expect(choice.language == "ar" && choice.hourCycle == .twentyFour)
        // In the form macOS reads.
        #expect(defaults.stringArray(forKey: "AppleLanguages") == ["ar"])
        // The other one.
        choice.setHourCycle(.twelve)
        // Never both.
        #expect(
            defaults.persistentDomain(forName: domain)?.keys.filter { $0.contains("Hour") } == [
                "AppleICUForce12HourTime"
            ])
        // Back to the Mac's.
        choice.setLanguage(nil)
        // The hours too.
        choice.setHourCycle(.automatic)
        // Nothing left.
        #expect(defaults.persistentDomain(forName: domain)?.isEmpty ?? true)
    }
}
