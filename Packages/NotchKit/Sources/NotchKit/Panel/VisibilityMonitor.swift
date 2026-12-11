// AppKit provides NSWorkspace and NSScreen.
import AppKit
// SystemBridge provides the off-main window-server, power, capture and Accessibility queries.
import SystemBridge

/// Works out when islands should step aside (BEH-02…05) and why.
///
/// It listens only for what the current settings need: app switches while an app list, the
/// menu check or the full-screen rule is on; Space changes while the full-screen or menu rule is
/// on; and a slow capture check only while "hidden everywhere" is chosen. With the defaults on a
/// Mac with nothing in full screen, that's two workspace notifications and no timers.
@MainActor
public final class VisibilityMonitor {
    /// Seconds between capture checks while "hidden everywhere" is on; SkyLight has no notification.
    static let captureCheckInterval: TimeInterval = 2
    /// Seconds after a Space change to look again, once the full-screen animation has finished.
    static let fullScreenSettleDelay: TimeInterval = 0.8

    /// Called after anything that affects visibility changed.
    public var onChange: (() -> Void)?

    /// Typed preferences.
    private let settings: SettingsStore
    /// The front app's bundle ID.
    private(set) var frontBundleID: String?
    /// Display → process owning a full-screen window there.
    private(set) var fullScreenOwners: [DisplayID: pid_t] = [:]
    /// Processes keeping the display awake (playing video).
    private(set) var mediaPIDs: Set<pid_t> = []
    /// The front app's menu titles, in global top-left coordinates.
    private(set) var menuItemFrames: [CGRect] = []
    /// Whether a screen capture is running.
    private(set) var isCaptureActive = false
    /// Workspace observers, present only while a rule needs them.
    private var observers: [NSObjectProtocol] = []
    /// The capture polling loop, present only while "hidden everywhere" is chosen.
    private var captureTask: Task<Void, Never>?
    /// The latest full-screen check, so checks never overlap.
    private var fullScreenTask: Task<Void, Never>?
    /// The latest menu check, so checks never overlap.
    private var menuTask: Task<Void, Never>?
    /// A delayed second full-screen check after a Space change.
    private var settleTask: Task<Void, Never>?

    /// Creates the monitor; nothing is observed until `reconfigure()`.
    /// - Parameter settings: Typed preferences.
    public init(settings: SettingsStore) {
        // Store the settings.
        self.settings = settings
    }

