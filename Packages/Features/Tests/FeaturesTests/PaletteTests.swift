// Foundation provides UserDefaults, dates and locales.
import Foundation
// NotchKit provides the context and web fixtures.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The features under test.
@testable import Palette
@testable import Translate

/// The palette: matching, sums, conversions, rates, files and running rows. Nothing is opened,
/// copied or fetched for real.
@MainActor
@Suite("Palette")
struct PaletteTests {
    /// English as written in the United States.
    private static let english = Locale(identifier: "en_US")

    /// Better matches score higher, and letters scattered about don't match.
    @Test func fuzzyMatching() {
        // A shorthand.
        let score = { (query: String, name: String) in
            FuzzyMatch.score(FuzzyMatch.folded(query), in: FuzzyMatch.folded(name))
        }
        // Each kind of match, best first.
        let scores = [
            score("notes", "Notes"), score("visual", "Visual Studio Code"), score("studio", "Visual Studio Code"),
            score("vis code", "Visual Studio Code"), score("vsc", "Visual Studio Code"),
            score("tudio", "Visual Studio"),
            score("vscod", "Visual Studio Code"),
        ]
        // All but the last are matches.
        let matches = scores.dropLast().compactMap(\.self)
        // In falling order.
        #expect(matches.count == scores.count - 1 && matches == matches.sorted(by: >))
        // Accents don't matter.
        #expect(score("cafe", "Café") == 1)
        // Letters in the middle of words only.
        #expect(score("ote", "Voice Trace") == nil)
        // Nothing typed.
        #expect(score("", "Notes") == nil)
    }

    /// Amounts, units and joiners as people type them.
    @Test func readsConversions() throws {
        // A shorthand.
        let read = { (text: String) in ConversionRequest(text, locale: Self.english) }
        // The classic.
        let heat = try #require(read("90 f to c"))
        // Read.
        #expect(heat.amount == 90 && heat.from == "f" && heat.to == "c")
        // Without spaces, with a sign first.
        let money = try #require(read("$1,250.50 in €"))
        // Signs become codes.
        #expect(money.amount == 1250.5 && money.from == "usd" && money.to == "eur")
        // "in" as inches and as a joiner.
        #expect(read("5 in to cm")?.from == "in" && read("1ft in in")?.to == "in")
        // Not conversions.
        #expect(read("meet in paris") == nil && read("90 f to") == nil && read("90") == nil)
        // A comma for decimals.
        #expect(ConversionRequest("1,5 km in m", locale: Locale(identifier: "de_DE"))?.amount == 1.5)
        // A point is still a decimal when it can't be grouping.
        #expect(ConversionRequest("1.5 km in m", locale: Locale(identifier: "de_DE"))?.amount == 1.5)
    }

    /// Units convert within their kind only.
    @Test(arguments: [
        ("90 f to c", 32.2222, "°C"), ("5 in to cm", 12.7, "cm"), ("10 km in miles", 6.2137, "mi"),
        ("2 cups to ml", 480, "ml"), ("100 km/h in mph", 62.1371, "mph"), ("1 gb in mb", 1000, "MB"),
        ("3 days in hours", 72, "h"), ("5 l/100km in mpg", 47.0429, "mpg"), ("80 sq ft in m2", 7.4322, "m²"),
    ])
    func convertsUnits(text: String, expected: Double, symbol: String) throws {
        // Read.
        let request = try #require(ConversionRequest(text, locale: Self.english))
        // Converted.
        let result = try #require(UnitConversion.convert(request))
        // Near enough: Foundation's cup is 240 ml.
        #expect(abs(result.value - expected) < 0.01 && result.symbol == symbol, "\(text) gave \(result)")
    }

    /// Kilograms aren't kilometres.
    @Test func refusesMixedUnits() throws {
        // Read.
        let request = try #require(ConversionRequest("5 kg to km", locale: Self.english))
        // Not converted, and not money either.
        #expect(UnitConversion.convert(request) == nil && CurrencyNames.code(for: "kg") == nil)
    }

