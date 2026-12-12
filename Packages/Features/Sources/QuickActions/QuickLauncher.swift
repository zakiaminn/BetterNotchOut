// AppKit provides NSWorkspace.
import AppKit

/// Opens what a quick action or saved link points at. The app uses `WorkspaceLauncher`; tests
/// use a recorder, so nothing is ever opened while testing.
@MainActor
protocol QuickLaunching: AnyObject {
    /// Opens a URL or an app.
    /// - Parameter launch: What to open.
    /// - Returns: False when it couldn't be opened (no app for the URL, app not installed).
    func open(_ launch: QuickLaunch) -> Bool

    /// Tells the user something couldn't be opened.
    func signalFailure()
}

/// Opens URLs and apps through `NSWorkspace`.
@MainActor
final class WorkspaceLauncher: QuickLaunching {
    /// Creates a launcher.
    init() {}

    /// Opens a URL in the app that handles it, or an app by bundle ID.
    /// - Parameter launch: What to open.
    func open(_ launch: QuickLaunch) -> Bool {
        // Pick by kind.
        switch launch {
        case .url(let url):
            // The handler for its scheme; false when there's none.
            return NSWorkspace.shared.open(url)
        case .application(let bundleID):
            // Where the app is installed.
            guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
                // Not installed.
                return false
            }
            // Launch it, or bring it forward when it's running.
            NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            // Found and asked to open.
            return true
        }
    }

    /// The usual macOS "can't do that" sound.
    func signalFailure() {
        // Beep.
        NSSound.beep()
    }
}
