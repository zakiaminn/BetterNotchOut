// AppKit provides the Trash.
import AppKit
// Observation provides the @Observable macro.
import Observation
// SystemBridge runs macOS's own tools.
import SystemBridge

/// The things outside our own files that a reset or an uninstall touches. Tests put stand-ins here.
@MainActor
public struct HousekeepingTools {
    /// Deletes the app's Keychain entries.
    public var secrets: any SecretSweeping
    /// Takes the app out of the login items; returns what went wrong.
    public var removeLoginItem: @MainActor () -> String?
    /// Removes the privileged helper if it's installed; returns what went wrong.
    public var removeHelper: @MainActor () async -> String?
    /// Makes macOS forget the permissions it gave to a bundle identifier.
    public var forgetPermissions: @MainActor (String) async -> Bool
    /// Moves the app to the Trash.
    public var trashApp: @MainActor () -> Bool
    /// Starts a program that finishes the job once this one has ended.
    public var finishLater: @MainActor (AppPlaces) -> Void
    /// Ends the app at once, without writing anything more.
    public var leave: @MainActor () -> Void
    /// Ends the app and opens it again.
    public var relaunch: @MainActor () -> Void

    /// Puts the tools together.
    public init(
        secrets: any SecretSweeping, removeLoginItem: @escaping @MainActor () -> String?,
        removeHelper: @escaping @MainActor () async -> String?,
        forgetPermissions: @escaping @MainActor (String) async -> Bool, trashApp: @escaping @MainActor () -> Bool,
        finishLater: @escaping @MainActor (AppPlaces) -> Void, leave: @escaping @MainActor () -> Void,
        relaunch: @escaping @MainActor () -> Void
    ) {
        // Kept, one by one.
        self.secrets = secrets
        // The login item.
        self.removeLoginItem = removeLoginItem
        // The helper.
        self.removeHelper = removeHelper
        // The permissions.
        self.forgetPermissions = forgetPermissions
        // The app.
        self.trashApp = trashApp
        // Afterwards.
        self.finishLater = finishLater
        // The end.
        self.leave = leave
        // Or a new beginning.
        self.relaunch = relaunch
    }

    /// The real ones.
    /// - Parameters:
    ///   - loginItem: Open at login.
    ///   - helper: The privileged helper.
    public static func real(loginItem: LoginItemController, helper: HelperController = .shared) -> HousekeepingTools {
        // Each one with macOS's own way to do it.
        HousekeepingTools(
            secrets: KeychainSweeper(),
            removeLoginItem: {
                // As it is now.
                loginItem.refresh()
                // It isn't one.
                guard loginItem.isEnabled || loginItem.needsApproval else { return nil }
                // Out.
                loginItem.setEnabled(false)
                // Why not, if it's still there.
                return loginItem.isEnabled ? loginItem.lastError ?? "" : nil
            },
            removeHelper: {
                // As it is now.
                await helper.refresh()
                // Nothing to remove.
                guard helper.installation == .installed || helper.installation == .outdated else { return nil }
                // macOS asks for the password; the helper puts charging, fans and sleep back first.
                await helper.remove()
                // Gone.
                guard helper.installation == .installed || helper.installation == .outdated else { return nil }
                // Why not; the user may have changed their mind.
                return helper.problem ?? String(localized: "The helper is still installed.", bundle: .module)
            },
            forgetPermissions: { bundleID in
                // Only for this one app. Without an identifier it would be for all of them.
                guard !bundleID.isEmpty else { return false }
                // macOS's own tool.
                return await SystemTool.run("/usr/bin/tccutil", ["reset", "All", bundleID])?.status == 0
            },
            trashApp: {
                // The running app can be moved: macOS keeps it open until it ends.
                (try? FileManager.default.trashItem(at: Bundle.main.bundleURL, resultingItemURL: nil)) != nil
            },
            finishLater: { FinishingTouch(places: $0).start() },
            leave: { AppLifecycle.forceQuit() },
            relaunch: { AppLifecycle.restart() })
    }
}

