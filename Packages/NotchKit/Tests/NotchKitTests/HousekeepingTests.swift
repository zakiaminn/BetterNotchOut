// Foundation provides FileManager and UserDefaults.
import Foundation
// NotchUI provides the motion system.
import NotchUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// A made-up Mac: a home folder, a settings domain and a Keychain that nothing else uses.
@MainActor
final class MadeUpMac {
    /// The home folder.
    let home: URL
    /// Where the app keeps things in it.
    let places: AppPlaces
    /// The app's settings.
    let defaults: UserDefaults
    /// Typed access to them.
    let settings: SettingsStore
    /// The Keychain.
    let secrets = MemorySecretStore()
    /// The features.
    let features: FeatureRegistry
    /// What was asked for, in order.
    var log: [String] = []
    /// Why the helper won't go.
    var helperProblem: String?
    /// Whether the app can be moved to the Trash.
    var canTrash = true

    /// Makes an empty one.
    /// - Parameter types: The app's features.
    init(features types: [any Feature.Type] = []) throws {
        // A name no app has, which is also the settings domain.
        let bundleID = "io.github.zakiaminn.betternotchout.test-\(UUID().uuidString)"
        // A folder of its own.
        home = FileManager.default.temporaryDirectory.appendingPathComponent(bundleID, isDirectory: true)
        // Everything's inside it.
        places = AppPlaces(home: home, identity: AppIdentity(bundleID: bundleID))
        // There from the start, as on every Mac.
        try FileManager.default.createDirectory(at: places.support, withIntermediateDirectories: true)
        // The domain.
        defaults = try #require(UserDefaults(suiteName: bundleID))
        // On top of it.
        settings = SettingsStore(defaults: defaults)
        // With nothing around them.
        features = FeatureRegistry(
            featureTypes: types, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            buttons: HeaderButtonRegistry(), status: StatusRegistry(), activities: ActivityCenter(),
            homeCards: HomeCardRegistry(), commands: CommandRegistry(), screenLock: ScreenLock(),
            glances: GlanceCenter())
    }

    /// The housekeeper, with stand-ins that only note what they were asked.
    func housekeeper() -> Housekeeper {
        // Everything injected.
        Housekeeper(
            places: places, settings: settings, features: features,
            tools: HousekeepingTools(
                secrets: secrets,
                removeLoginItem: { [unowned self] in
                    // Noted.
                    log.append("loginItem")
                    // Worked.
                    return nil
                },
                removeHelper: { [unowned self] in
                    // Noted.
                    log.append("helper")
                    // As the test wants it.
                    return helperProblem
                },
                forgetPermissions: { [unowned self] bundleID in
                    // Noted, with whose.
                    log.append("permissions \(bundleID == places.defaultsDomain)")
                    // Worked.
                    return true
                },
                trashApp: { [unowned self] in
                    // Noted.
                    log.append("app")
                    // As the test wants it.
                    return canTrash
                },
                finishLater: { [unowned self] _ in log.append("later") },
                leave: { [unowned self] in log.append("leave") },
                relaunch: { [unowned self] in log.append("relaunch") }))
    }

    /// Writes a file into the app's folder.
    /// - Parameters:
    ///   - path: The path in it.
    ///   - text: The content.
    @discardableResult
    func write(_ path: String, _ text: String = "x") throws -> URL {
        // The place.
        let url = places.support.appendingPathComponent(path)
        // Its folder.
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The content.
        try Data(text.utf8).write(to: url)
        // For the test.
        return url
    }

    /// Whether a file is in the app's folder.
    /// - Parameter path: The path in it.
    func has(_ path: String) -> Bool {
        // Looked up.
        FileManager.default.fileExists(atPath: places.support.appendingPathComponent(path).path)
    }

    /// Everything the app has stored.
    var stored: [String: Any] {
        // The whole domain.
        defaults.persistentDomain(forName: places.defaultsDomain) ?? [:]
    }

