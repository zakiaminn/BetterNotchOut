// AgentApprovals finds the way back to a terminal.
import AgentApprovals
// Foundation provides dates and files.
import Foundation
// NotchKit provides the feature protocol.
import NotchKit
// NotchUI writes durations.
import NotchUI
// Observation updates the Settings page.
import Observation
// SwiftUI draws the wings.
import SwiftUI

/// The feature's settings.
enum LongCommandsSettings {
    /// After how many seconds a command is shown.
    static let threshold = SettingKey<Double>("feature.longCommands.threshold", default: 10)
    /// Whether the result isn't shown while the command's terminal is in front.
    static let quietInFront = SettingKey<Bool>("feature.longCommands.quietInFront", default: true)
    /// More programs that are never shown.
    static let ignored = SettingKey<String>("feature.longCommands.ignored", default: "")

    /// The thresholds that make sense.
    static let thresholds = 5.0...120.0
}

/// What the Settings page shows of the running feature.
@MainActor
@Observable
final class LongCommandsStatus {
    /// The one the app uses.
    static let shared = LongCommandsStatus()
    /// Whether our lines are in the file.
    var isInstalled = false
    /// Why they couldn't be added or removed.
    var problem: String?

    /// Creates an empty one; tests use their own.
    init() {}
}

/// Why the feature can't start.
enum LongCommandsError: Error, Equatable, LocalizedError {
    /// The shell can't reach the app.
    case cannotListen
    /// Another copy of the app has the socket.
    case otherCopy
    /// The file couldn't be changed, for this reason.
    case file(String)

    /// What to tell the user.
    var errorDescription: String? {
        // By reason.
        switch self {
        // Rare.
        case .cannotListen: String(localized: "the shell can't reach the app", bundle: .texts)
        // Two copies.
        case .otherCopy: String(localized: "another copy of BetterNotchOut does this already", bundle: .texts)
        // As it is.
        case .file(let message): message
        }
    }
}

/// Shows commands that take long in the island: a running clock, then whether it worked. Off by default.
///
/// Our lines in `~/.zshrc` load a small script that tells the app when a command begins and ends.
@MainActor
final class LongCommandsFeature: Feature {
    /// Stable key; also names its on/off setting and the script's folder.
    static let id: FeatureID = "longCommands"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // What it's for.
        String(localized: "Long Commands", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // What it does.
        String(
            localized: "Commands in zsh that take longer than a few seconds get a clock in the island, then ✓ or ✗.",
            bundle: .texts)
    }

    /// The activity's ID.
    static let activityID = "longCommands.running"
    /// Below calls and agents, above music.
    static let priority = ActivityPriority(rawValue: 420)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Installs the script.
    private let installer: ShellInstaller
    /// What Settings shows.
    private let status: LongCommandsStatus
    /// The shortest threshold (shorter in tests).
    private let shortest: TimeInterval
    /// The app in front (fixed in tests).
    private let frontmost: @MainActor () -> pid_t?
    /// Listens for the script, while the feature runs.
    private var server: LocalSocketServer?
    /// The commands that run, by shell.
    private(set) var running: [pid_t: RunningCommand] = [:]
    /// Tells when one of their shells is gone, which then can't say how its command ended.
    private var shells: [pid_t: any DispatchSourceProcess] = [:]
    /// Rings when the next command has run long enough.
    private let alarm = DeadlineAlarm()