/// Clears the cache, resets the app and uninstalls it (APP-05, APP-06).
///
/// Everything goes through `AppPlaces` and `HousekeepingTools`. Nothing in here knows a real folder, a real
/// Keychain service or a real settings domain.
@MainActor
@Observable
public final class Housekeeper {
    /// The parts of uninstalling, in order. What the user can still change their mind about comes first, and
    /// what can't be undone comes last.
    public enum Step: String, CaseIterable, Sendable {
        /// The privileged helper, which asks for a password.
        case helper
        /// Lines in other programs' files, and anything else features changed outside the app.
        case changes
        /// Open at login.
        case loginItem
        /// Passwords, keys and tokens.
        case secrets
        /// The app's own folder, caches and settings.
        case files
        /// What macOS allowed the app to do.
        case permissions
        /// The app itself.
        case app
    }

    /// How far a part is.
    public enum Progress: Equatable, Sendable {
        /// Not begun.
        case waiting
        /// Going on.
        case working
        /// Finished.
        case done
        /// Left alone, because the user wanted that.
        case skipped
        /// Went wrong, and why.
        case failed([String])
    }

    /// What the user chose about uninstalling.
    public struct Choices: Equatable, Sendable {
        /// Move the app to the Trash as well.
        public var trashesApp = true
        /// Delete the synced settings and clips from iCloud Drive, for every Mac.
        public var clearsCloud = false
        /// Go on even if another program's file can't be put back.
        public var ignoresProblems = false

        /// The usual choices.
        public init() {}
    }

    /// Where every part of uninstalling is.
    public private(set) var progress: [Step: Progress] = [:]
    /// Whether something is going on.
    public private(set) var isWorking = false

    /// Where things are.
    @ObservationIgnored public let places: AppPlaces
    /// The settings.
    @ObservationIgnored let settings: SettingsStore
    /// The features.
    @ObservationIgnored let features: FeatureRegistry
    /// Everything else.
    @ObservationIgnored let tools: HousekeepingTools

    /// Creates one.
    /// - Parameters:
    ///   - places: Where things are.
    ///   - settings: The settings.
    ///   - features: The features.
    ///   - tools: Everything else that's touched.
    public init(places: AppPlaces, settings: SettingsStore, features: FeatureRegistry, tools: HousekeepingTools) {
        // Kept.
        self.places = places
        // Kept.
        self.settings = settings
        // Kept.
        self.features = features
        // Kept.
        self.tools = tools
    }

    // MARK: The cache

    /// The files that can be made again.
    private var cacheFiles: [URL] {
        // Ours, and what macOS keeps for the app.
        AppTraces.files.filter { $0.kind == .cache }.map { places.support.appendingPathComponent($0.path) }
            + places.systemCaches
    }

    /// How much the cache takes, in bytes.
    public func cacheSize() async -> Int {
        // Looked at away from the main thread.
        let files = cacheFiles
        // Added up.
        return await Task.detached { files.reduce(0) { $0 + Self.size(of: $1) } }.value
    }

    /// Deletes what can be made again. Features go on running; they load it anew when they need it.
    public func clearCache() async {
        // Away from the main thread.
        let files = cacheFiles
        // Missing ones are fine.
        await Task.detached { for file in files { try? FileManager.default.removeItem(at: file) } }.value
    }