    /// Takes the made-up Mac away again.
    deinit {
        // Its folder.
        try? FileManager.default.removeItem(at: home)
        // Its settings.
        UserDefaults.standard.removePersistentDomain(forName: places.defaultsDomain)
        // Written out now, so that the empty file macOS leaves can go too.
        CFPreferencesAppSynchronize(places.defaultsDomain as CFString)
        // In the real folder, but under a name that only this test had.
        try? FileManager.default.removeItem(
            at: URL(fileURLWithPath: NSHomeDirectory())
                .appendingPathComponent("Library/Preferences/\(places.defaultsDomain).plist"))
    }
}

/// A feature that writes into another program's file.
@MainActor
final class HookingTestFeature: Feature {
    /// Its ID.
    static let id: FeatureID = "test.hooking"
    /// Anywhere.
    static let group: FeatureGroup = .code
    /// Its name.
    static let displayName = "Hooking"
    /// What it can't take back; one made-up home folder's path is the key, so tests don't disturb each other.
    static var problems: [String: [String]] = [:]
    /// The homes it was asked to clean.
    static var cleaned: Set<String> = []

    /// Needs nothing.
    init(context: FeatureContext) {}
    /// Nothing to start.
    func start() async throws {}
    /// Nothing to stop.
    func stop() async {}

    /// Notes that it was asked.
    static func undoOutsideChanges(places: AppPlaces, settings: SettingsStore) async -> [String] {
        // For the test.
        cleaned.insert(places.home.path)
        // As the test wants it.
        return problems[places.home.path] ?? []
    }
}

