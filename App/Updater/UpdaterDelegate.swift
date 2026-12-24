// AppKit provides the application delegate.
import AppKit
// OSLog provides Logger.
import OSLog
// Sparkle finds, checks and installs updates.
import Sparkle

/// Runs one check for updates and ends (APP-07).
@MainActor
final class UpdaterDelegate: NSObject, NSApplicationDelegate {
    /// What the app asked for.
    private let request: UpdateRequest
    /// Sparkle, once it runs.
    private var updater: SPUUpdater?
    /// Notes problems.
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "updater", category: "updates")

    /// Creates the delegate.
    /// - Parameter request: What the app asked for.
    init(request: UpdateRequest) {
        // Kept.
        self.request = request
    }

    /// Starts Sparkle for the app around this program and looks for an update once.
    func applicationDidFinishLaunching(_ notification: Notification) {
        // The app.
        guard let host = UpdateRequest.host(of: Bundle.main.bundleURL, identifier: Bundle.main.bundleIdentifier) else {
            // A copy somewhere else.
            logger.error("not inside the app it belongs to")
            // Nothing to do.
            exit(EXIT_FAILURE)
        }
        // Sparkle's own windows, with the app's name and icon.
        let driver = SPUStandardUserDriver(hostBundle: host, delegate: nil)
        // The app is what's replaced, and also what has to end first and starts again afterwards.
        let updater = SPUUpdater(hostBundle: host, applicationBundle: host, userDriver: driver, delegate: self)
        // Kept.
        self.updater = updater
        // Started, or not: without a public key in the app Sparkle refuses.
        do {
            // Checks the app's keys and address.
            try updater.start()
        } catch {
            // In the log; the app doesn't offer updates in that case.
            logger.error("could not start: \(error.localizedDescription, privacy: .public)")
            // Nothing to do.
            exit(EXIT_FAILURE)
        }
        // As the switch says; Sparkle reads it from the app's settings.
        if updater.automaticallyDownloadsUpdates != request.installsByItself {
            // Kept there for the installer as well.
            updater.automaticallyDownloadsUpdates = request.installsByItself
        }
        // Once.
        if request.isQuiet {
            // Shows something only if there's an update.
            updater.checkForUpdatesInBackground()
        } else {
            // Somebody waits for an answer, so the windows come to the front.
            NSApp.activate()
            // Says so when there's none.
            updater.checkForUpdates()
        }
    }

    /// The app was asked for a check while this one still shows something.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // To the front.
        NSApp.activate()
        // Sparkle shows what it has.
        updater?.checkForUpdates()
        // Done.
        return false
    }
}

extension UpdaterDelegate: SPUUpdaterDelegate {
    /// Which updates count beside the ordinary ones.
    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        // Sparkle calls on the main thread.
        MainActor.assumeIsolated { request.includesBetas ? ["beta"] : [] }
    }

    /// The check is over: nothing was found, the user said no, it failed, or the installer has everything.
    nonisolated func updater(
        _ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?
    ) {
        // One check, one run.
        exit(EXIT_SUCCESS)
    }
}