    /// How much a file, or a folder with everything in it, takes on the disk.
    /// - Parameter url: The file or folder.
    nonisolated static func size(of url: URL) -> Int {
        // The space it really takes.
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isDirectoryKey]
        // Not there.
        guard let values = try? url.resourceValues(forKeys: keys) else { return 0 }
        // A single file.
        guard values.isDirectory == true else { return values.totalFileAllocatedSize ?? 0 }
        // Everything inside.
        let contents = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys))
        // Added up.
        return (contents?.compactMap { $0 as? URL } ?? []).reduce(0) { total, file in
            // What it takes; folders themselves don't count.
            total + ((try? file.resourceValues(forKeys: keys))?.totalFileAllocatedSize ?? 0)
        }
    }

    // MARK: Backup

    /// The settings and files as a file's content.
    public func exportSettings() throws -> Data {
        // As they are now.
        try SettingsBackup(of: places, defaults: settings.defaults, appVersion: AppVersion.short).encoded()
    }

    /// Puts a backup in place of the current settings and starts the app anew, because many features read
    /// their settings only when they start.
    /// - Parameter backup: The backup.
    public func restoreSettings(from backup: SettingsBackup) async throws {
        // One thing at a time.
        guard !isWorking else { return }
        // From here on.
        isWorking = true
        // Features would write their old files again when they stop.
        await features.stopAll()
        // Whether it works or not, the app starts anew: every feature is stopped.
        defer { tools.relaunch() }
        // In place of the current ones.
        try backup.restore(to: places, defaults: settings.defaults)
    }

    // MARK: Reset

    /// Puts every setting back to how it was on the first day and starts the app anew.
    /// - Parameter deletesData: Also deletes histories, saved things, passwords and keys.
    /// - Returns: What couldn't be taken back in other programs' files, in the user's words.
    @discardableResult
    public func reset(deletesData: Bool) async -> [String] {
        // One thing at a time.
        guard !isWorking else { return [] }
        // From here on.
        isWorking = true
        // Every feature stops, and other programs' files are put back.
        let problems = await features.withdraw(places: places)
        // Someone has to look at a file first. Nothing of ours was deleted, so the backups are still there.
        guard problems.isEmpty else {
            // Features run again.
            await features.start()
            // Free again.
            isWorking = false
            // For the user.
            return problems
        }
        // All of it.
        if deletesData {
            // Passwords and keys.
            _ = tools.secrets.removeAll(services: places.keychainServices)
            // The app's own folder.
            try? FileManager.default.removeItem(at: places.support)
        } else {
            // What the user arranged; their histories stay.
            for trace in AppTraces.files where trace.kind == .choice {
                // Missing is fine.
                try? FileManager.default.removeItem(at: places.support.appendingPathComponent(trace.path))
            }
        }
        // Every setting, with what macOS noted beside them.
        settings.defaults.removePersistentDomain(forName: places.defaultsDomain)
        // As on the first day.
        tools.relaunch()
        // All went well.
        return []
    }

    // MARK: Uninstall

    /// Removes everything the app put on this Mac.
    ///
    /// Stops before anything is deleted if the helper is still there or another program's file couldn't be put
    /// back, so the user can look at it and try again.
    /// - Parameter choices: What the user chose.
    /// - Returns: Whether the app is about to end. If not, `progress` says why.
    @discardableResult
    public func uninstall(_ choices: Choices) async -> Bool {
        // One thing at a time.
        guard !isWorking else { return false }
        // From here on.
        isWorking = true
        // A new try starts from the beginning.
        progress = Dictionary(uniqueKeysWithValues: Step.allCases.map { ($0, .waiting) })
        // The helper: macOS asks for a password, and the user may still say no.
        progress[.helper] = .working
        // Everything it changed is put back by the helper itself.
        if let problem = await tools.removeHelper() { return stop(at: .helper, with: [problem]) }
        // Gone.
        progress[.helper] = .done
        // Every feature stops, and other programs' files are put back.
        progress[.changes] = .working
        // Also for features that are off.
        let problems = await features.withdraw(places: places)
        // A file that needs a look. Our backup of it is still there.
        if !problems.isEmpty, !choices.ignoresProblems {
            // Features run again until the user decides.
            await features.start()
            // Why.
            return stop(at: .changes, with: problems)
        }
        // Back to how it was, or left on purpose.
        progress[.changes] = problems.isEmpty ? .done : .failed(problems)
        // Open at login.
        let loginProblem = tools.removeLoginItem()
        // Not a reason to stop: without the app the entry does nothing.
        progress[.loginItem] = loginProblem.map { .failed([$0]) } ?? .done
        // Passwords, keys and tokens.
        progress[.secrets] =
            tools.secrets.removeAll(services: places.keychainServices)
            ? .done : .failed([String(localized: "Some Keychain entries couldn't be deleted.", bundle: .module)])
        // Files.
        progress[.files] = removeFiles(clearsCloud: choices.clearsCloud)
        // macOS's list of what the app may do.
        progress[.permissions] = await tools.forgetPermissions(places.defaultsDomain) ? .done : .failed([])
        // The app.
        if choices.trashesApp {
            // To the Trash, where it can still be taken out again.
            progress[.app] =
                tools.trashApp()
                ? .done : .failed([String(localized: "Drag BetterNotchOut to the Trash yourself.", bundle: .module)])
        } else {
            // It stays.
            progress[.app] = .skipped
        }
        // macOS writes the settings file once more when an app ends, so the last bit is done from outside.
        tools.finishLater(places)
        // Free again.
        isWorking = false
        // The view says goodbye and then calls `leave`.
        return true
    }

    /// Ends the app after uninstalling, without writing anything more.
    public func leave() {
        // At once.
        tools.leave()
    }

    /// Deletes everything in the app's own places.
    /// - Parameter clearsCloud: Whether the folder in iCloud Drive goes too.
    private func removeFiles(clearsCloud: Bool) -> Progress {
        // Ours, and what macOS keeps for the app.
        var targets = [places.support] + places.libraryLeftovers
        // For every Mac.
        if clearsCloud, let cloud = places.cloudFolder { targets.append(cloud) }
        // The ones that wouldn't go.
        let stubborn = targets.filter { url in
            // Not there: nothing to do.
            guard FileManager.default.fileExists(atPath: url.path) else { return false }
            // Gone, or not.
            return (try? FileManager.default.removeItem(at: url)) == nil
        }
        // The settings, with what macOS noted beside them.
        settings.defaults.removePersistentDomain(forName: places.defaultsDomain)
        // Named, so the user can delete them.
        return stubborn.isEmpty
            ? .done : .failed(stubborn.map { UserHome.abbreviated($0.path, home: places.home.path) })
    }

    /// Ends uninstalling before anything was deleted.
    /// - Parameters:
    ///   - step: Where.
    ///   - problems: Why.
    private func stop(at step: Step, with problems: [String]) -> Bool {
        // What the view shows.
        progress[step] = .failed(problems)
        // Free again.
        isWorking = false
        // Still here.
        return false
    }
}