    /// Rates are fetched once, kept between runs, and old ones are better than none.
    @Test func exchangeRates() async throws {
        // A folder of its own.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The file.
        let file = FeatureDataFile<ExchangeRates>(feature: "palette", name: "rates.json", directory: folder)
        // A clock to turn.
        let clock = TestClock()
        // The service.
        let service = FixtureFetcher { request in
            // Every euro rate, whatever is being converted.
            #expect(request.url?.absoluteString == ExchangeRateStore.address)
            // One day.
            return .text(#"{"amount":1.0,"base":"EUR","date":"2026-12-11","rates":{"USD":1.25,"GBP":0.8}}"#)
        }
        // Fetched.
        let store = ExchangeRateStore(fetcher: service, file: file, now: { clock.now })
        // Today's.
        let rates = try #require(await store.current())
        // Through the euro, both ways.
        #expect(rates.convert(50, from: "USD", to: "EUR") == 40 && rates.convert(8, from: "gbp", to: "usd") == 12.5)
        // No rate, no answer.
        #expect(rates.convert(1, from: "USD", to: "XXX") == nil)
        // A day later, without a network.
        clock.now = clock.now.addingTimeInterval(86_400)
        // A new run.
        let offline = ExchangeRateStore(fetcher: FixtureFetcher { _ in nil }, file: file, now: { clock.now })
        // Yesterday's.
        #expect(await offline.current()?.date == "2026-12-11")
        // Never any.
        let empty = ExchangeRateStore(
            fetcher: FixtureFetcher { _ in nil },
            file: FeatureDataFile(feature: "palette", name: "none.json", directory: folder))
        // Nothing.
        #expect(await empty.current() == nil)
    }

    /// Translations are asked for by word or by naming a language.
    @Test func readsTranslations() {
        // A shorthand.
        let read = { (text: String) in TranslationQuery(text, locale: Self.english) }
        // Both.
        #expect(read("translate good morning to french")?.target == "fr")
        // Only the text goes over.
        #expect(read("Good morning to French")?.text == "Good morning")
        // In the language's own name.
        #expect(read("hello in deutsch")?.target == "de")
        // The usual language.
        #expect(read("translate bonjour")?.text == "bonjour" && read("translate bonjour")?.target == nil)
        // Not a language, so not a translation.
        #expect(read("flights to paris") == nil && read("translate ") == nil)
    }

    /// Spotlight queries can't be broken out of, and names that start with the text come first.
    @Test func fileQueriesAndRanking() {
        // Quotes and stars are literal.
        #expect(SpotlightSearch.query(for: #"a"*\"#).contains(#"*a\"\*\\*"#))
        // An old exact start, a new one and a middle match.
        let files = [
            FoundFile(path: "/a/my report.pdf", name: "my report.pdf", lastUsed: .now),
            FoundFile(path: "/a/report old.pdf", name: "report old.pdf", lastUsed: .distantPast),
            FoundFile(path: "/a/report new.pdf", name: "report new.pdf", lastUsed: .now),
        ]
        // By name, then by when they were opened.
        #expect(
            SpotlightSearch.rank(files, for: "Report").map(\.name) == [
                "report new.pdf", "report old.pdf", "my report.pdf",
            ])
        // Not the insides of things.
        #expect(!SpotlightSearch.isWorthShowing(NSHomeDirectory() + "/Library/Caches/report"))
        // Nor a project's dependencies.
        #expect(!SpotlightSearch.isWorthShowing("/Users/me/site/node_modules/report/index.js"))
    }

    /// Something run often and lately is lifted; the history doesn't grow forever.
    @Test func historyLifts() {
        // Now.
        let now = Date(timeIntervalSinceReferenceDate: 0)
        // Run three times.
        var uses = PaletteHistory.adding("a", to: PaletteHistory.adding("a", to: [], at: now), at: now)
        // Once.
        uses = PaletteHistory.adding("b", to: uses, at: now)
        // Counted, newest first.
        #expect(uses.map(\.id) == ["b", "a"] && uses.last?.count == 2)
        // More often is more.
        #expect(PaletteHistory.boost(for: uses[1], at: now) > PaletteHistory.boost(for: uses[0], at: now))
        // A month later it hardly counts.
        #expect(PaletteHistory.boost(for: uses[1], at: now.addingTimeInterval(30 * 86_400)) < 0.02)
        // Many more.
        for index in 0..<100 { uses = PaletteHistory.adding("c\(index)", to: uses, at: now) }
        // The limit.
        #expect(uses.count == PaletteHistory.limit)
    }

    /// Records what the palette opens and copies.
    @MainActor
    private final class Recorder {
        /// Opened pages and files.
        var opened: [URL] = []
        /// Copied text.
        var copied: [String] = []
        /// Commands run.
        var ran: [String] = []
        /// How often the island was closed.
        var closed = 0
    }

    /// Files from memory.
    private struct MemoryFiles: FileSearching {
        /// The files.
        let files: [FoundFile]

        /// The ones whose names contain a text.
        /// - Parameters:
        ///   - text: The text.
        ///   - limit: The most to give back.
        func files(named text: String, limit: Int) async -> [FoundFile] {
            // By name.
            Array(files.filter { $0.name.localizedCaseInsensitiveContains(text) }.prefix(limit))
        }
    }