/// Tests for the copy's own names, clearing the cache, resetting and uninstalling (APP-05, APP-06). Nothing in
/// here knows a real folder, a real Keychain entry or the app's real settings.
@MainActor
@Suite("Housekeeping")
struct HousekeepingTests {
    /// Every copy of the app has its own places, and the released one keeps its old ones.
    @Test func copiesDontShareAnything() {
        // The released app.
        let release = AppIdentity(bundleID: AppLifecycle.releaseBundleID)
        // As it always was.
        #expect(release.folderName == "BetterNotchOut" && release.keychainService == AppLifecycle.releaseBundleID)
        // A build from source.
        let dev = AppIdentity(bundleID: "\(AppLifecycle.releaseBundleID).dev")
        // Its own folder.
        #expect(dev.folderName == "BetterNotchOut dev" && !dev.isRelease)
        // Its own secrets.
        #expect(
            Set([dev.keychainService, dev.faceUnlockService])
                .isDisjoint(with: [release.keychainService, release.faceUnlockService]))
        // Somebody else's identifier can't lead out of the folder.
        #expect(!AppIdentity(bundleID: "a/../b").folderName.contains("/"))
        // Tests are neither.
        #expect(!AppIdentity.current.isRelease && AppIdentity.current.bundleID != dev.bundleID)
        // And stay out of the real library.
        #expect(!AppPlaces.current.support.path.contains("Library/Application Support"))
    }

    /// Clearing the cache deletes what can be made again, and nothing else.
    @Test func cacheIsClearedAlone() async throws {
        // A Mac with some files.
        let mac = try MadeUpMac()
        // Can be downloaded again.
        try mac.write("palette/rates.json", String(repeating: "x", count: 10_000))
        // Can't.
        try mac.write("activity/history.json")
        // The one that does it.
        let housekeeper = mac.housekeeper()
        // At least what's in it.
        #expect(await housekeeper.cacheSize() >= 10_000)
        // Cleared.
        await housekeeper.clearCache()
        // Gone, and the rest is there.
        #expect(!mac.has("palette/rates.json") && mac.has("activity/history.json"))
        // Nothing left to clear.
        #expect(await housekeeper.cacheSize() == 0)
    }

    /// Resetting the settings keeps the histories and passwords.
    @Test func resetKeepsData() async throws {
        // A Mac with everything.
        let mac = try MadeUpMac(features: [HookingTestFeature.self])
        // A setting.
        mac.settings[CoreSettings.hoverOpenDelay] = 1
        // A password.
        mac.secrets.setSecret("key", for: "stocks.finnhub")
        // Something arranged, and a history.
        try mac.write("desktopPet/pets.json")
        // The history.
        try mac.write("Clipboard/history.sqlite")
        // Only the settings.
        #expect(await mac.housekeeper().reset(deletesData: false).isEmpty)
        // As on the first day.
        #expect(mac.stored.isEmpty && !mac.has("desktopPet/pets.json"))
        // Still there.
        #expect(mac.has("Clipboard/history.sqlite") && mac.secrets.secret(for: "stocks.finnhub") == "key")
        // Other programs' files were put back, and the app starts anew.
        #expect(HookingTestFeature.cleaned.contains(mac.home.path) && mac.log == ["relaunch"])
    }

    /// Resetting everything leaves nothing.
    @Test func resetDeletesData() async throws {
        // A Mac with everything.
        let mac = try MadeUpMac()
        // A password.
        mac.secrets.setSecret("key", for: "stocks.finnhub")
        // A history.
        try mac.write("Clipboard/history.sqlite")
        // All of it.
        #expect(await mac.housekeeper().reset(deletesData: true).isEmpty)
        // Nothing left.
        #expect(!FileManager.default.fileExists(atPath: mac.places.support.path) && mac.secrets.isEmpty)
        // Started anew.
        #expect(mac.log == ["relaunch"])
    }

    /// Nothing is deleted while another program's file can't be put back.
    @Test func resetStopsAtProblems() async throws {
        // A Mac with a file that can't be changed.
        let mac = try MadeUpMac(features: [HookingTestFeature.self])
        // Why.
        HookingTestFeature.problems[mac.home.path] = ["settings.json can't be read."]
        // A setting.
        mac.settings[CoreSettings.hoverOpenDelay] = 1
        // Tried.
        #expect(await mac.housekeeper().reset(deletesData: true) == ["settings.json can't be read."])
        // All still there, and still running.
        #expect(mac.settings[CoreSettings.hoverOpenDelay] == 1 && mac.log.isEmpty)
        // The app's folder too.
        #expect(FileManager.default.fileExists(atPath: mac.places.support.path))
    }

    /// Uninstalling takes everything away in the right order.
    @Test func uninstallLeavesNothing() async throws {
        // A Mac with everything.
        let mac = try MadeUpMac(features: [HookingTestFeature.self])
        // Every listed file.
        for trace in AppTraces.files { try mac.write(trace.path.contains(".") ? trace.path : "\(trace.path)/file") }
        // What macOS keeps for the app.
        for url in mac.places.libraryLeftovers {
            // Each of them.
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        // A setting.
        mac.settings[CoreSettings.hoverOpenDelay] = 1
        // A password.
        mac.secrets.setSecret("key", for: "stocks.finnhub")
        // Something of the user's, close by.
        let note = mac.home.appendingPathComponent("Library/Application Support/Other/note.txt")
        // Its folder.
        try FileManager.default.createDirectory(at: note.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Its content.
        try Data("mine".utf8).write(to: note)
        // The one that does it.
        let housekeeper = mac.housekeeper()
        // Done.
        #expect(await housekeeper.uninstall(.init()))
        // The helper first, because it asks; the app last.
        #expect(mac.log == ["helper", "loginItem", "permissions true", "app", "later"])
        // Every part.
        #expect(Housekeeper.Step.allCases.allSatisfy { housekeeper.progress[$0] == .done })
        // Nothing of the app is left.
        #expect(mac.stored.isEmpty && mac.secrets.isEmpty)
        // No file either.
        for url in [mac.places.support] + mac.places.libraryLeftovers {
            // Gone.
            #expect(!FileManager.default.fileExists(atPath: url.path))
        }
        // The user's things are.
        #expect(FileManager.default.fileExists(atPath: note.path))
        // Goodbye.
        housekeeper.leave()
        // At once.
        #expect(mac.log.last == "leave")
    }

    /// Someone who cancels the password prompt keeps everything.
    @Test func uninstallStopsAtTheHelper() async throws {
        // A Mac with a helper.
        let mac = try MadeUpMac(features: [HookingTestFeature.self])
        // The user said no.
        mac.helperProblem = "Cancelled."
        // Something to lose.
        try mac.write("activity/history.json")
        // The one that does it.
        let housekeeper = mac.housekeeper()
        // Not done.
        #expect(await housekeeper.uninstall(.init()) == false)
        // Why.
        #expect(housekeeper.progress[.helper] == .failed(["Cancelled."]) && housekeeper.progress[.files] == .waiting)
        // Nothing else happened.
        #expect(mac.log == ["helper"] && mac.has("activity/history.json") && !housekeeper.isWorking)
        // Not even to other programs' files.
        #expect(!HookingTestFeature.cleaned.contains(mac.home.path))
    }

    /// A file that can't be put back stops it, unless the user says so.
    @Test func uninstallAsksAboutProblems() async throws {
        // A Mac with a file that can't be changed.
        let mac = try MadeUpMac(features: [HookingTestFeature.self])
        // Why.
        HookingTestFeature.problems[mac.home.path] = [".zshrc can't be written."]
        // Something to lose.
        try mac.write("agents/backup.json")
        // The one that does it.
        let housekeeper = mac.housekeeper()
        // Not done.
        #expect(await housekeeper.uninstall(.init()) == false)
        // The backup is still there.
        #expect(mac.has("agents/backup.json"))
        // The user has seen it.
        var choices = Housekeeper.Choices()
        // And goes on, but keeps the app.
        choices.ignoresProblems = true
        // For a look at it later.
        choices.trashesApp = false
        // Done.
        #expect(await housekeeper.uninstall(choices))
        // Said, all the same.
        #expect(housekeeper.progress[.changes] == .failed([".zshrc can't be written."]))
        // The app stays where it is.
        #expect(housekeeper.progress[.app] == .skipped && !mac.log.contains("app"))
    }

    /// The folder in iCloud Drive only goes when the user wants that.
    @Test func cloudIsAskedAbout() async throws {
        // Without and with.
        for clears in [false, true] {
            // A Mac with iCloud Drive.
            let mac = try MadeUpMac()
            // It's on when this folder is there.
            let drive = mac.home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
            // On.
            try FileManager.default.createDirectory(at: drive, withIntermediateDirectories: true)
            // The app's folder in it.
            let folder = try #require(mac.places.cloudFolder)
            // With something in it.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The user's choice.
            var choices = Housekeeper.Choices()
            // This time.
            choices.clearsCloud = clears
            // Done.
            #expect(await mac.housekeeper().uninstall(choices))
            // As they said.
            #expect(FileManager.default.fileExists(atPath: folder.path) == !clears)
            // iCloud Drive itself is still there.
            #expect(FileManager.default.fileExists(atPath: drive.path))
        }
    }

    /// The last step waits for the app to end and then deletes the settings file, whatever the folder is called.
    @Test func lastStepWaitsForTheApp() async throws {
        // A Mac.
        let mac = try MadeUpMac()
        // The settings file, as macOS writes it at the very end.
        let file = mac.places.settingsFile
        // Its folder.
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Its content.
        try Data("x".utf8).write(to: file)
        // A program that stands in for the app and ends when its input does.
        let app = Process()
        // It waits for text.
        app.executableURL = URL(fileURLWithPath: "/bin/cat")
        // Its input.
        let input = Pipe()
        // Open for now.
        app.standardInput = input
        // Running.
        try app.run()
        // The last step.
        let shell = try #require(FinishingTouch(places: mac.places).start(waitingFor: app.processIdentifier))
        // Nothing happens while the app runs: the shell is still waiting.
        #expect(shell.isRunning && FileManager.default.fileExists(atPath: file.path))
        // The app ends.
        try input.fileHandleForWriting.close()
        // It's gone.
        app.waitUntilExit()
        // So the shell goes on and ends too, away from the main thread.
        await Task.detached { shell.waitUntilExit() }.value
        // Deleted, with the folder.
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // The folder too.
        #expect(!FileManager.default.fileExists(atPath: mac.places.support.path))
        // Everything it would delete is the app's.
        #expect(FinishingTouch(places: mac.places).files.allSatisfy { $0.path.hasPrefix(mac.home.path + "/Library/") })
    }
}

/// Tests for the backup file (APP-05).
@MainActor
@Suite("Settings backup")
struct SettingsBackupTests {
    /// What's exported comes back, also on another Mac, and passwords and risky switches never travel.
    @Test func roundTrip() async throws {
        // The first Mac.
        let old = try MadeUpMac()
        // One setting of each shape.
        old.defaults.set(true, forKey: "island.openOnHover")
        // A number.
        old.defaults.set(1.25, forKey: "island.hoverOpenDelay")
        // A whole number.
        old.defaults.set(200, forKey: "clipboard.limit")
        // A list.
        old.defaults.set(["a", "b"], forKey: "tabs.order")
        // A shortcut.
        old.defaults.set("{\"carbonKeyCode\":1}", forKey: "KeyboardShortcuts_toggleIsland")
        // One that has to be switched on in person.
        old.defaults.set(true, forKey: "feature.faceUnlock.enabled")
        // macOS's own note.
        old.defaults.set("1 2 3 4", forKey: "NSWindow Frame BetterNotchOutSettings")
        // Something arranged.
        try old.write("teleprompter/script.json", "words")
        // Something private.
        try old.write("Clipboard/history.sqlite", "secret text")
        // A password.
        old.secrets.setSecret("hunter2", for: "stocks.finnhub")
        // The file.
        let data = try old.housekeeper().exportSettings()
        // As text.
        let text = try #require(String(data: data, encoding: .utf8))
        // Nothing private is in it.
        #expect(!text.contains("hunter2") && !text.contains("faceUnlock") && !text.contains("NSWindow"))
        // The other Mac.
        let new = try MadeUpMac()
        // It has a setting the old one doesn't have.
        new.defaults.set(false, forKey: "island.closeOnClickOutside")
        // And one that never comes from a file.
        new.defaults.set("helper", forKey: "chargeLimit.keeper")
        // Brought over.
        try await new.housekeeper().restoreSettings(from: SettingsBackup(reading: data))
        // The same.
        #expect(new.stored["island.openOnHover"] as? Bool == true)
        // The number.
        #expect(new.stored["island.hoverOpenDelay"] as? Double == 1.25)
        // Whole numbers stay whole.
        #expect(new.stored["clipboard.limit"] as? Int == 200)
        // The list.
        #expect(new.stored["tabs.order"] as? [String] == ["a", "b"])
        // The shortcut.
        #expect(new.stored["KeyboardShortcuts_toggleIsland"] != nil)
        // Back to the standard, because the old Mac had it.
        #expect(new.stored["island.closeOnClickOutside"] == nil)
        // Left alone.
        #expect(new.stored["chargeLimit.keeper"] as? String == "helper")
        // The arranged file is there, the history isn't.
        #expect(new.has("teleprompter/script.json") && !new.has("Clipboard/history.sqlite"))
        // The app starts anew.
        #expect(new.log == ["relaunch"])
    }

    /// A file that was changed by hand can't switch anything risky on or write elsewhere.
    @Test func changedFilesAreHarmless() throws {
        // Written by hand.
        let text = """
            {"format": "BetterNotchOut settings", "formatVersion": 1, "appVersion": "1", "schemaVersion": 0,
             "created": "2026-01-01T00:00:00Z",
             "settings": {"feature.agents.enabled": true, "AppleLanguages": ["xx"], "island.openOnHover": false},
             "files": {"../../.zshrc": "eA==", "agents/hook.sh": "eA==", "desktopPet/pets.json": "eA=="}}
            """
        // Read.
        let backup = try SettingsBackup(reading: Data(text.utf8))
        // Only what a backup may hold.
        #expect(Array(backup.settings.keys) == ["island.openOnHover"])
        // Only the known file.
        #expect(Array(backup.files.keys) == ["desktopPet/pets.json"])
    }

    /// Other files and newer ones are refused with a reason.
    @Test func otherFilesAreRefused() {
        // Not even JSON.
        #expect(throws: SettingsBackup.Problem.notABackup) { try SettingsBackup(reading: Data("hello".utf8)) }
        // Somebody else's.
        #expect(throws: SettingsBackup.Problem.notABackup) { try SettingsBackup(reading: Data("{}".utf8)) }
        // From the future.
        let newer = Data(#"{"format": "BetterNotchOut settings", "formatVersion": 99}"#.utf8)
        // Said as such.
        #expect(throws: SettingsBackup.Problem.tooNew) { try SettingsBackup(reading: newer) }
    }
}

/// Tests for sharing settings between Macs (APP-05). The folder is a made-up one; the real iCloud Drive isn't
/// touched.
@MainActor
@Suite("Settings sync")
struct SettingsSyncTests {
    /// Links the iCloud Drive of several made-up Macs to one folder.
    /// - Parameter macs: The Macs.
    private func share(_ macs: [MadeUpMac]) throws {
        // The first one's.
        let shared = macs[0].home.appendingPathComponent("shared", isDirectory: true)
        // It's there.
        try FileManager.default.createDirectory(at: shared, withIntermediateDirectories: true)
        // Each Mac.
        for mac in macs {
            // Where macOS has it.
            let documents = mac.home.appendingPathComponent("Library/Mobile Documents", isDirectory: true)
            // The folder around it.
            try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
            // The same one for all.
            try FileManager.default.createSymbolicLink(
                at: documents.appendingPathComponent("com~apple~CloudDocs"), withDestinationURL: shared)
            // The app's folder has the same name on all of them.
            let own = mac.places.folderName
            // As if they were the same copy of the app.
            try? FileManager.default.createSymbolicLink(
                at: shared.appendingPathComponent(own), withDestinationURL: shared.appendingPathComponent("App"))
        }
        // The one behind all the names.
        try FileManager.default.createDirectory(
            at: shared.appendingPathComponent("App"), withIntermediateDirectories: true)
    }

    /// A sync whose clock the test sets.
    /// - Parameters:
    ///   - mac: The Mac.
    ///   - clock: The time.
    private func sync(on mac: MadeUpMac, clock: @escaping @MainActor () -> Date) -> SettingsSync {
        // It never runs by itself: the test calls `sync()`.
        SettingsSync(settings: mac.settings, places: mac.places, patience: .seconds(3600), now: clock) {}
    }

    /// A second Mac takes over the first one's settings, and later the newest change wins on both.
    @Test func twoMacsAgree() async throws {
        // Two Macs.
        let one = try MadeUpMac()
        // The other.
        let two = try MadeUpMac()
        // With one iCloud Drive.
        try share([one, two])
        // The time, which the test moves.
        var time = Date(timeIntervalSince1970: 1_000_000)
        // The first Mac's.
        let first = sync(on: one) { time }
        // The second Mac's.
        let second = sync(on: two) { time }
        // Set up long ago.
        one.settings[CoreSettings.hoverOpenDelay] = 1
        // Differs on the other Mac.
        two.settings[CoreSettings.hoverOpenDelay] = 0.5
        // Only there.
        two.settings[CoreSettings.closeOnClickOutside] = false
        // About this Mac's displays.
        one.defaults.set("x", forKey: "display.main")
        // On, here first.
        one.settings[SettingsSync.isOn] = true
        // Goes.
        first.start()
        // Written.
        await first.settle()
        // Then a change here, noted with a time.
        time += 10
        // The change.
        one.settings[CoreSettings.hoverOpenDelay] = 1.25
        // Shared.
        first.sync()
        // Written.
        await first.settle()
        // Now the other Mac joins.
        two.settings[SettingsSync.isOn] = true
        // Goes.
        second.start()
        // Read and written.
        await second.settle()
        // The new Mac took over what was there.
        #expect(two.settings[CoreSettings.hoverOpenDelay] == 1.25)
        // Not the other one's displays.
        #expect(two.stored["display.main"] == nil)
        // The first Mac learns what only the second one had.
        first.sync()
        // Read.
        await first.settle()
        // There.
        #expect(one.settings[CoreSettings.closeOnClickOutside] == false)
        // Later, both change the same setting.
        time += 10
        // First here.
        one.settings[CoreSettings.hoverOpenDelay] = 0.1
        // Noted.
        first.sync()
        // Written.
        await first.settle()
        // Later there.
        time += 10
        // Put back to the standard.
        two.settings.reset(CoreSettings.hoverOpenDelay)
        // Noted.
        second.sync()
        // Written.
        await second.settle()
        // Read here.
        first.sync()
        // Read.
        await first.settle()
        // The later one won on both.
        #expect(one.stored["island.hoverOpenDelay"] == nil && two.stored["island.hoverOpenDelay"] == nil)
        // Both are fine.
        #expect(first.status == .synced(time) && second.status == .synced(time))
        // Over.
        first.stop()
        // Here too.
        second.stop()
    }

    /// Without iCloud Drive it says so and writes nothing; off means nothing at all.
    @Test func needsCloud() async throws {
        // No iCloud Drive.
        let mac = try MadeUpMac()
        // Its sync.
        let sync = sync(on: mac) { Date() }
        // Off.
        sync.start()
        // Nothing.
        #expect(sync.status == .off)
        // On.
        mac.settings[SettingsSync.isOn] = true
        // Can't.
        #expect(sync.status == .noCloud)
        // Nothing was written.
        #expect(!mac.has("settingsSync/state.json"))
        // Over.
        sync.stop()
    }

    /// A Mac whose clock is wrong doesn't win every time, and nobody can share what isn't shared.
    @Test func mergingIsCareful() {
        // Now.
        let now = Date(timeIntervalSince1970: 1_000)
        // This Mac's.
        var ours = SyncedSettings()
        // One setting.
        ours.note(["island.openOnHover": .bool(true)], at: now)
        // A Mac from the future.
        var theirs = SyncedSettings()
        // The same setting, and one that must not travel.
        theirs.entries = [
            "island.openOnHover": .init(value: .bool(false), changed: now + 1_000_000),
            "feature.agents.enabled": .init(value: .bool(true), changed: now),
        ]
        // Looked at.
        ours.merge(theirs, now: now + 5)
        // Not from the future.
        #expect(ours.entries["island.openOnHover"]?.value == .bool(true))
        // Not taken.
        #expect(ours.entries["feature.agents.enabled"] == nil)
        // A clock that's a little ahead is fine.
        theirs.entries["island.openOnHover"]?.changed = now + 60
        // Looked at again.
        ours.merge(theirs, now: now + 5)
        // Taken over.
        #expect(ours.entries["island.openOnHover"]?.value == .bool(false))
        // Damaged files are nothing.
        #expect(SyncedSettings(reading: Data("{".utf8)) == nil)
    }
}
