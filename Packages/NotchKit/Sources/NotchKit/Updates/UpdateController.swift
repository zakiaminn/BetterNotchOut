// AppKit starts the updater.
import AppKit
// Observation provides the @Observable macro.
import Observation

/// Which updates the user wants, and how (APP-07). Nothing is looked up until they say so.
public enum UpdateSettings {
    /// Look once a day.
    public static let checksDaily = SettingKey<Bool>("updates.checksDaily", default: false)
    /// Load and install without asking, when the app quits.
    public static let installsByItself = SettingKey<Bool>("updates.installsByItself", default: false)
    /// Offer betas too.
    public static let includesBetas = SettingKey<Bool>("updates.includesBetas", default: false)
}

/// Starts the updater for one check.
@MainActor
public protocol UpdaterStarting {
    /// Whether this copy of the app can update itself.
    var isSetUp: Bool { get }
    /// Starts it.
    /// - Parameter arguments: What it should do.
    func start(arguments: [String])
}

/// The updater inside the app: a program of its own that runs Sparkle for one check (docs/adr/0012).
public struct EmbeddedUpdater: UpdaterStarting {
    /// Where it is.
    let url: URL
    /// The public half of the key that signs updates; empty in builds without one.
    let publicKey: String

    /// Finds the updater of an app.
    /// - Parameter bundle: The app.
    public init(bundle: Bundle = .main) {
        // Beside the main program.
        url = bundle.bundleURL.appendingPathComponent("Contents/Helpers/BetterNotchOut Updater.app", isDirectory: true)
        // Written at build time.
        publicKey = bundle.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? ""
    }

    /// Whether the program is there and knows whom to believe.
    public var isSetUp: Bool {
        // Both.
        !publicKey.isEmpty && FileManager.default.fileExists(atPath: url.path)
    }

    /// Starts it through macOS and not as a child, so that it's a program of its own for macOS too and none of
    /// this app's permissions reach it.
    /// - Parameter arguments: What it should do.
    public func start(arguments: [String]) {
        // How.
        let configuration = NSWorkspace.OpenConfiguration()
        // What it reads.
        configuration.arguments = arguments
        // The daily check doesn't take the front from anyone.
        configuration.activates = !arguments.contains("--quiet")
        // One is enough: a second click brings the first one to the front.
        configuration.createsNewApplicationInstance = false
        // Not in the list of recent apps.
        configuration.addsToRecentItems = false
        // Off it goes.
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, error in
            // Rare enough for the log.
            if let error { Log.app.error("updater didn't start: \(error.localizedDescription, privacy: .public)") }
        }
    }
}

/// Looks for updates once a day if the user wants that, and when they click (APP-07).
///
/// The app itself never asks the network: a small program inside it does, for one check, and then ends.
@MainActor
@Observable
public final class UpdateController {
    /// How often the daily check runs, in seconds.
    static let day: TimeInterval = 24 * 60 * 60
    /// Where Sparkle notes the last check, in the app's own settings.
    static let lastCheckKey = "SULastCheckTime"
    /// Where Sparkle notes a version the user skipped.
    static let skippedKey = "SUSkippedVersion"

    /// The settings.
    @ObservationIgnored private let settings: SettingsStore
    /// The program that does it.
    @ObservationIgnored private let updater: any UpdaterStarting
    /// The language the updater should speak; empty for the Mac's.
    @ObservationIgnored private let language: @MainActor () -> String
    /// The time.
    @ObservationIgnored private let now: @MainActor () -> Date
    /// Wakes up for the next check.
    @ObservationIgnored private let alarm = DeadlineAlarm()
    /// The switch.
    @ObservationIgnored private var subscription: ChangeSubscription?
    /// Bumped to read the date again.
    private var revision = 0

    /// Creates the controller; nothing happens until `start()`.
    /// - Parameters:
    ///   - settings: The settings.
    ///   - updater: The program that does it.
    ///   - language: The language it should speak.
    ///   - now: The time.
    public init(
        settings: SettingsStore, updater: any UpdaterStarting = EmbeddedUpdater(),
        language: @escaping @MainActor () -> String = { "" }, now: @escaping @MainActor () -> Date = { Date() }
    ) {
        // Kept.
        self.settings = settings
        // Kept.
        self.updater = updater
        // Kept.
        self.language = language
        // Kept.
        self.now = now
    }

    /// Whether this copy of the app can update itself.
    public var isSetUp: Bool {
        // Builds from source can't.
        updater.isSetUp
    }

    /// When the last check was.
    public var lastCheck: Date? {
        // Read again when asked to.
        _ = revision
        // Sparkle writes it.
        return settings.defaults.object(forKey: Self.lastCheckKey) as? Date
    }

    /// Follows the switch from now on.
    public func start() {
        // Nothing to do in builds without a key.
        guard isSetUp, subscription == nil else { return }
        // On or off.
        subscription = settings.onChange(of: UpdateSettings.checksDaily) { [weak self] _ in self?.plan() }
        // As it is now.
        plan()
    }

    /// Stops waiting, on quit.
    public func stop() {
        // No switch.
        subscription?.cancel()
        // Forgotten.
        subscription = nil
        // No check.
        alarm.cancel()
    }

    /// Looks now, because the user asked. Also finds a version they skipped.
    public func checkNow() {
        // Builds without a key can't.
        guard isSetUp else { return }
        // Shows its own windows.
        updater.start(arguments: arguments(isQuiet: false))
    }

    /// Reads the time of the last check again, for a view that appears.
    public func refresh() {
        // Views read it anew.
        revision &+= 1
    }

    /// Waits for the next daily check, or looks at once if it's due.
    private func plan() {
        // Turned off.
        guard settings[UpdateSettings.checksDaily] else { return alarm.cancel() }
        // When the next one is due.
        let wait = wait(until: now())
        // A late one is fine, so macOS can do it together with other things.
        alarm.arm(at: .now + .seconds(wait), tolerance: .seconds(wait / 10)) { [weak self] in self?.checkQuietly() }
    }

    /// How long the next daily check is away, in seconds.
    /// - Parameter date: The time.
    func wait(until date: Date) -> TimeInterval {
        // The last one; one from the future comes from a clock that was wrong.
        let last = lastCheck.flatMap { $0 > date ? nil : $0 } ?? .distantPast
        // Never within the first minute, when the Mac has enough to do.
        return max(60, Self.day - date.timeIntervalSince(last))
    }

    /// Whether a daily check is planned.
    var isWaiting: Bool {
        // The alarm is set.
        alarm.isArmed
    }

    /// The daily check.
    private func checkQuietly() {
        // Shows something only if there's an update.
        updater.start(arguments: arguments(isQuiet: true))
        // The next one in a day, whatever comes of this one.
        alarm.arm(at: .now + .seconds(Self.day), tolerance: .seconds(Self.day / 10)) { [weak self] in
            // Again.
            self?.checkQuietly()
        }
    }

    /// What the updater is told.
    /// - Parameter isQuiet: Whether nobody clicked.
    func arguments(isQuiet: Bool) -> [String] {
        // Nothing, for an ordinary check.
        var arguments: [String] = []
        // Only shows up with an update.
        if isQuiet { arguments.append("--quiet") }
        // Betas too.
        if settings[UpdateSettings.includesBetas] { arguments.append("--betas") }
        // Without asking.
        if settings[UpdateSettings.installsByItself] { arguments.append("--automatic") }
        // In the app's language, if it isn't the Mac's.
        if !language().isEmpty { arguments += ["-AppleLanguages", "(\(language()))"] }
        // For the program.
        return arguments
    }
}
