// AppKit provides NSWorkspace and NSRunningApplication.
import AppKit
// NotchKit provides the resource ledger.
import NotchKit

/// Hides an app. The only thing the blocker can do to another app: there's deliberately no way
/// to quit or terminate one through it (TIME-04: hidden, never quit).
@MainActor
protocol AppHiding {
    /// Hides the app with a process ID; returns whether macOS accepted.
    /// - Parameter processID: The app's process.
    func hide(processID: pid_t) -> Bool
}

/// Hides apps with `NSRunningApplication.hide()`, which is the same as the app's Hide command:
/// windows go away, nothing is closed, unsaved work stays.
struct WorkspaceAppHider: AppHiding {
    /// Hides the app if it's still running.
    /// - Parameter processID: The app's process.
    func hide(processID: pid_t) -> Bool {
        // Look the app up; it may have quit meanwhile.
        guard let app = NSRunningApplication(processIdentifier: processID) else { return false }
        // Hide it (never terminate).
        return app.hide()
    }
}

/// Hides chosen apps when they come forward during a Pomodoro focus session (TIME-04).
///
/// It listens to app activations only while blocking is on and a focus session runs, and never
/// polls.
@MainActor
final class DistractionBlocker {
    /// What hides apps.
    private let hider: any AppHiding
    /// Where the activation observer is tracked.
    private let resources: ResourceLedger
    /// Our own bundle ID, never hidden.
    private let ownBundleID: String?
    /// The activation observer, while blocking.
    private var observerToken: ResourceLedger.Token?
    /// Bundle IDs to hide.
    private(set) var blockedBundleIDs: Set<String> = []
    /// Apps hidden in this session, for the tab's note.
    private(set) var hiddenCount = 0

    /// Creates a blocker.
    /// - Parameters:
    ///   - resources: The feature's ledger, which owns the observer.
    ///   - hider: What hides apps.
    ///   - ownBundleID: Our bundle ID, never hidden.
    init(
        resources: ResourceLedger, hider: any AppHiding = WorkspaceAppHider(),
        ownBundleID: String? = Bundle.main.bundleIdentifier
    ) {
        // Keep the ledger.
        self.resources = resources
        // Keep the hider.
        self.hider = hider
        // Keep our ID.
        self.ownBundleID = ownBundleID
    }

    /// Whether it's watching for blocked apps.
    var isActive: Bool {
        // Watching means an observer is installed.
        observerToken != nil
    }

    /// Whether an app should be hidden.
    /// - Parameters:
    ///   - bundleID: The app that came forward.
    ///   - blocked: The blocked list.
    ///   - ownBundleID: Our own ID.
    nonisolated static func shouldHide(bundleID: String?, blocked: Set<String>, ownBundleID: String?) -> Bool {
        // Apps without an ID can't be listed.
        guard let bundleID else { return false }
        // Never hide ourselves; otherwise only listed apps.
        return bundleID != ownBundleID && blocked.contains(bundleID)
    }

    /// Turns blocking on or off and sets the list.
    /// - Parameters:
    ///   - active: Whether to block now (blocking on and a focus session running).
    ///   - blocked: Bundle IDs to hide.
    func update(active: Bool, blocked: [String]) {
        // Keep the list.
        blockedBundleIDs = Set(blocked)
        // Nothing to block with an empty list.
        let shouldWatch = active && !blockedBundleIDs.isEmpty
        // Start or stop watching.
        if shouldWatch && observerToken == nil {
            // A fresh count each session.
            hiddenCount = 0
            // Watch activations.
            observerToken = resources.observe(
                NSWorkspace.didActivateApplicationNotification, in: NSWorkspace.shared.notificationCenter,
                extract: { notification in
                    // The app that came forward, as plain values.
                    let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                    // Its bundle ID and process.
                    return AppIdentity(bundleID: app?.bundleIdentifier, processID: app?.processIdentifier ?? 0)
                },
                handler: { [weak self] identity in
                    // Hide it if it's on the list.
                    self?.appCameForward(identity)
                })
            // The app in front right now may already be a blocked one.
            let front = NSWorkspace.shared.frontmostApplication
            // Check it too.
            appCameForward(AppIdentity(bundleID: front?.bundleIdentifier, processID: front?.processIdentifier ?? 0))
        } else if !shouldWatch, let token = observerToken {
            // Stop watching.
            resources.release(token)
            // Forget the token.
            observerToken = nil
        }
    }

    /// Hides an app that came forward if it's blocked.
    /// - Parameter identity: The app.
    func appCameForward(_ identity: AppIdentity) {
        // Only listed apps, never ourselves, and only real processes.
        guard identity.processID > 0,
            Self.shouldHide(bundleID: identity.bundleID, blocked: blockedBundleIDs, ownBundleID: ownBundleID)
        else { return }
        // Hide it.
        if hider.hide(processID: identity.processID) {
            // Count it.
            hiddenCount += 1
        }
    }
}

/// An app as plain values, safe to pass between threads.
struct AppIdentity: Sendable, Equatable {
    /// Its bundle ID, if it has one.
    let bundleID: String?
    /// Its process ID.
    let processID: pid_t
}