/// What's left to do once the app has ended: macOS may write the settings file again at the very end, so a
/// small shell waits for the app and then deletes it.
struct FinishingTouch {
    /// Where things are.
    let places: AppPlaces

    /// The script. The process to wait for, the settings domain and the files come as arguments and are never
    /// part of the text, so no folder's name can turn into a command.
    static let script = """
        pid="$1"; domain="$2"; shift 2
        while /bin/kill -0 "$pid" 2>/dev/null; do /bin/sleep 0.2; done
        /usr/bin/defaults delete "$domain" >/dev/null 2>&1
        for item in "$@"; do /bin/rm -rf -- "$item"; done
        """

    /// The files that go. Each one is checked once more: it has to be inside the user's Library and carry the
    /// app's name.
    var files: [URL] {
        // The Library, with a slash so that "Library2" isn't in it.
        let library = places.home.appendingPathComponent("Library").path + "/"
        // Ours, macOS's and the settings file.
        return ([places.support, places.settingsFile] + places.libraryLeftovers).filter { url in
            // Where it should be.
            url.standardizedFileURL.path.hasPrefix(library)
                // And ours.
                && (url.lastPathComponent == places.folderName
                    || url.lastPathComponent.hasPrefix(places.defaultsDomain))
        }
    }

    /// Starts the shell and doesn't wait for it.
    /// - Parameter pid: The process to wait for.
    /// - Returns: The shell, or nil if it couldn't start.
    @discardableResult
    func start(waitingFor pid: pid_t = ProcessInfo.processInfo.processIdentifier) -> Process? {
        // It outlives the app.
        let shell = Process()
        // Plain sh.
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The text, its name, and the arguments.
        shell.arguments = ["-c", Self.script, "finish", "\(pid)", places.defaultsDomain] + files.map(\.path)
        // The settings of the same home folder.
        shell.environment = ["HOME": places.home.path, "CFFIXED_USER_HOME": places.home.path, "PATH": "/usr/bin:/bin"]
        // Nothing to say.
        shell.standardOutput = FileHandle.nullDevice
        // Nobody listens.
        shell.standardError = FileHandle.nullDevice
        // Off it goes.
        do { try shell.run() } catch {
            // The settings file may stay behind; it holds nothing secret.
            Log.app.error("could not start the last step of uninstalling")
            // Nothing runs.
            return nil
        }
        // Running.
        return shell
    }
}
