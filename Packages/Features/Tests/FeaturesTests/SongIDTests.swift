// Foundation provides Data, Date, URL and UserDefaults.
import Foundation
// NotchKit provides the context, fixtures and secret store.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the clip double.
import SystemBridge
// Swift Testing.
import Testing

// The feature under test.
@testable import SongID

/// A Shortcut runner that runs nothing: it returns a set answer.
struct FakeShortcuts: ShortcutRunning {
    /// What `run` returns, or nil to fail.
    let output: String?

    /// No Shortcuts.
    func list() async throws -> [String] {
        // Empty.
        []
    }

    /// Returns the set answer.
    /// - Parameter name: Ignored.
    func run(_ name: String) async throws -> String {
        // The answer, or a failure.
        guard let output else { throw ToolError.failed(1) }
        // Done.
        return output
    }
}

/// A fingerprinter that reads nothing.
struct FakeFingerprinter: Fingerprinting {
    /// Whether it's "installed".
    let isAvailable: Bool

    /// A set fingerprint.
    /// - Parameter file: Checked to exist.
    func fingerprint(_ file: URL) async throws -> (fingerprint: String, duration: Int) {
        // The clip was written.
        guard FileManager.default.fileExists(atPath: file.path) else { throw ToolError.missing }
        // Made up.
        return ("AQADtFake", 12)
    }
}

/// Counts requests, safely across tasks.
final class SongIDRequestLog: @unchecked Sendable {
    /// The lock.
    private let lock = NSLock()
    /// The bodies seen.
    private var bodies: [String] = []

    /// Records one.
    /// - Parameter request: The request.
    func add(_ request: URLRequest) {
        // Locked.
        lock.withLock { bodies.append(String(decoding: request.httpBody ?? Data(), as: UTF8.self)) }
    }

    /// Everything seen.
    var all: [String] {
        // Locked.
        lock.withLock { bodies }
    }
}

/// Song ID: parsing, the library's limits, AcoustID fixtures and the whole flow, offline.
@MainActor
struct SongIDTests {
    /// An AcoustID answer: a weak match and a strong one.
    nonisolated static let acoustIDAnswer = Data(
        """
        {"status":"ok","results":[
          {"id":"a","score":0.3,"recordings":[{"title":"Wrong Song","artists":[{"name":"Nobody"}]}]},
          {"id":"b","score":0.92,"recordings":[{"title":"Test Song","artists":[{"name":"Band A"},{"name":"Band B"}],
            "releasegroups":[{"title":"Test Album"}]}]}
        ]}
        """.utf8)

    /// The Shortcut's output, in each shape users make.
    @Test func parsesShortcutOutput() {
        // Two lines.
        #expect(ShortcutOutput.parse("Song Title\nSome Artist\n")! == ("Song Title", "Some Artist"))
        // A dash.
        #expect(ShortcutOutput.parse("Song Title - Some Artist")! == ("Song Title", "Some Artist"))
        // "by".
        #expect(ShortcutOutput.parse("Song Title by Some Artist")! == ("Song Title", "Some Artist"))
        // JSON.
        #expect(
            ShortcutOutput.parse(#"{"title":"Song Title","artist":"Some Artist"}"#)! == ("Song Title", "Some Artist"))
        // A bare title.
        #expect(ShortcutOutput.parse("Instrumental")! == ("Instrumental", nil))
        // Nothing, or a no-match message.
        #expect(ShortcutOutput.parse("  ") == nil && ShortcutOutput.parse("No match found") == nil)
    }

    /// History stops at 500; bookmarks survive trimming and clearing.
    @Test func libraryLimits() {
        // Empty.
        var library = SongLibrary()
        // The first song.
        let first = SongMatch(title: "First", artist: nil, date: Date(timeIntervalSince1970: 0), source: .shortcut)
        // Added.
        library.add(first)
        // Bookmarked.
        library.toggleBookmark(first.id)
        // 500 more.
        for index in 0..<500 {
            library.add(SongMatch(title: "Song \(index)", artist: nil, date: Date(), source: .shortcut))
        }
        // Capped, newest first, the first trimmed away.
        #expect(
            library.history.count == 500 && library.history.first?.title == "Song 499"
                && !library.history.contains(first))
        // Still bookmarked.
        #expect(library.isBookmarked(first.id))
        // Cleared.
        library.clearHistory()
        // History empty, bookmark kept.
        #expect(library.history.isEmpty && library.bookmarks == [first])
        // Unbookmarked.
        library.toggleBookmark(first.id)
        // Gone.
        #expect(library.bookmarks.isEmpty)
    }

