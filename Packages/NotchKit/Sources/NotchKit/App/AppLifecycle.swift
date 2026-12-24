// AppKit provides NSApplication and NSRunningApplication.
import AppKit

/// Quit, restart and force quit (CORE-12), plus the single-instance check.
@MainActor
public enum AppLifecycle {
    /// The released app's bundle identifier. Builds from source have another (`Config/App.xcconfig`).
    public nonisolated static let releaseBundleID = "io.github.zakiaminn.betternotchout"

    /// Quits normally: features stop and clean up first.
    public static func quit() {
        // AppKit asks the app delegate, which stops features before replying.
        NSApp.terminate(nil)
    }

    /// Quits and opens the app again, e.g. after granting a permission.
    public static func restart() {
        // The bundle to reopen.
        let bundlePath = Bundle.main.bundlePath
        // Our process ID, which the helper waits on.
        let pid = ProcessInfo.processInfo.processIdentifier
        // A tiny shell helper that outlives us.
        let helper = Process()
        // Plain POSIX shell.
        helper.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Wait until this process has exited, then open the bundle again. The path is passed as
        // $0 rather than spliced into the script, so spaces or quotes in it can't break anything.
        helper.arguments = [
            "-c", "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$0\"", bundlePath,
        ]
        // Start the helper.
        do {
            // Launch it in the background.
            try helper.run()
            // Log the restart.
            Log.app.notice("restarting")
        } catch {
            // Without the helper we'd quit and never come back, so stay running instead.
            Log.app.error("could not start the restart helper: \(error.localizedDescription, privacy: .public)")
            // Don't quit.
            return
        }
        // Quit normally; the helper reopens us once we're gone.
        quit()
    }

    /// Quits immediately, skipping feature cleanup. For when the app misbehaves.
    public static func forceQuit() {
        // Log it so the reason is in the unified log.
        Log.app.notice("force quit")
        // End the process now. macOS releases our windows, hotkeys and taps with it.
        exit(EXIT_SUCCESS)
    }

    /// The identifiers that count as another copy of an app.
    /// - Parameter bundleID: The app's own.
    static func copies(of bundleID: String) -> Set<String> {
        // The release and a build from source.
        let known: Set<String> = [releaseBundleID, "\(releaseBundleID).dev"]
        // They look for each other; a copy given a name of its own, for measuring, runs beside them.
        return known.contains(bundleID) ? known : [bundleID]
    }

    /// Returns true when another copy of the app is already running (this copy should then quit).
    ///
    /// A release and a build from source count as the same app: two islands would sit on top of each
    /// other, and both would write to the same files in Application Support.
    public static func isAnotherInstanceRunning() -> Bool {
        // Our bundle identifier; without one we can't tell.
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        // Our own process ID.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Each identifier a copy may have.
        return copies(of: bundleID).contains { candidate in
            // Any other running app with it counts.
            NSRunningApplication.runningApplications(withBundleIdentifier: candidate)
                .contains { $0.processIdentifier != ownPID && !$0.isTerminated }
        }
    }
}
