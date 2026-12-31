// Foundation provides Date and FileManager.
import Foundation
// NotchKit provides the feature protocol, tabs, popups and secrets.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the tab's view.
import SwiftUI
// SystemBridge provides the clip recorder.
import SystemBridge

/// The Song ID feature's settings.
enum SongIDSettings {
    /// The Shortcut that recognizes music (empty means none chosen).
    static let shortcutName = SettingKey<String>("songID.shortcut", default: "")
    /// Fall back to AcoustID when the Shortcut finds nothing (off by default: it sends a fingerprint).
    static let useAcoustID = SettingKey<Bool>("songID.acoustID", default: false)
}

/// The library and progress, for the tab.
@MainActor
@Observable
final class SongIDModel {
    /// History and bookmarks.
    var library = SongLibrary()
    /// Whether a song is being identified.
    var isListening = false
}

/// Identifies the song playing, keeps a local history (at most 500) and bookmarks (MUS-14).
///
/// It runs the Shortcut the user picks, which can use the system's music recognition. When that
/// finds nothing and the user has turned AcoustID on with their own key, it records 12 seconds
/// of what the Mac plays (never the microphone), fingerprints it with Chromaprint's `fpcalc`
/// and asks AcoustID. Only the fingerprint is sent; the recording is deleted at once.
@MainActor
final class SongIDFeature: Feature {
    /// Stable key; also names its settings (`songID.*`).
    static let id: FeatureID = "songID"
    /// Its place in Settings.
    static let group: FeatureGroup = .music
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Song ID", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Find out what's playing and keep a history of songs you looked up.", bundle: .texts)
    }
    /// The recordable shortcut.
    static let identifyShortcut = FeatureShortcut(id, "identify")
    /// The Keychain account for the AcoustID key.
    static let keyAccount = "songID.acoustID"
    /// How long the AcoustID clip is.
    static let clipSeconds = 12.0
    /// Popups replace each other in this group.
    static let popupGroup = "songID"
    /// The running instance, for the settings page's clear button.
    private(set) static weak var running: SongIDFeature?

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The user's Shortcuts.
    private let shortcuts: any ShortcutRunning
    /// Records clips for AcoustID.
    private let recorder: any AudioClipRecording
    /// Fingerprints clips.
    private let fingerprinter: any Fingerprinting
    /// The network, for AcoustID.
    private let http: any HTTPFetching
    /// The AcoustID key's home.
    private let secrets: any SecretStore
    /// Where the library is stored.
    private let file: FeatureDataFile<SongLibrary>
    /// The clock.
    private let now: @MainActor () -> Date
    /// The tab's state.
    let model = SongIDModel()
    /// The identification in progress.
    private var identifyTask: Task<Void, Never>?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real services.
        self.init(
            context: context, shortcuts: SystemShortcuts(), recorder: SystemAudioClipRecorder(),
            fingerprinter: ChromaprintTool(), http: URLSessionFetcher(), secrets: KeychainStore(),
            file: FeatureDataFile(feature: Self.id, name: "library.json"), now: { Date() })
    }

    /// Creates the feature with its services (tests pass doubles).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - shortcuts: The user's Shortcuts.
    ///   - recorder: Records clips.
    ///   - fingerprinter: Fingerprints clips.
    ///   - http: The network.
    ///   - secrets: The Keychain.
    ///   - file: Where the library lives.
    ///   - now: The clock.
    init(
        context: FeatureContext, shortcuts: any ShortcutRunning, recorder: any AudioClipRecording,
        fingerprinter: any Fingerprinting, http: any HTTPFetching, secrets: any SecretStore,
        file: FeatureDataFile<SongLibrary>, now: @escaping @MainActor () -> Date
    ) {
        // Keep each.
        self.context = context
        // Shortcuts.
        self.shortcuts = shortcuts
        // Recorder.
        self.recorder = recorder
        // Fingerprints.
        self.fingerprinter = fingerprinter
        // Network.
        self.http = http
        // Keychain.
        self.secrets = secrets
        // Storage.
        self.file = file
        // Clock.
        self.now = now
    }

    /// Loads the library and adds the button, shortcut and tab.
    func start() async throws {
        // The stored library.
        model.library = file.load() ?? SongLibrary()
        // The header button.
        context.addHeaderButton(
            IslandHeaderButton(
                id: "songID.identify", title: String(localized: "Identify Song", bundle: .texts),
                systemImage: "waveform.and.magnifyingglass", activeSystemImage: "waveform",
                isActive: { [model] _ in model.isListening }
            ) { [weak self] _ in self?.identify() })
        // The shortcut.
        context.onShortcut(Self.identifyShortcut) { [weak self] in self?.identify() }
        // The tab.
        context.addTab(
            IslandTab(
                id: "songID", title: String(localized: "Songs", bundle: .texts), systemImage: "music.note.list",
                preferredHeight: 170
            ) { [model, weak self] in
                // History and bookmarks.
                SongIDView(model: model, onIdentify: { self?.identify() }, onBookmark: { self?.toggleBookmark($0) })
            })
        // A running identification is cancelled on stop.
        context.resources.track(.task) { [weak self] in
            // Cancel it.
            self?.identifyTask?.cancel()
            // Forget it.
            self?.identifyTask = nil
        }
        // Reachable from Settings.
        Self.running = self
        // Note the start.
        context.logger.info("song id started with \(self.model.library.history.count) songs")
    }

    /// Releases everything.
    func stop() async {
        // Everything.
        context.resources.releaseAll()
        // Not listening.
        model.isListening = false
        // No longer reachable.
        if Self.running === self { Self.running = nil }
        // Note the stop.
        context.logger.info("song id stopped")
    }

    /// Starts identifying, unless already doing so.
    func identify() {
        // One at a time.
        guard identifyTask == nil else { return }
        // Run it.
        identifyTask = Task { @MainActor [weak self] in
            // Do the work.
            await self?.runIdentification()
            // Done.
            self?.identifyTask = nil
        }
    }

    /// Identifies the song: the Shortcut, then AcoustID if allowed; shows and stores the answer.
    func runIdentification() async {
        // Listening.
        model.isListening = true
        // Not any more when done.
        defer { model.isListening = false }
        // The settings.
        let settings = context.settings
        // The chosen Shortcut.
        let shortcut = settings[SongIDSettings.shortcutName]
        // The AcoustID key, when turned on.
        let key = settings[SongIDSettings.useAcoustID] ? secrets.secret(for: Self.keyAccount) : nil
        // Nothing set up.
        guard !shortcut.isEmpty || key != nil else {
            // Say what to do.
            show("gearshape", String(localized: "Choose a Shortcut for Song ID in Settings", bundle: .texts))
            // Done.
            return
        }
        // Say it's listening.
        show("waveform", String(localized: "Listening…", bundle: .texts), duration: 20)
        // The answer.
        var match: SongMatch?
        // What went wrong, if nothing matched.
        var problem: String?
        // The Shortcut first.
        if !shortcut.isEmpty {
            // Run it.
            do {
                // Its output.
                let text = try await shortcuts.run(shortcut)
                // A song in it.
                if let song = ShortcutOutput.parse(text) {
                    // Found.
                    match = SongMatch(title: song.title, artist: song.artist, date: now(), source: .shortcut)
                }
            } catch {
                // Note it.
                context.logger.error("song id shortcut failed: \(String(describing: error))")
                // Say so if nothing else works.
                problem = String(localized: "The Shortcut didn't finish", bundle: .texts)
            }
        }
        // Stopped meanwhile.
        guard !Task.isCancelled else { return }
        // AcoustID next.
        if match == nil, let key {
            // Try it.
            do {
                // Its answer.
                match = try await lookUp(key: key)
                // AcoustID answered but knew nothing: say "no match" rather than the Shortcut's trouble.
                if match == nil { problem = nil }
            } catch let error as SongIDProblem {
                // A known reason.
                problem = error.message
            } catch {
                // Note it.
                context.logger.error("song id acoustid failed: \(String(describing: error))")
                // Say so.
                problem = String(localized: "AcoustID didn't answer", bundle: .texts)
            }
        }
        // Stopped meanwhile.
        guard !Task.isCancelled else { return }
        // Found.
        if let match {
            // Into the history.
            model.library.add(match)
            // Stored.
            save()
            // Shown.
            show("music.note", match.line, duration: 6)
        } else {
            // Not found.
            show("questionmark.circle", problem ?? String(localized: "No match found", bundle: .texts))
        }
    }

    /// Records a clip, fingerprints it and asks AcoustID.
    /// - Parameter key: The user's AcoustID key.
    private func lookUp(key: String) async throws -> SongMatch? {
        // Chromaprint is needed.
        guard fingerprinter.isAvailable else { throw SongIDProblem.noFingerprinter }
        // What the Mac plays.
        let clip = try await recorder.record(seconds: Self.clipSeconds)
        // Silence: nothing playing, or System Audio Recording is off.
        guard !clip.isSilent else { throw SongIDProblem.silence }
        // A file for the tool.
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("songid-\(UUID().uuidString).wav")
        // Deleted straight after.
        defer { try? FileManager.default.removeItem(at: wav) }
        // Written.
        try clip.wavData().write(to: wav)
        // Fingerprinted.
        let print = try await fingerprinter.fingerprint(wav)
        // The request.
        guard let request = AcoustID.request(fingerprint: print.fingerprint, duration: print.duration, key: key) else {
            // Can't happen with the fixed endpoint.
            return nil
        }
        // Asked.
        let data = try await http.successfulData(for: request)
        // The best match.
        return try AcoustID.parse(data, date: now())
    }

    /// Bookmarks a song, or removes its bookmark.
    /// - Parameter id: The song.
    func toggleBookmark(_ id: UUID) {
        // Toggle.
        model.library.toggleBookmark(id)
        // Stored.
        save()
    }

    /// Empties the history (bookmarks stay).
    func clearHistory() {
        // Empty.
        model.library.clearHistory()
        // Stored.
        save()
    }

    /// Writes the library.
    private func save() {
        // To disk.
        do {
            // Atomically.
            try file.save(model.library)
        } catch {
            // Note it.
            context.logger.error("song id couldn't save: \(String(describing: error))")
        }
    }

    /// Shows a popup in the Song ID group.
    /// - Parameters:
    ///   - symbol: Its icon.
    ///   - title: Its text.
    ///   - duration: How long.
    private func show(_ symbol: String, _ title: String, duration: TimeInterval = 3) {
        // Replaces the last Song ID popup.
        context.showPopup(IslandPopup(systemImage: symbol, title: title, duration: duration, group: Self.popupGroup))
    }
}

/// Why AcoustID couldn't be asked.
enum SongIDProblem: Error, Equatable {
    /// `fpcalc` isn't installed.
    case noFingerprinter
    /// The clip was silent.
    case silence

    /// What to tell the user.
    var message: String {
        // By case.
        switch self {
        // Missing tool.
        case .noFingerprinter: String(localized: "Install Chromaprint's fpcalc to use AcoustID", bundle: .texts)
        // Silence.
        case .silence: String(localized: "Nothing was heard. Is System Audio Recording on?", bundle: .texts)
        }
    }
}
