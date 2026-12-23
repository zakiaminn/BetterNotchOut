// AppKit announces apps coming to the front, desktops and displays changing.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge watches and moves the windows.
import SystemBridge

/// What keeping windows below the island needs from the outside world.
struct WindowsBelowEnvironment {
    /// Other apps' windows.
    var windows: any WindowControlling
    /// Tells when the front app's windows change.
    var changes: any WindowChangeWatching
    /// The app's own windows, such as Settings.
    var ownWindows: @MainActor () -> [OwnWindow]
    /// Every display, with how far its island reaches down; 0 without an island.
    var strips: @MainActor () -> [TopStrip]
    /// The apps that have windows.
    var apps: @MainActor () -> [OtherApp]
    /// The app in front.
    var frontApp: @MainActor () -> OtherApp?
    /// Whether the mouse button is down, so a window may still be moving.
    var isDragging: @MainActor () -> Bool
    /// How long windows must be still before one is moved, so animations finish first.
    var settleDelay: Duration
    /// How long to wait before asking a starting app again.
    var retryDelay: Duration

    /// The real world.
    /// - Parameter settings: The island's settings, which decide its size.
    @MainActor static func live(settings: SettingsStore) -> WindowsBelowEnvironment {
        // Real windows.
        WindowsBelowEnvironment(
            windows: WindowControlBridge.shared, changes: WindowChangeBridge.shared,
            ownWindows: { OwnWindow.open() },
            strips: {
                // The islands, by display.
                let islands = ScreenMap.restingIslands(settings: settings)
                // Each display, so a window on one without an island isn't taken for another's.
                return ScreenMap.current().map { area in
                    // Its island, if any.
                    let island = islands[area.displayID]
                    // Put together.
                    return TopStrip(area: area, islandBottom: island?.bottom ?? 0, gap: island?.gap ?? 0)
                }
            },
            apps: { OtherApp.regular() }, frontApp: { OtherApp.frontmost() },
            isDragging: { NSEvent.pressedMouseButtons & 1 == 1 }, settleDelay: .milliseconds(200),
            retryDelay: .seconds(1))
    }
}

