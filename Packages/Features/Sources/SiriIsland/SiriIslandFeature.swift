// AppKit knows which apps run.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge looks at the window list.
import SystemBridge

/// What the Siri island needs from the outside world.
struct SiriEnvironment {
    /// Siri's process, if it runs.
    var processID: @MainActor () -> pid_t?
    /// Calls back whenever apps start or quit, until the returned closure is called.
    var observeApps: @MainActor (@escaping @MainActor () -> Void) -> @MainActor () -> Void
    /// Whether a process shows a window.
    var isShowing: @Sendable (pid_t) async -> Bool
    /// Opens Siri.
    var open: @MainActor () -> Void
    /// The wait between looks while Siri is on screen, or was a moment ago.
    var quickPause: Duration
    /// The wait between looks while Siri only waits in the background.
    var slowPause: Duration

    /// Siri's panel.
    static let bundleID = "com.apple.Siri"
    /// The app that opens it.
    static let appURL = URL(fileURLWithPath: "/System/Applications/Siri.app")

    /// The real world.
    @MainActor static var live: SiriEnvironment {
        // The running apps, the window list and Siri's own app.
        SiriEnvironment(
            processID: {
                // At most one.
                NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
            },
            observeApps: { changed in
                // Background apps like Siri aren't announced, but they are in this list.
                let observation = NSWorkspace.shared.observe(\.runningApplications) { _, _ in
                    // Changes come on the main thread; a task keeps that certain.
                    Task { @MainActor in changed() }
                }
                // Ends it.
                return { observation.invalidate() }
            },
            isShowing: { await WindowListBridge.shared.isShowingWindow(processID: $0) },
            open: {
                // As if from the Applications folder.
                NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
            }, quickPause: .milliseconds(500), slowPause: .seconds(2))
    }
}

/// Shows on the island that Siri is there, and opens Siri with a shortcut (INP-11).
///
/// Siri's process starts when it's first called, so nothing is checked before that. While it runs,
/// the window list says whether it's on screen: often when it was just there, rarely otherwise.
@MainActor
final class SiriIslandFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "siriIsland"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Siri Island", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Lights up the notch while Siri is on screen, and opens Siri with a shortcut.", bundle: .texts)
    }

    /// ⌃⌥S opens Siri.
    static let shortcut = FeatureShortcut(id, "summon", initial: ShortcutKeys(1, [.control, .option]))
    /// The live activity's ID.
    static let activityID = "siriIsland.visible"
    /// How many quick looks follow after Siri was last seen or called: half a minute's worth.
    static let quickLooks = 60

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: SiriEnvironment
    /// Looks at the window list while Siri's process runs.
    private var watching: (processID: pid_t, token: ResourceLedger.Token)?
    /// Quick looks left before it slows down.
    private var quickLooksLeft = 0

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real everything.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: SiriEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Registers the shortcut and waits for Siri's process.
    func start() async throws {
        // Opens Siri.
        context.onShortcut(Self.shortcut) { [weak self] in self?.summon() }
        // For the palette, the launcher and knocks.
        context.addCommands { [weak self] in
            // One.
            [
                IslandCommand(
                    id: "siriIsland.open", title: String(localized: "Open Siri", bundle: .texts),
                    systemImage: SiriSymbol.name, keywords: ["assistant", "ask"]
                ) { self?.summon() }
            ]
        }
        // Siri starting or quitting.
        let stop = environment.observeApps { [weak self] in self?.appsChanged() }
        // Ended with the feature.
        context.resources.track(.observer) { stop() }
        // It may be there already.
        appsChanged()
        // Noted.
        context.logger.info("siri island started")
    }

    /// Stops looking.
    func stop() async {
        // The shortcut, the observer, the looks and the activity.
        context.resources.releaseAll()
        // Nothing watched.
        watching = nil
        // Noted.
        context.logger.info("siri island stopped")
    }

    /// Opens Siri.
    private func summon() {
        // Soon on screen.
        quickLooksLeft = Self.quickLooks
        // Opened.
        environment.open()
        // Looks again right away if it waits slowly.
        restart()
    }

    /// Starts or stops looking when Siri's process comes or goes.
    private func appsChanged() {
        // Now.
        let processID = environment.processID()
        // The same as before; other apps come and go all the time.
        guard processID != watching?.processID else { return }
        // It was just called.
        quickLooksLeft = Self.quickLooks
        // From scratch.
        restart()
    }

    /// Looks at Siri's windows from now on, if it runs.
    private func restart() {
        // Not the old way.
        if let watching { context.resources.release(watching.token) }
        // Gone.
        watching = nil
        // Running?
        guard let processID = environment.processID() else {
            // Not on screen then.
            return context.hideActivity(id: Self.activityID)
        }
        // Until Siri or the feature stops.
        let token = context.resources.task { [weak self] in
            // Again and again.
            while !Task.isCancelled {
                // One look, and how long to wait.
                guard let pause = await self?.look(at: processID) else { return }
                // A little early or late saves energy.
                try? await Task.sleep(for: pause, tolerance: pause / 4)
            }
        }
        // Kept.
        watching = (processID, token)
    }

    /// Checks whether Siri is on screen.
    /// - Parameter processID: Siri's process.
    /// - Returns: How long to wait before looking again.
    private func look(at processID: pid_t) async -> Duration {
        // Asked off the main thread.
        let isShowing = await environment.isShowing(processID)
        // Stopped meanwhile.
        guard !Task.isCancelled else { return environment.slowPause }
        // There.
        if isShowing {
            // Quick, to notice it leaving.
            quickLooksLeft = Self.quickLooks
            // Once.
            if !context.isShowingActivity(id: Self.activityID) { context.showActivity(Self.activity) }
        } else {
            // One less.
            quickLooksLeft = max(0, quickLooksLeft - 1)
            // Off the island.
            context.hideActivity(id: Self.activityID)
        }
        // Slower when it's been away for a while.
        return quickLooksLeft > 0 ? environment.quickPause : environment.slowPause
    }

    /// Siri's mark and a wave around the notch.
    private static var activity: LiveActivity {
        // Above music, below dictation and calls.
        LiveActivity(
            id: activityID, priority: ActivityPriority(rawValue: 780), wingWidth: 34, leading: { SiriMark() },
            trailing: { SiriWave() }, minimal: { SiriMark() })
    }
}