    /// Starts a palette with two commands and one file, opened.
    /// - Parameter recorder: Records what it does.
    private func open(_ recorder: Recorder) async throws -> (PaletteFeature, FeatureContext) {
        // Closing is counted.
        let activities = ActivityCenter()
        // Each time.
        activities.closeIslandHandler = { recorder.closed += 1 }
        // Settings of its own.
        let context = FeatureContext(
            featureID: PaletteFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: activities)
        // Two commands.
        context.commands.add(
            CommandSource(id: "test") {
                // With letters in common.
                ["Mute Microphone", "Make Window Bigger"].map { title in
                    // Recorded.
                    IslandCommand(id: title, title: title, systemImage: "bolt") { recorder.ran.append(title) }
                }
            })
        // Rates from memory.
        let rates = ExchangeRateStore(
            fetcher: FixtureFetcher { _ in .text(#"{"date":"2026-12-11","rates":{"USD":1.25}}"#) },
            file: FeatureDataFile(
                feature: "palette", name: "rates.json",
                directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)))
        // The feature.
        let feature = PaletteFeature(
            context: context,
            environment: PaletteEnvironment(
                files: MemoryFiles(files: [FoundFile(path: "/a/Microscope.pdf", name: "Microscope.pdf")]), rates: rates,
                open: { recorder.opened.append($0) }, copy: { recorder.copied.append($0) }, fileDelay: .zero,
                now: { Date(timeIntervalSinceReferenceDate: 0) }))
        // Started.
        try await feature.start()
        // Opened.
        feature.visibilityChanged(true)
        // Listed.
        await feature.loading?.value
        // Ready.
        return (feature, context)
    }

    /// Types a query and waits for every answer.
    /// - Parameters:
    ///   - query: The query.
    ///   - feature: The palette.
    private func type(_ query: String, in feature: PaletteFeature) async {
        // Typed.
        feature.model.query = query
        // What's known.
        await feature.searching?.value
        // The rest.
        await feature.gathering?.value
    }

    /// Commands, files and searches appear in order, run, and come first next time.
    @Test func findsAndRuns() async throws {
        // Records.
        let recorder = Recorder()
        // Open.
        let (feature, context) = try await open(recorder)
        // Nothing run yet, so nothing shown.
        await feature.searching?.value
        // Empty.
        #expect(feature.model.rows.isEmpty)
        // Part of a name.
        await type("micro", in: feature)
        // The command, the file, then what can be done with any text.
        #expect(
            feature.model.rows.map(\.id).prefix(3) == ["Mute Microphone", "file./a/Microscope.pdf", "palette.web"])
        // Return.
        feature.run(feature.model.rows[0])
        // Closed first, then run.
        #expect(recorder.ran == ["Mute Microphone"] && recorder.closed == 1)
        // Down to the file.
        feature.model.move(by: 1)
        // Run.
        feature.run(try #require(feature.model.rows.first { $0.id == feature.model.selection }))
        // Opened.
        #expect(recorder.opened.map(\.path) == ["/a/Microscope.pdf"])
        // Closed and opened again.
        feature.visibilityChanged(false)
        // Forgotten.
        #expect(feature.model.rows.isEmpty && feature.model.query.isEmpty)
        // Open.
        feature.visibilityChanged(true)
        // Listed.
        await feature.loading?.value
        // Answered.
        await feature.searching?.value
        // What was run comes without typing.
        #expect(feature.model.rows.map(\.id) == ["Mute Microphone"])
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }

    /// Sums and conversions come first and are copied without grouping.
    @Test func answers() async throws {
        // Records.
        let recorder = Recorder()
        // Open.
        let (feature, context) = try await open(recorder)
        // A sum.
        await type("1000 * 12", in: feature)
        // First, and copied plainly.
        feature.run(try #require(feature.model.rows.first))
        // As pasted.
        #expect(recorder.copied == ["12000"])
        // A lone number isn't a sum.
        await type("2026", in: feature)
        // Only searches.
        #expect(feature.model.rows.first?.id == "palette.web")
        // Units.
        await type("5 in to cm", in: feature)
        // With the unit.
        #expect(feature.model.rows.first?.title.hasSuffix(" cm") == true)
        // Money.
        await type("50 usd in eur", in: feature)
        // First and chosen, though it came last.
        #expect(feature.model.rows.first?.id == "palette.answer" && feature.model.selection == "palette.answer")
        // Copied.
        feature.run(try #require(feature.model.rows.first))
        // Forty euros.
        #expect(recorder.copied.last == "40")
        // Turned off.
        context.settings[PaletteSettings.convertsCurrency] = false
        // Again.
        await type("60 usd in eur", in: feature)
        // No answer.
        #expect(!feature.model.rows.contains { $0.id == "palette.answer" })
        // A keyword picks the engine and comes first.
        await type("yt lofi", in: feature)
        // Run.
        feature.run(try #require(feature.model.rows.first))
        // On YouTube.
        #expect(recorder.opened.last?.host() == "www.youtube.com")
        // Stopped.
        await feature.stop()
    }
}

/// A clock a test turns by hand.
private final class TestClock: @unchecked Sendable {
    /// Guards the time.
    private let lock = NSLock()
    /// The time.
    private var date = Date(timeIntervalSinceReferenceDate: 0)

    /// The time, read and set from any thread.
    var now: Date {
        // Read under the lock.
        get { lock.withLock { date } }
        // Set under the lock.
        set { lock.withLock { date = newValue } }
    }
}