/// Moves windows that slid under the island down, on displays where the menu bar hides itself and
/// macOS leaves them there (WIN-06). Full-screen windows are left alone.
@MainActor
final class WindowsBelowFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "windowsBelow"
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Keep Windows Below", bundle: .module)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Keeps windows from going under the island on displays where the menu bar is hidden.",
            bundle: .module)
    }
    /// How often a starting app is asked again.
    private static let attempts = 5
    /// What macOS announces when one of our own windows opens, moves or changes size.
    private static let ownChanges = [
        // Opened, or clicked.
        NSWindow.didBecomeKeyNotification,
        // Moved.
        NSWindow.didMoveNotification,
        // Resized.
        NSWindow.didResizeNotification,
    ]
    /// Our own process.
    private static let ownProcess = getpid()

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: WindowsBelowEnvironment
    /// Whether windows are watched: while Accessibility is granted.
    private var isWatching = false
    /// The apps whose windows should be looked at.
    private var pending: Set<pid_t> = []
    /// Counts changes, to notice when they stop.
    private var changeCount = 0
    /// Waits for windows to be still, then moves them.
    private(set) var work: Task<Void, Never>?
    /// Switches to the app in front.
    private(set) var following: Task<Void, Never>?
    /// Windows that wouldn't move, and where; they're left alone until they go somewhere else.
    private var stubborn: [Int: CGRect] = [:]

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real windows.
        self.init(context: context, environment: .live(settings: context.settings))
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: WindowsBelowEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Watches windows once Accessibility is granted.
    func start() async throws {
        // While granted.
        context.whileGranted(
            [.accessibility],
            begin: { [weak self] in self?.begin() ?? [] },
            end: { [weak self] in self?.end() })
        // Noted.
        context.logger.info("keeping windows below the island started")
    }

    /// Stops watching; windows stay where they are.
    func stop() async {
        // No more changes.
        end()
        // Let a move in progress finish.
        await work?.value
        // The observer is gone.
        await following?.value
        // Everything else.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("keeping windows below the island stopped")
    }

    /// Starts watching and puts every window right once.
    /// - Returns: What to release when Accessibility goes away.
    private func begin() -> [ResourceLedger.Token] {
        // Changes count from here.
        isWatching = true
        // The workspace's announcements.
        let workspace = NSWorkspace.shared.notificationCenter
        // What to let go of.
        let tokens = [
            // Another app in front.
            context.resources.observe(NSWorkspace.didActivateApplicationNotification, in: workspace) { [weak self] in
                // Watch that one.
                self?.followFrontApp()
            },
            // Another desktop, with other windows.
            context.resources.observe(NSWorkspace.activeSpaceDidChangeNotification, in: workspace) { [weak self] in
                // All of them.
                self?.checkEveryApp()
            },
            // Displays connected, moved or resized.
            context.resources.observe(NSApplication.didChangeScreenParametersNotification) { [weak self] in
                // All of them.
                self?.checkEveryApp()
            },
        ]
        // Our own windows.
        let ownTokens = Self.ownChanges.map { name in
            // Each kind of change.
            context.resources.observe(name) { [weak self] in
                // One of ours.
                self?.checkOwnWindows()
            }
        }
        // The app in front now.
        followFrontApp()
        // And the windows already open.
        checkEveryApp()
        // Held by the gate.
        return tokens + ownTokens
    }

    /// Stops watching.
    private func end() {
        // Changes no longer count.
        isWatching = false
        // Nothing left to look at.
        pending = []
        // Stop waiting.
        work?.cancel()
        // Forgotten.
        stubborn = [:]
        // Nobody.
        follow(nil)
    }

    /// Watches the app in front.
    func followFrontApp() {
        // Ours, or nobody: keep nothing.
        let app = environment.frontApp()?.processID
        // Switch.
        follow(app)
        // It may have opened a window since.
        if let app { check([app]) }
    }

    /// Looks at the windows of every app, ours included.
    func checkEveryApp() {
        // All of them.
        check(Set(environment.apps().map(\.processID)).union([Self.ownProcess]))
    }

    /// Looks at our own windows, if one is open.
    func checkOwnWindows() {
        // The island's panel changes size too, and there's nothing to do for that.
        guard !environment.ownWindows().isEmpty else { return }
        // Once they're still.
        check([Self.ownProcess])
    }

    /// Watches an app instead of the one before.
    /// - Parameter processID: The app, or nil for none.
    private func follow(_ processID: pid_t?) {
        // The switch before this one.
        let previous = following
        // Not worth finishing.
        previous?.cancel()
        // In order, off the main thread.
        following = Task { [weak self, environment] in
            // One at a time.
            await previous?.value
            // A starting app may not answer yet.
            for _ in 0..<Self.attempts {
                // Switch.
                let answered = await environment.changes.watch(processID) {
                    // Something happened to one of its windows.
                    if let processID { self?.check([processID]) }
                }
                // Done, or meant to stop, or overtaken.
                if answered || processID == nil || Task.isCancelled { return }
                // A little later.
                try? await Task.sleep(for: environment.retryDelay)
                // Overtaken meanwhile.
                if Task.isCancelled { return }
            }
        }
    }

    /// Looks at some apps' windows once they've been still for a moment.
    /// - Parameter apps: The apps' processes.
    private func check(_ apps: Set<pid_t>) {
        // Not without permission.
        guard isWatching else { return }
        // Added to the rest.
        pending.formUnion(apps)
        // Start waiting over.
        changeCount += 1
        // Already waiting.
        guard work == nil else { return }
        // Wait, then look.
        work = Task { [weak self] in
            // Until nothing is left.
            await self?.run()
            // The next change starts over.
            self?.work = nil
            // Permission came back while the old wait was ending.
            if let self, !self.pending.isEmpty { self.check([]) }
        }
    }

    /// Waits until windows are still, moves those that need it, and repeats while there's news.
    private func run() async {
        // More to look at.
        while !pending.isEmpty, !Task.isCancelled {
            // What has happened so far.
            let seen = changeCount
            // A moment.
            try? await Task.sleep(for: environment.settleDelay)
            // Stopped.
            guard !Task.isCancelled else { return }
            // Still moving, or still held.
            guard seen == changeCount, !environment.isDragging() else { continue }
            // These.
            let apps = pending
            // News from here on count again.
            pending = []
            // Put right.
            await settle(apps)
        }
    }

    /// The strip of the display a window is on, or nil when it's on none.
    /// - Parameters:
    ///   - frame: The window's frame in global top-left points.
    ///   - strips: Every display's strip.
    private static func strip(for frame: CGRect, in strips: [TopStrip]) -> TopStrip? {
        // Its display.
        guard let area = ScreenMap.area(for: frame, in: strips.map(\.area)), area.frame.intersects(frame) else {
            // Nowhere to be seen.
            return nil
        }
        // That display's.
        return strips.first { $0.area == area }
    }

    /// Moves windows out of the island's strip.
    /// - Parameter apps: The apps whose windows to look at.
    private func settle(_ apps: Set<pid_t>) async {
        // Every display.
        let strips = environment.strips()
        // macOS does it on all of them.
        guard strips.contains(where: { !$0.isReserved }) else { return }
        // Ours, which AppKit moves.
        if apps.contains(Self.ownProcess) {
            // Each one.
            for window in environment.ownWindows() {
                // Moved if it reaches into its display's strip.
                if let target = Self.strip(for: window.frame, in: strips)?
                    .target(for: window.frame, isResizable: window.isResizable)
                {
                    // Down.
                    window.move(target)
                }
            }
        }
        // Everyone else's, which Accessibility moves.
        let others = apps.subtracting([Self.ownProcess])
        // Nobody else.
        guard !others.isEmpty else { return }
        // Each window on this desktop.
        for window in await environment.windows.windows(of: Array(others)) {
            // Stopped.
            guard !Task.isCancelled else { return }
            // Not in the Dock, and not full screen.
            guard !window.isMinimized, !window.isFullScreen else { continue }
            // Its display's strip.
            guard let strip = Self.strip(for: window.frame, in: strips) else { continue }
            // Where it should go.
            guard let target = strip.target(for: window.frame, isResizable: window.isResizable) else {
                // Fine; it may be moved again later.
                stubborn[window.id] = nil
                // The next one.
                continue
            }
            // It refused from this very place.
            guard stubborn[window.id] != window.frame else { continue }
            // A game or player filling the screen its own way.
            guard await environment.windows.hasCloseButton(window.id) else { continue }
            // Moved, and made shorter if needed.
            let result = await environment.windows.setFrame(target, of: window.id)
            // Where it stayed, if it wouldn't go.
            if let result, result.minY < strip.limit - 1 { stubborn[window.id] = result }
        }
    }
}