    /// Installs or removes observers to match the current settings, then re-checks.
    public func reconfigure() {
        // App switches matter for the app list, the menu rule and the full-screen rule.
        let wantsAppSwitches =
            !settings[BehaviorSettings.hiddenApps].isEmpty || settings[BehaviorSettings.hideWhenMenusOverlap]
            || settings[BehaviorSettings.fullScreen] != .show
        // Space changes matter for the full-screen and menu rules.
        let wantsSpaceChanges =
            settings[BehaviorSettings.fullScreen] != .show || settings[BehaviorSettings.hideWhenMenusOverlap]
        // Start from nothing; re-adding is cheap and keeps this simple.
        removeObservers()
        // The workspace's own center carries both notifications.
        let center = NSWorkspace.shared.notificationCenter
        // App switches.
        if wantsAppSwitches {
            // Follow the front app.
            observers.append(
                center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) {
                    [weak self] _ in
                    // Delivered on the main queue.
                    MainActor.assumeIsolated {
                        // Re-check everything that depends on the front app.
                        self?.frontAppChanged()
                    }
                })
        }
        // Space changes (entering and leaving full screen creates and removes Spaces).
        if wantsSpaceChanges {
            // Follow the active Space.
            observers.append(
                center.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) {
                    [weak self] _ in
                    // Delivered on the main queue.
                    MainActor.assumeIsolated {
                        // Re-check now and once the animation settles.
                        self?.spaceChanged()
                    }
                })
        }
        // The capture loop runs only for "hidden everywhere".
        if settings[BehaviorSettings.capturePrivacy] == .hiddenEverywhere {
            // Start it if needed.
            startCaptureChecks()
        } else {
            // Stop it, and forget any capture seen.
            stopCaptureChecks()
        }
        // Clear data for rules that are off, so stale results never hide an island.
        if settings[BehaviorSettings.fullScreen] == .show { fullScreenOwners = [:] }
        // Same for the menu rule.
        if !settings[BehaviorSettings.hideWhenMenusOverlap] { menuItemFrames = [] }
        // Read the current state for the rules that are on.
        frontAppChanged()
    }

    /// Stops every observer, loop and pending check.
    public func stop() {
        // Workspace observers.
        removeObservers()
        // The capture loop.
        stopCaptureChecks()
        // Pending checks.
        fullScreenTask?.cancel()
        // The menu check.
        menuTask?.cancel()
        // The delayed check.
        settleTask?.cancel()
    }

    /// Why an island on one display should hide right now (everything except the user's own hide).
    /// - Parameters:
    ///   - displayID: The display.
    ///   - screenFrame: The display's frame in AppKit coordinates.
    ///   - closedFrame: The resting island's frame in AppKit coordinates.
    ///   - screens: Every display's frame, to place the menu bar.
    public func reasons(
        for displayID: DisplayID, screenFrame: CGRect, closedFrame: CGRect, screens: [CGRect]
    ) -> Set<IslandHideReason> {
        // The answer so far.
        var reasons = Set<IslandHideReason>()
        // An app from the user's list is in front (BEH-04).
        if let frontBundleID, settings[BehaviorSettings.hiddenApps].contains(frontBundleID) {
            // Hide everywhere.
            reasons.insert(.hiddenApp)
        }
        // A full-screen app is in front on this display (BEH-03).
        if let owner = fullScreenOwners[displayID] {
            // The rule decides whether that's enough.
            switch settings[BehaviorSettings.fullScreen] {
            // Never hide.
            case .show: break
            // Always hide.
            case .hideAll: reasons.insert(.fullScreen)
            // Hide only while it plays video.
            case .hideForMedia: if mediaPIDs.contains(owner) { reasons.insert(.fullScreen) }
            }
        }
        // The front app's menus reach the island (BEH-02).
        if settings[BehaviorSettings.hideWhenMenusOverlap],
            Self.menusOverlap(menuItemFrames, screenFrame: screenFrame, closedFrame: closedFrame, screens: screens)
        {
            // Step aside so the menus can be clicked.
            reasons.insert(.menusOverlap)
        }
        // The display is mirrored (BEH-05).
        if settings[BehaviorSettings.hideWhileMirroring] && CGDisplayIsInMirrorSet(displayID) != 0 {
            // Keep it off the projector.
            reasons.insert(.mirroring)
        }
        // A capture is running and the user wants the island gone during captures (BEH-05).
        if settings[BehaviorSettings.capturePrivacy] == .hiddenEverywhere && isCaptureActive {
            // Hide.
            reasons.insert(.capture)
        }
        // Hand back the reasons.
        return reasons
    }

    /// Whether any menu title, moved onto this display's menu bar, overlaps the resting island.
    ///
    /// The menu bar's titles are reported for the display that has the active menu bar; with
    /// separate Spaces per display every display shows the same titles at the same offset from its
    /// left edge, so they're shifted onto this display before comparing. Pure, so it's unit-tested.
    /// - Parameters:
    ///   - items: Menu title frames in global top-left coordinates.
    ///   - screenFrame: This display's frame (AppKit coordinates; x matches the global x).
    ///   - closedFrame: The resting island's frame (AppKit coordinates).
    ///   - screens: Every display's frame, to find which one the titles are on.
    static func menusOverlap(_ items: [CGRect], screenFrame: CGRect, closedFrame: CGRect, screens: [CGRect]) -> Bool {
        // No titles, no overlap.
        guard let first = items.first else { return false }
        // The display the titles are on: the one whose x range holds the first title.
        let menuScreen = screens.first { $0.minX <= first.minX && first.minX < $0.maxX } ?? screenFrame
        // How far to shift the titles onto this display.
        let shift = screenFrame.minX - menuScreen.minX
        // A few points of breathing room on either side of the island.
        let islandRange = (closedFrame.minX - 4)...(closedFrame.maxX + 4)
        // Any title whose horizontal span meets the island's.
        return items.contains { item in
            // The title's span on this display.
            let span = (item.minX + shift)...(item.maxX + shift)
            // Overlapping ranges.
            return span.overlaps(islandRange)
        }
    }

    // MARK: Checks

    /// The front app changed: re-read it and re-run the checks that depend on it.
    private func frontAppChanged() {
        // The app now in front.
        let app = NSWorkspace.shared.frontmostApplication
        // Its bundle ID.
        frontBundleID = app?.bundleIdentifier
        // Full-screen state can change with the front app.
        if settings[BehaviorSettings.fullScreen] != .show { checkFullScreen() }
        // Menus belong to the front app.
        if settings[BehaviorSettings.hideWhenMenusOverlap], let pid = app?.processIdentifier { checkMenus(pid: pid) }
        // The app list can change visibility at once.
        onChange?()
    }

    /// The active Space changed: check now and again after the full-screen animation.
    private func spaceChanged() {
        // Check now.
        frontAppChanged()
        // Replace an older delayed check.
        settleTask?.cancel()
        // Check again once windows have settled into place.
        settleTask = Task { @MainActor [weak self] in
            // Wait for the animation.
            try? await Task.sleep(for: .seconds(Self.fullScreenSettleDelay), tolerance: .seconds(0.1))
            // Cancelled by a newer change.
            guard !Task.isCancelled else { return }
            // Look again.
            self?.frontAppChanged()
        }
    }

    /// Asks the window server, off the main thread, which displays are full screen.
    private func checkFullScreen() {
        // Replace an older check.
        fullScreenTask?.cancel()
        // The displays to check.
        let displays = NSScreen.screens.compactMap(\.displayID)
        // Whether video matters.
        let wantsMedia = settings[BehaviorSettings.fullScreen] == .hideForMedia
        // Our own process, whose windows never count.
        let ownPID = ProcessInfo.processInfo.processIdentifier
        // Run the queries on the bridge's actor.
        fullScreenTask = Task { @MainActor [weak self] in
            // Which displays show a full-screen Space; nil if SkyLight can't say.
            let known = await SpacesBridge.shared.fullScreenDisplays(displays)
            // Who's full screen where.
            let owners = await WindowListBridge.shared.fullScreenOwners(
                displays: displays, knownFullScreen: known, ignoringPID: ownPID)
            // Who's playing video, only when it matters and something is full screen.
            let media =
                wantsMedia && !owners.isEmpty ? await WindowListBridge.shared.processesPreventingDisplaySleep() : []
            // A newer check replaced this one.
            guard !Task.isCancelled, let self else { return }
            // Only report real changes.
            guard owners != self.fullScreenOwners || media != self.mediaPIDs else { return }
            // Store them.
            self.fullScreenOwners = owners
            // Store the video players.
            self.mediaPIDs = media
            // Note it (counts only, no app names).
            Log.island.debug("full screen on \(owners.count) displays, \(media.count) apps playing video")
            // Tell the owner.
            self.onChange?()
        }
    }

    /// Asks the front app, off the main thread, where its menu titles are.
    /// - Parameter pid: The front app's process ID.
    private func checkMenus(pid: pid_t) {
        // Replace an older check.
        menuTask?.cancel()
        // Run the query on the Accessibility actor (which has hard timeouts).
        menuTask = Task { @MainActor [weak self] in
            // The titles' frames.
            let frames = await AccessibilityBridge.shared.menuBarItemFrames(pid: pid)
            // A newer check replaced this one.
            guard !Task.isCancelled, let self, frames != self.menuItemFrames else { return }
            // Store them.
            self.menuItemFrames = frames
            // Tell the owner.
            self.onChange?()
        }
    }

    /// Starts the capture loop if it isn't running.
    private func startCaptureChecks() {
        // Already running.
        guard captureTask == nil else { return }
        // Check, sleep, repeat, until cancelled.
        captureTask = Task { @MainActor [weak self] in
            // Until stopped.
            while !Task.isCancelled {
                // Ask SkyLight on its actor; nil (unavailable) counts as no capture.
                let active = await ScreenCaptureBridge.shared.isCaptureActive() ?? false
                // Stopped meanwhile, or gone.
                guard !Task.isCancelled, let self else { return }
                // Report changes only.
                if active != self.isCaptureActive {
                    // Store it.
                    self.isCaptureActive = active
                    // Tell the owner.
                    self.onChange?()
                }
                // Wait, with generous leeway so macOS can batch the wakeup (PRD rule 2).
                try? await Task.sleep(for: .seconds(Self.captureCheckInterval), tolerance: .seconds(0.5))
            }
        }
    }

    /// Stops the capture loop and forgets any capture seen.
    private func stopCaptureChecks() {
        // End the loop.
        captureTask?.cancel()
        // Forget it.
        captureTask = nil
        // No capture is assumed once we stop looking.
        isCaptureActive = false
    }

    /// Removes the workspace observers.
    private func removeObservers() {
        // The center they were added to.
        let center = NSWorkspace.shared.notificationCenter
        // Remove each one.
        for observer in observers {
            // Stop listening.
            center.removeObserver(observer)
        }
        // Forget them.
        observers.removeAll()
    }
}