    /// AcoustID requests carry the fingerprint in the body; answers pick the best strong match.
    @Test func acoustIDFixtures() throws {
        // A fake key.
        let fakeKey = "test-acoustid"
        // The request.
        let request = try #require(AcoustID.request(fingerprint: "AQAD+/x", duration: 12, key: fakeKey))
        // A form POST to the lookup.
        #expect(request.httpMethod == "POST" && request.url?.absoluteString == "https://api.acoustid.org/v2/lookup")
        // The body.
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        // Every field, encoded; nothing in the URL.
        #expect(
            body.contains("client=test-acoustid") && body.contains("duration=12") && body.contains("fingerprint=AQAD")
                && request.url?.query == nil)
        // The answer.
        let match = try #require(try AcoustID.parse(Self.acoustIDAnswer, date: Date(timeIntervalSince1970: 0)))
        // The strong one.
        #expect(
            match.title == "Test Song" && match.artist == "Band A, Band B" && match.album == "Test Album"
                && match.source == .acoustID)
        // Only weak results: none.
        #expect(
            try AcoustID.parse(
                Data(#"{"status":"ok","results":[{"score":0.2,"recordings":[{"title":"X"}]}]}"#.utf8), date: Date())
                == nil)
        // An error answer.
        #expect(throws: AcoustIDError.rejected) { try AcoustID.parse(Data(#"{"status":"error"}"#.utf8), date: Date()) }
        // fpcalc's output.
        #expect(ChromaprintOutput.parse(Data(#"{"duration": 12.04, "fingerprint": "AQADtE"}"#.utf8))! == ("AQADtE", 12))
    }

    /// Builds a feature with doubles.
    /// - Parameters:
    ///   - shortcut: The Shortcut's output (nil fails).
    ///   - clip: What the recorder returns.
    ///   - fpcalc: Whether fpcalc is "installed".
    ///   - log: Records network requests.
    ///   - directory: Where the library is stored.
    static func feature(
        shortcut: String?, clip: AudioClip, fpcalc: Bool, log: SongIDRequestLog, directory: URL, popups: PopupRecorder
    ) -> (SongIDFeature, FeatureContext, MemorySecretStore) {
        // The Keychain double.
        let secrets = MemorySecretStore()
        // The context.
        let context = FeatureContext(
            featureID: SongIDFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: popups.center())
        // The network, answered from the fixture.
        let http = FixtureFetcher { request in
            // Logged.
            log.add(request)
            // The answer.
            return .init(body: SongIDTests.acoustIDAnswer)
        }
        // The feature.
        let feature = SongIDFeature(
            context: context, shortcuts: FakeShortcuts(output: shortcut), recorder: MemoryClipRecorder(clip),
            fingerprinter: FakeFingerprinter(isAvailable: fpcalc), http: http, secrets: secrets,
            file: FeatureDataFile(feature: SongIDFeature.id, name: "library.json", directory: directory),
            now: { Date(timeIntervalSince1970: 1_000) })
        // Done.
        return (feature, context, secrets)
    }

    /// The Shortcut's answer is shown, stored, and reloaded on the next start.
    @Test func identifiesWithTheShortcut() async throws {
        // A temporary folder.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: directory) }
        // Popups.
        let popups = PopupRecorder()
        // Requests.
        let log = SongIDRequestLog()
        // A feature whose Shortcut knows the song.
        let (feature, context, _) = Self.feature(
            shortcut: "Song Title\nSome Artist", clip: AudioClip(samples: [], sampleRate: 1), fpcalc: false, log: log,
            directory: directory, popups: popups)
        // Not set up: says what to do, runs nothing.
        try await feature.start()
        // Ask.
        await feature.runIdentification()
        // Told to pick a Shortcut.
        #expect(popups.popups.last?.title == "Choose a Shortcut for Song ID in Settings")
        // Pick one.
        context.settings[SongIDSettings.shortcutName] = "Recognize"
        // Ask again.
        await feature.runIdentification()
        // Shown and stored.
        #expect(popups.popups.last?.title == "Song Title — Some Artist" && feature.model.library.history.count == 1)
        // No network.
        #expect(log.all.isEmpty)
        // Stop.
        await feature.stop()
        // A new instance reads the same file.
        let (again, _, _) = Self.feature(
            shortcut: nil, clip: AudioClip(samples: [], sampleRate: 1), fpcalc: false, log: log, directory: directory,
            popups: popups)
        // Start.
        try await again.start()
        // Reloaded.
        #expect(again.model.library.history.first?.title == "Song Title")
        // Stop.
        await again.stop()
    }

    /// AcoustID is used only when turned on with a key; silence and a missing fpcalc are explained.
    @Test func acoustIDFallback() async throws {
        // A temporary folder.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: directory) }
        // Popups.
        let popups = PopupRecorder()
        // Requests.
        let log = SongIDRequestLog()
        // A quiet tone (not silence).
        let tone = AudioClip(samples: (0..<1_000).map { Float(sin(Double($0) / 5)) * 0.1 }, sampleRate: 1_000)
        // The Shortcut fails.
        let (feature, context, secrets) = Self.feature(
            shortcut: nil, clip: tone, fpcalc: true, log: log, directory: directory, popups: popups)
        // Start.
        try await feature.start()
        // A Shortcut is chosen; AcoustID is off.
        context.settings[SongIDSettings.shortcutName] = "Recognize"
        // Ask.
        await feature.runIdentification()
        // The Shortcut's trouble, and no network.
        #expect(popups.popups.last?.title == "The Shortcut didn't finish" && log.all.isEmpty)
        // AcoustID on, with a key.
        context.settings[SongIDSettings.useAcoustID] = true
        // A fake key.
        let fakeKey = "test-acoustid"
        // Saved.
        secrets.setSecret(fakeKey, for: SongIDFeature.keyAccount)
        // Ask.
        await feature.runIdentification()
        // Found through AcoustID, with one request.
        #expect(popups.popups.last?.title == "Test Song — Band A, Band B" && log.all.count == 1)
        // Stored with its source.
        #expect(feature.model.library.history.first?.source == .acoustID)
        // Stop.
        await feature.stop()
        // Silence.
        let (quiet, quietContext, quietSecrets) = Self.feature(
            shortcut: nil, clip: AudioClip(samples: Array(repeating: 0, count: 100), sampleRate: 100), fpcalc: true,
            log: log,
            directory: directory, popups: popups)
        // Start.
        try await quiet.start()
        // AcoustID only.
        quietContext.settings[SongIDSettings.useAcoustID] = true
        // With a key.
        quietSecrets.setSecret(fakeKey, for: SongIDFeature.keyAccount)
        // Ask.
        await quiet.runIdentification()
        // Explained, nothing sent.
        #expect(popups.popups.last?.title == "Nothing was heard. Is System Audio Recording on?" && log.all.count == 1)
        // Stop.
        await quiet.stop()
        // No fpcalc.
        let (bare, bareContext, bareSecrets) = Self.feature(
            shortcut: nil, clip: tone, fpcalc: false, log: log, directory: directory, popups: popups)
        // Start.
        try await bare.start()
        // AcoustID only.
        bareContext.settings[SongIDSettings.useAcoustID] = true
        // With a key.
        bareSecrets.setSecret(fakeKey, for: SongIDFeature.keyAccount)
        // Ask.
        await bare.runIdentification()
        // Explained, nothing sent.
        #expect(popups.popups.last?.title == "Install Chromaprint's fpcalc to use AcoustID" && log.all.count == 1)
        // Stop.
        await bare.stop()
    }
}