    /// Stores the context and the user's own home folder.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real ones.
        self.init(
            context: context, home: UserHome.directory,
            folder: FeatureDataFile<Int>(feature: Self.id, name: "x").url.deletingLastPathComponent(), status: .shared)
    }

    /// Stores the services; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - home: The home folder with the `.zshrc`.
    ///   - folder: Our own folder for the script and the socket.
    ///   - status: What Settings shows.
    ///   - shortest: The shortest threshold in seconds.
    ///   - frontmost: The app in front.
    init(
        context: FeatureContext, home: URL, folder: URL, status: LongCommandsStatus,
        shortest: TimeInterval = LongCommandsSettings.thresholds.lowerBound,
        frontmost: @escaping @MainActor () -> pid_t? = { OtherApp.frontmost()?.processID }
    ) {
        // Kept.
        self.context = context
        // Both folders.
        installer = ShellInstaller(home: home, folder: folder)
        // Kept.
        self.status = status
        // Kept.
        self.shortest = shortest
        // Kept.
        self.frontmost = frontmost
    }

    /// Listens and installs the script.
    func start() async throws {
        // Listens before anyone can call.
        try listen()
        // No problem so far.
        status.problem = nil
        // The lines and the script.
        do { try installer.install() } catch {
            // Without them there's nothing to do.
            server?.stop()
            // Gone.
            server = nil
            // For a report.
            context.logger.error(".zshrc not changed: \(String(describing: error), privacy: .public)")
            // In words.
            throw LongCommandsError.file(Self.message(error))
        }
        // For Settings.
        status.isInstalled = installer.isInstalled
        // Another threshold counts for commands that run already.
        context.onSettingChange(LongCommandsSettings.threshold) { [weak self] _ in self?.updateIsland() }
    }

    /// Takes the lines out, unless the app only quits.
    func stop() async {
        // A second copy that never got to listen has nothing to take away.
        if server != nil, !context.isQuitting {
            // The file is the user's again.
            do { try installer.uninstall() } catch {
                // Said in Settings.
                status.problem = Self.message(error)
                // For a report.
                context.logger.error(".zshrc not changed back: \(String(describing: error), privacy: .public)")
            }
            // As it is now.
            status.isInstalled = installer.isInstalled
        }
        // Nobody is listening any more.
        server?.stop()
        // Gone.
        server = nil
        // No waiting.
        alarm.cancel()
        // Nobody to watch.
        for source in shells.values { source.cancel() }
        // Forgotten.
        (shells, running) = ([:], [:])
        // Everything registered.
        context.resources.releaseAll()
    }

    /// Takes our lines out of `.zshrc`, if they're still there.
    /// - Parameters:
    ///   - places: Where things are.
    ///   - settings: Not needed.
    /// - Returns: What went wrong.
    static func undoOutsideChanges(places: AppPlaces, settings: SettingsStore) async -> [String] {
        // With the backup in our folder.
        let installer = ShellInstaller(
            home: places.home, folder: places.support.appendingPathComponent(id.rawValue, isDirectory: true))
        // Out, or already out.
        do { try installer.uninstall() } catch { return [message(error)] }
        // Fine.
        return []
    }

    /// What to say about a file that couldn't be changed.
    /// - Parameter error: Why.
    private static func message(_ error: any Error) -> String {
        // In the editor's words.
        (error as? ConfigFileEditor.Problem ?? .readOnly).message(file: "~/.zshrc")
    }

    /// Starts listening.
    private func listen() throws {
        // Every message comes here.
        let server = LocalSocketServer(path: installer.socket) { [weak self] connection in
            // Nobody waits for an answer.
            connection.reply()
            // What it says.
            guard let message = ShellMessage(connection.message) else { return }
            // On the main thread.
            Task { @MainActor in self?.receive(message) }
        }
        // From now on.
        do {
            // In a folder only the user can look into.
            try ConfigFileEditor.makePrivateFolder(installer.folder)
            // Open.
            try server.start()
        } catch LocalSocketServer.Problem.inUse {
            // Two copies.
            throw LongCommandsError.otherCopy
        } catch {
            // The reason, for a report.
            context.logger.error("can't listen for the shell: \(String(describing: error), privacy: .public)")
            // Something else.
            throw LongCommandsError.cannotListen
        }
        // Kept.
        self.server = server
    }

    // MARK: Commands

    /// Takes in what a shell says.
    /// - Parameter message: The message.
    private func receive(_ message: ShellMessage) {
        // The feature stopped meanwhile.
        guard server != nil else { return }
        // By event.
        switch message.event {
        // One begins.
        case .start(let folder, let command):
            // The last one ended without a word.
            forget(message.shell)
            // Not every command.
            guard CommandLine.isShown(command, ignored: context.settings[LongCommandsSettings.ignored]) else { break }
            // Remembered.
            running[message.shell] = RunningCommand(
                id: message.shell, title: CommandLine.title(of: command), folder: folder, started: Date(),
                place: TerminalJump.place(of: message.shell, app: message.app))
        // It has ended.
        case .end(let code):
            // One we know.
            guard let command = running[message.shell] else { return }
            // Not any more.
            forget(message.shell)
            // Said, if it took long.
            finish(command, code: code)
        }
        // The next one.
        updateIsland()
    }

    /// Forgets a shell's command.
    /// - Parameter shell: The shell.
    private func forget(_ shell: pid_t) {
        // No longer running.
        running[shell] = nil
        // No longer watched.
        shells.removeValue(forKey: shell)?.cancel()
    }

    /// How long a command runs before it's shown.
    private var threshold: TimeInterval {
        // Within limits.
        min(
            max(context.settings[LongCommandsSettings.threshold], shortest),
            LongCommandsSettings.thresholds.upperBound)
    }

    /// Shows the commands that run long enough, and wakes up for the next one.
    private func updateIsland() {
        // Now.
        let now = Date()
        // Those that aren't long yet.
        let waiting = running.values.map { $0.started.addingTimeInterval(threshold) }.filter { $0 > now }
        // The next one of them.
        if let next = waiting.min() {
            // Just after it.
            alarm.arm(at: .now + .seconds(next.timeIntervalSince(now) + 0.02)) { [weak self] in self?.updateIsland() }
        } else {
            // None.
            alarm.cancel()
        }
        // Those that are, newest first.
        let long = running.values.filter { $0.started.addingTimeInterval(threshold) <= now }
            .sorted { $0.started > $1.started }
        // Their shells are watched from now on.
        for command in long { watch(command.id) }
        // None.
        guard let first = long.first else { return context.hideActivity(id: Self.activityID) }
        // The newest, and how many more.
        context.showActivity(
            LiveActivity(
                id: Self.activityID, priority: Self.priority, wingWidth: 64,
                expandedSize: CGSize(width: 320, height: 54),
                leading: { CommandIcon() }, trailing: { CommandClock(started: first.started) },
                minimal: { CommandIcon() },
                expanded: { AnyView(CommandDetails(command: first, others: long.count - 1)) }))
    }

    /// Notices when a shell ends without a word, because its window was closed.
    /// - Parameter shell: The shell.
    private func watch(_ shell: pid_t) {
        // Once.
        guard shells[shell] == nil else { return }
        // The kernel tells.
        let source = DispatchSource.makeProcessSource(identifier: shell, eventMask: .exit, queue: .main)
        // Then it's over.
        source.setEventHandler { [weak self] in
            // On the main queue.
            MainActor.assumeIsolated {
                // Its command as well.
                self?.forget(shell)
                // The next one.
                self?.updateIsland()
            }
        }
        // From now on.
        source.activate()
        // Kept.
        shells[shell] = source
    }

    /// Says how a command ended.
    /// - Parameters:
    ///   - command: The command.
    ///   - code: The code it ended with.
    private func finish(_ command: RunningCommand, code: Int) {
        // How long it took.
        let seconds = Date().timeIntervalSince(command.started)
        // Too short, or ended by the user.
        guard seconds >= threshold, !CommandLine.wasInterrupted(code) else { return }
        // The user sees it.
        if context.settings[LongCommandsSettings.quietInFront], let place = command.place, frontmost() == place.app {
            return
        }
        // In words.
        let time = Duration.seconds(seconds.rounded()).formatted(
            .units(allowed: [.hours, .minutes, .seconds], width: .narrow, maximumUnitCount: 2))
        // Short enough for the island.
        let name = command.title.count > 32 ? command.title.prefix(32) + "…" : command.title
        // Said.
        context.showPopup(
            IslandPopup(
                systemImage: code == 0 ? "checkmark.circle.fill" : "xmark.circle.fill",
                title: code == 0
                    ? String(localized: "\(name) · \(time)", bundle: .texts)
                    : String(localized: "\(name) failed (\(code)) · \(time)", bundle: .texts),
                duration: code == 0 ? 4 : 6, alert: .builds))
    }
}
