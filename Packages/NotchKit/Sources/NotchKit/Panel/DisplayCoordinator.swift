// AppKit provides NSScreen and the screen-parameters notification.
import AppKit
// ColorSync provides CGDisplayCreateUUIDFromDisplayID, a display ID that survives restarts.
import ColorSync
// NotchUI provides the motion system and metrics.
import NotchUI
// Observation provides the @Observable macro.
import Observation

/// A connected display, as Settings lists it (CORE-03, LOOK-01).
public struct ConnectedDisplay: Identifiable, Equatable, Sendable {
    /// The display's stable key (its UUID), used in settings keys.
    public let id: String
    /// The name macOS gives it ("Built-in Retina Display", the monitor's model).
    public let name: String
    /// Whether it has a camera housing.
    public let hasNotch: Bool
}

/// The displays connected now, for Settings.
@MainActor
@Observable
public final class DisplayDirectory {
    /// Connected displays, main display first.
    public internal(set) var displays: [ConnectedDisplay] = []

    /// Creates an empty directory; the coordinator fills it.
    public init() {}
}

/// A display's stable identity across reconnections and restarts.
public enum DisplayIdentity {
    /// The display's UUID as text, or a fallback from its number when macOS has none.
    /// - Parameter displayID: The Core Graphics display ID.
    public static func key(for displayID: DisplayID) -> String {
        // macOS derives the UUID from the display's EDID, so it's stable for the same monitor.
        guard let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue(),
            let text = CFUUIDCreateString(nil, uuid) as String?
        else {
            // Fall back to the session-local number.
            return "id-\(displayID)"
        }
        // The UUID string.
        return text
    }
}

/// Keeps one island per chosen display and applies every Appearance and Behavior setting to them
/// (CORE-01…03, LOOK-01/02/06/10/12, BEH-*).
///
/// It recomputes notches when macOS reports a display change, rebuilds layouts when a setting,
/// the tabs or the status items change, and shows or hides islands as the visibility monitor
/// reports. It listens to notifications and change callbacks only; it holds no timers.
@MainActor
public final class DisplayCoordinator {
    /// The shared services.
    private let services: IslandServices
    /// Size constants.
    private let metrics: IslandMetrics
    /// Decides when islands step aside.
    private let visibility: VisibilityMonitor
    /// The menu-bar blackout and rounded corners (LOOK-12).
    private let notchHider = NotchHider()
    /// The connected displays, for Settings.
    public let directory: DisplayDirectory
    /// One panel controller per display that shows the island.
    private var panels: [DisplayID: NotchPanelController] = [:]
    /// The screen-change observer, present between start and stop.
    private var screenObserver: NSObjectProtocol?
    /// Follows every setting.
    private var settingsSubscription: ChangeSubscription?
    /// Follows tabs being added and removed.
    private var tabsSubscription: ChangeSubscription?
    /// Follows status items.
    private var statusWatcher: ObservationWatcher?
    /// Measures status items.
    private let statusRuler = StatusWingRuler()
    /// Follows the live activities' sizes.
    private var activityWatcher: ObservationWatcher?
    /// Follows the lock screen and the screen saver (LOCK-01).
    private var lockSubscription: ChangeSubscription?
    /// Puts the islands back a moment after unlocking, so their last animation is seen.
    private let lockAlarm = DeadlineAlarm()
    /// How long the islands stay above the lock screen after unlocking.
    static let unlockLinger: Duration = .milliseconds(1700)
    /// Whether the islands are above the lock screen.
    private(set) var areRaised = false
    /// Whether the user hid every island (BEH-06).
    public private(set) var isUserHidden = false
    /// The visibility settings last applied, so unrelated changes don't re-check the window server.
    private var visibilitySnapshot: [String] = []

    /// Creates the coordinator.
    /// - Parameters:
    ///   - services: The shared services.
    ///   - directory: Where connected displays are listed for Settings.
    ///   - metrics: Size constants.
    public init(
        services: IslandServices, directory: DisplayDirectory = DisplayDirectory(), metrics: IslandMetrics = .standard
    ) {
        // Store the services.
        self.services = services
        // Store the directory.
        self.directory = directory
        // Store the metrics.
        self.metrics = metrics
        // The visibility monitor reads the same settings.
        self.visibility = VisibilityMonitor(settings: services.settings)
    }

    /// Every live island, in display order.
    public var islands: [IslandController] {
        // Sort by display ID for a stable order.
        panels.keys.sorted().compactMap { panels[$0]?.island }
    }

    /// Creates islands for the current displays and starts following changes.
    public func start() {
        // Already started.
        guard screenObserver == nil else { return }
        // Display changes arrive as one app notification.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Delivered on the main queue.
            MainActor.assumeIsolated {
                // Recompute everything.
                self?.rebuild()
            }
        }
        // Any setting can change the look, size or visibility.
        settingsSubscription = services.settings.onAnyChange { [weak self] in
            // Apply them all.
            self?.settingsChanged()
        }
        // Tabs change the panel size in dynamic mode and the bar's contents.
        tabsSubscription = services.tabs.onChange { [weak self] in
            // Re-lay out.
            self?.refreshLayouts(animated: true)
        }
        // Status items add wings to the closed island.
        statusWatcher = followStatus { [weak self] in
            // Re-lay out.
            self?.refreshLayouts(animated: true)
        }
        // Live activities change the wings and the hover view (CORE-09).
        activityWatcher = ObservationWatcher { [services] in
            // Watch only what the size depends on.
            _ = services.activities.layoutKey
        } onChange: { [weak self] in
            // Re-lay out.
            self?.refreshLayouts(animated: true)
        }
        // Features' popups go where the user wants them.
        services.activities.popupHandler = { [weak self] popup in
            // The display with the pointer, or every display.
            self?.showPopup(popup)
        }
        // And away again when their feature is done with them.
        services.activities.dismissPopupHandler = { [weak self] id in
            // Wherever it's up or waiting.
            for island in self?.islands ?? [] { island.dismissPopup(id: id) }
        }
        // Features ask for their tab (copy twice to open, files dragged onto the island).
        services.activities.openTabHandler = { [weak self] tabID in
            // The island under the pointer, without closing it if it's already there.
            self?.islandUnderPointer()?.showTab(tabID)
        }
        // And to close it again (after a paste).
        services.activities.typingHandler = { [weak self] in
            // The panel under the pointer takes the keyboard.
            self?.giveTypingToIslandUnderPointer()
        }
        services.activities.closeIslandHandler = { [weak self] in
            // The island under the pointer.
            self?.islandUnderPointer()?.send(.close)
        }
        // The lock screen and the screen saver cover the islands, unless a feature wants them there.
        lockSubscription = services.screenLock.follow { [weak self] _ in
            // Up or down.
            self?.updateLock()
        }
        // So does a feature that changes its mind.
        services.screenLock.onIslandRequest = { [weak self] in
            // Up or down.
            self?.updateLock()
        }
        // The visibility monitor reports through one callback.
        visibility.onChange = { [weak self] in
            // Show or hide islands.
            self?.refreshVisibility()
        }
        // Apply the motion settings.
        applyMotionSettings()
        // Apply the activity settings.
        applyActivitySettings()
        // Build the islands for the displays connected now.
        rebuild()
        // Start the visibility rules the settings ask for.
        reconfigureVisibilityIfNeeded()
    }

    /// Removes every island and stops following changes.
    public func stop() {
        // Remove the screen observer.
        if let screenObserver {
            // Stop listening.
            NotificationCenter.default.removeObserver(screenObserver)
        }
        // Forget it.
        screenObserver = nil
        // Stop following settings.
        settingsSubscription?.cancel()
        // Stop following tabs.
        tabsSubscription?.cancel()
        // Stop following status items.
        statusWatcher?.cancel()
        // Stop following activities.
        activityWatcher?.cancel()
        // Stop following the lock screen.
        lockSubscription?.cancel()
        // Nor feature requests.
        services.screenLock.onIslandRequest = nil
        // Nothing to put back later.
        lockAlarm.cancel()
        // Features' popups have nowhere to go now.
        services.activities.popupHandler = nil
        // Nor their dismissals.
        services.activities.dismissPopupHandler = nil
        // Nor their tab requests.
        services.activities.openTabHandler = nil
        // Nor their typing requests.
        services.activities.typingHandler = nil
        // Nor their close requests.
        services.activities.closeIslandHandler = nil
        // Stop the visibility rules.
        visibility.stop()
        // Remove the notch blackout.
        notchHider.update(screens: [], hideNotch: false, roundCorners: false, radius: 0)
        // Tear down each panel.
        for panel in panels.values {
            // Close its window and stop its island.
            panel.tearDown()
        }
        // Forget them all.
        panels.removeAll()
        // No island shows a level or a card now.
        services.activities.islandReach.update([])
    }

    // MARK: Actions

    #if DEBUG
        /// The display debug commands act on instead of the one under the pointer, so a check can run on
        /// one display while someone uses the other.
        public var debugDisplay: DisplayID?
    #endif

    /// The island on the display under the pointer, or on the main display, or any island.
    public func islandUnderPointer() -> IslandController? {
        #if DEBUG
            // The display a check asked for, while it shows an island.
            if let debugDisplay, let island = panels[debugDisplay]?.island { return island }
        #endif
        // Where the pointer is, in screen coordinates.
        let pointer = NSEvent.mouseLocation
        // The screen containing it, or the main screen as a fallback.
        let screen = NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main
        // Its island.
        return island(for: screen)
    }

    /// The island a popup goes to while the pointer is on a screen.
    /// - Parameter screen: The screen.
    private func island(for screen: NSScreen?) -> IslandController? {
        // By the display's number.
        Self.island(on: screen?.displayID, of: islands)
    }

    /// The island a popup goes to while the pointer is on a display.
    /// - Parameters:
    ///   - displayID: The display, if it has a number.
    ///   - islands: Every island, in display order.
    private static func island(on displayID: DisplayID?, of islands: [IslandController]) -> IslandController? {
        // That display's island, or any island if that display doesn't show one.
        islands.first { $0.displayID == displayID } ?? islands.first
    }

    /// Gives the island under the pointer the keyboard, if it's open, so a tab that is a text field
    /// is ready to type in.
    func giveTypingToIslandUnderPointer() {
        // The island.
        guard let island = islandUnderPointer() else { return }
        // Its panel decides.
        panels.values.first { $0.island === island }?.takeKeyFocus()
    }

    /// Opens or closes the island under the pointer (the ⌃⌥N shortcut and the menu item).
    public func toggleIslandUnderPointer() {
        // Toggle it.
        islandUnderPointer()?.send(.toggle)
    }

    /// Opens the island under the pointer on a tab, or closes it if it's showing that tab.
    /// - Parameter tabID: The tab (per-tab shortcuts, CORE-07).
    public func openTab(_ tabID: String) {
        // Open it there.
        islandUnderPointer()?.openTab(tabID)
    }

    /// Hides every island, or shows them again (BEH-06).
    public func toggleHidden() {
        // Flip.
        isUserHidden.toggle()
        // Log it.
        Log.island.info("user hid islands: \(self.isUserHidden)")
        // Apply.
        refreshVisibility()
    }

    /// Shows a popup on the display with the pointer, or on every display (CORE-03).
    /// - Parameter popup: What to show.
    public func showPopup(_ popup: IslandPopup) {
        // Follow the setting.
        if services.settings[DisplaySettings.popupsFollowPointer] {
            // Only the display with the pointer.
            islandUnderPointer()?.showPopup(popup)
        } else {
            // Every display.
            for island in islands {
                // Show it there.
                island.showPopup(popup)
            }
        }
    }

    // MARK: Building

    /// Re-reads every display and adds, updates or removes islands to match.
    /// - Parameter animated: Whether open islands animate into new sizes (settings changes do;
    ///   display changes don't).
    private func rebuild(animated: Bool = false) {
        // Displays seen this pass.
        var connected = Set<DisplayID>()
        // Displays listed for Settings.
        var listed: [ConnectedDisplay] = []
        // Walk every screen macOS reports.
        for screen in NSScreen.screens {
            // Screens without an ID can't be tracked.
            guard let displayID = screen.displayID else { continue }
            // Its stable key.
            let key = DisplayIdentity.key(for: displayID)
            // Where its notch is now.
            let geometry = NotchGeometry.resolve(
                for: screen, metrics: metrics, ignoreHardwareNotch: services.settings[DebugSettings.simulateNoNotch])
            // List it for Settings.
            listed.append(ConnectedDisplay(id: key, name: screen.localizedName, hasNotch: geometry.hasHardwareNotch))
            // The user may have turned the island off on this display.
            guard services.settings[DisplaySettings.enabled(forDisplay: key)] else { continue }
            // Mark it as showing an island.
            connected.insert(displayID)
            // Update an existing island, or create a new one.
            if let existing = panels[displayID] {
                // Give the island its new layout.
                existing.island.applyLayout(
                    layout(geometry: geometry, displayKey: key, island: existing.island), animated: animated)
                // Above the lock screen it's worth a look whether the window still is where it belongs.
                if areRaised { existing.setRaised(true) }
            } else {
                // A new island for a new display.
                let island = IslandController(
                    displayID: displayID, layout: layout(geometry: geometry, displayKey: key, island: nil),
                    settings: services.settings, motion: services.motion, scheduler: TaskIslandScheduler(),
                    input: SystemIslandInputMonitor())
                // Its window.
                let panel = NotchPanelController(island: island, services: services)
                // Wire the island to the services it asks for.
                connect(island, geometry: geometry, displayKey: key)
                // Track it.
                panels[displayID] = panel
                // A display that arrives while the Mac is locked shows its island there too.
                if areRaised { panel.setRaised(true) }
                // Log the geometry (no user data).
                Log.displays.info(
                    "island on display \(displayID): notch \(String(describing: geometry.notchRect), privacy: .public), hardware \(geometry.hasHardwareNotch)"
                )
            }
        }
        // Remove islands whose display went away or was turned off.
        for displayID in panels.keys where !connected.contains(displayID) {
            // Close its window and stop its island.
            panels[displayID]?.tearDown()
            // Forget it.
            panels[displayID] = nil
            // Log it.
            Log.displays.info("display \(displayID) has no island now")
        }
        // Main display first in Settings.
        let mainKey = NSScreen.main?.displayID.map(DisplayIdentity.key(for:))
        // Sort: main first, then by name.
        let sorted = listed.sorted { ($0.id == mainKey ? 0 : 1, $0.name) < ($1.id == mainKey ? 0 : 1, $1.name) }
        // Publish only real changes.
        if directory.displays != sorted { directory.displays = sorted }
        // The menu-bar blackout follows the displays (LOOK-12).
        updateNotchHider()
        // Show or hide every island.
        refreshVisibility()
    }

    /// Follows what the wings show: a longer number needs a wider wing. A layout that comes out the same changes
    /// nothing, so most new numbers don't move the island.
    /// - Parameter onChange: Runs after a change.
    func followStatus(onChange: @escaping @MainActor () -> Void) -> ObservationWatcher {
        // Until it's cancelled.
        ObservationWatcher { [services] in
            // The items on both sides, with their numbers.
            _ = services.status.shownItems
        } onChange: {
            // Something else shows now.
            onChange()
        }
    }

    /// Gives a new island the callbacks it uses to ask for layouts and tabs.
    /// - Parameters:
    ///   - island: The new island.
    ///   - geometry: Its display's geometry (refreshed from the screen on each layout).
    ///   - displayKey: Its display's stable key.
    func connect(_ island: IslandController, geometry: NotchGeometry, displayKey: String) {
        // The services, captured without self.
        let services = services
        // Recompute this island's layout on request (tab switch, corner drag).
        island.onNeedsLayout = { [weak self, weak island] animated in
            // Both must still exist.
            guard let self, let island else { return }
            // Recompute from the current layout's geometry.
            island.applyLayout(
                self.layout(geometry: island.layout.geometry, displayKey: displayKey, island: island),
                animated: animated)
        }
        // The tab to open on (CORE-06).
        island.tabOnOpen = { [weak island] in
            // Resolve against the current tabs.
            Self.tabOnOpen(services: services, current: island?.selectedTabID)
        }
        // Keyboard and swipe navigation order (CORE-07).
        island.navigableTabIDs = { [weak island] in
            // The same tabs the bar shows for this island's width.
            island.map { services.arrangement(for: $0.layout).navigableIDs } ?? []
        }
        // Sideways swipes over the closed island go to the top activity (next or previous track).
        // ⌘K goes to the palette while it's on.
        island.onPaletteKey = { services.activities.paletteKeyHandler }
        // A terminal has all keys while it's used.
        island.tabTakesAllKeys = { services.tabs.tab(id: $0)?.takesAllKeys ?? false }
        // Swipes over the closed island go to the top activity.
        island.onClosedSwipe = { swipe in
            // Hand it over.
            services.activities.handleSwipe(swipe)
        }
        // An activity's hover view stays up instead of opening the panel (CORE-09, MUS-02).
        island.holdsPeek = {
            // Only while the layout has room for it.
            services.activityHoldsPeek
        }
        // A call's buttons take the clicks on the closed island.
        island.closedTakesClicks = {
            // Only the activity on top.
            services.activities.arrangement.primary?.takesClicks == true
        }
        // Remember the last tab used.
        island.onTabSelected = { tabID in
            // Persist it, unless it's the All Tools grid.
            if tabID != TabArrangement.allToolsID { services.settings[TabSettings.lastUsedTab] = tabID }
        }
    }

    /// The tab an island opens on (CORE-06): the current activity's, the default, or the last used.
    /// - Parameters:
    ///   - services: The shared services.
    ///   - current: The island's current tab.
    static func tabOnOpen(services: IslandServices, current: String?) -> String? {
        // Shorthand.
        let settings = services.settings
        // Tabs still in the island.
        let available = Set(services.arrangement().ordered.map(\.id))
        // An activity going on wins, when the user wants that.
        if settings[TabSettings.openOnActivity], let activity = services.tabs.activityTabID,
            available.contains(activity)
        {
            // Jump there.
            return activity
        }
        // A chosen default tab next.
        let chosen = settings[TabSettings.defaultTab]
        // Only if it still exists.
        if !chosen.isEmpty, available.contains(chosen) { return chosen }
        // Otherwise the last used (this island's own, or the remembered one after a restart).
        if let current, available.contains(current) || current == TabArrangement.allToolsID { return current }
        // The remembered one.
        let last = settings[TabSettings.lastUsedTab]
        // Only if it still exists; nil lets the panel pick its first tab.
        return available.contains(last) ? last : nil
    }

    /// The layout for an island from its display's geometry and the current settings.
    /// - Parameters:
    ///   - geometry: The display's notch geometry.
    ///   - displayKey: The display's stable key.
    ///   - island: The island, for its selected tab and any corner drag in progress.
    func layout(geometry: NotchGeometry, displayKey: String, island: IslandController?) -> IslandLayout {
        // Shorthand.
        let settings = services.settings
        // The minimal layout's scale (1 when off).
        let scale = services.minimalScale
        // The closed island's shape and size.
        let resting = IslandLayout.resting(
            geometry: geometry, displayKey: displayKey, settings: settings, metrics: metrics)
        // The panel size from the settings, scaled for the minimal layout.
        var width = Self.clamp(settings[AppearanceSettings.panelWidth], AppearanceSettings.panelWidthRange) * scale
        // The content height in fixed mode.
        var height = Self.clamp(settings[AppearanceSettings.panelHeight], AppearanceSettings.panelHeightRange) * scale
        // The tab whose size applies.
        let tabID = island?.selectedTabID ?? services.arrangement().bar.first?.id
        // Dynamic mode uses the tab's own height, up to the maximum.
        if settings[AppearanceSettings.panelHeightMode] == .dynamic, let tabID,
            let preferred = services.tabs.tab(id: tabID)?.preferredHeight
        {
            // The cap.
            let cap = Self.clamp(settings[AppearanceSettings.panelMaxHeight], AppearanceSettings.panelHeightRange)
            // The tab's height, capped and scaled.
            height = min(preferred, cap) * scale
        }
        // A size dragged out for this tab wins (CORE-07).
        if let tabID {
            // Its width, if set.
            let tabWidth = settings[TabSettings.width(forTab: tabID)]
            // Use it.
            if tabWidth > 0 { width = tabWidth }
            // Its height, if set.
            let tabHeight = settings[TabSettings.height(forTab: tabID)]
            // Use it.
            if tabHeight > 0 { height = tabHeight }
        }
        // A drag in progress wins over everything.
        if let override = island?.resizeOverride {
            // The dragged width.
            width = override.width
            // The dragged height.
            height = override.height
        }
        // The extra tab bar row, by placement.
        let rowHeight: CGFloat =
            switch settings[TabSettings.placement] {
            // In the notch row: no extra row.
            case .besideNotch: 0
            // A row under the notch row.
            case .header: (30 * scale).rounded()
            // A row along the bottom.
            case .dock: (34 * scale).rounded()
            }
        // Status wings only when something is posted (CORE-10).
        let statusWing = statusWingWidth(beside: resting)
        // What the live activities need (CORE-09).
        let activities = services.activities.layoutKey
        // Wide enough for the widest of the two.
        let wing = max(statusWing, (activities.wingWidth * scale).rounded())
        // The hover view's size, only when hovering shows it.
        let expanded = settings[ActivitySettings.hoverShowsDetails] ? activities.expandedSize : nil
        // Put it together.
        return IslandLayout(
            geometry: geometry, metrics: metrics, style: resting.style, closedScale: resting.closedScale,
            closedExtraHeight: resting.closedExtraHeight, openWidth: width, openContentHeight: height,
            tabBarRowHeight: rowHeight,
            statusWingWidth: wing,
            expandedPeek: expanded.map {
                CGSize(width: ($0.width * scale).rounded(), height: ($0.height * scale).rounded())
            },
            activityBelowHeight: (activities.belowHeight * scale).rounded())
    }

    /// The width the status items need on each side of the closed island (CORE-10): the usual one, or more for a
    /// long number, large text, or an island whose wings start behind the camera housing.
    /// - Parameter resting: The closed island without wings.
    private func statusWingWidth(beside resting: IslandLayout) -> CGFloat {
        // What's shown.
        let items = services.status.shownItems
        // Nothing: no wings.
        guard !items.isEmpty else { return 0 }
        // Smaller in the minimal layout.
        let usual = metrics.statusWingWidth * services.minimalScale
        // An activity takes the wings and has a width of its own; the items aren't drawn then.
        guard services.activities.arrangement.primary == nil else { return usual }
        // The widest item with space on both sides, and what the housing hides.
        let needed =
            statusRuler.width(of: items, theme: services.theme)
            + 2 * metrics.statusWingPadding * services.minimalScale + resting.coveredWingWidth
        // Never less than usual, so a symbol and a small number look the same.
        return max(usual, needed)
    }

    /// Recomputes every island's layout.
    /// - Parameter animated: Whether to animate open islands into their new size.
    private func refreshLayouts(animated: Bool) {
        // Each island in turn.
        for island in islands {
            // Ask the island's own hook, which knows its display key.
            island.onNeedsLayout?(animated)
        }
    }

    /// Applies hide reasons and window options to every island.
    private func refreshVisibility() {
        // Every display's frame, to place the menu bar.
        let screens = NSScreen.screens.map(\.frame)
        // Shorthand.
        let settings = services.settings
        // Each island.
        for (displayID, panel) in panels {
            // The island.
            let island = panel.island
            // The rules' reasons.
            var reasons = visibility.reasons(
                for: displayID, screenFrame: island.layout.geometry.screenFrame,
                closedFrame: island.layout.windowFrame(for: .closed), screens: screens)
            // Above the lock screen there are no other apps and no menus.
            if areRaised { reasons.subtract([.fullScreen, .hiddenApp, .menusOverlap]) }
            // Plus the user's own hide.
            if isUserHidden { reasons.insert(.userHidden) }
            // One feature runs alone, without the island (FACE-03).
            if OnlyFeature.id(in: settings) != nil { reasons.insert(.onlyFeature) }
            // Apply.
            island.setHideReasons(reasons)
            // Capture privacy and Mission Control behavior.
            panel.applyWindowOptions(
                capturePrivacy: settings[BehaviorSettings.capturePrivacy],
                hideInMissionControl: settings[BehaviorSettings.hideInMissionControl])
        }
        // Volume and brightness keys go to macOS where no island would show the level, and so does news where no
        // island would show its card.
        updateReach()
    }

    /// Notes for every display what would be seen while the pointer is on it.
    private func updateReach() {
        // Events measure from the top left of the main display.
        let height = ScreenMap.primaryHeight
        // AppKit lists the main display first.
        let screens = NSScreen.screens.map { screen in
            // Its number and its area.
            (id: screen.displayID, frame: ScreenMap.flip(screen.frame, primaryHeight: height))
        }
        // As the islands are now.
        services.activities.islandReach.update(
            Self.reach(
                of: screens, islands: islands, followsPointer: services.settings[DisplaySettings.popupsFollowPointer]))
    }

    /// What would be seen while the pointer is on each display. It follows the same rules as `showPopup`, so both
    /// always agree.
    /// - Parameters:
    ///   - screens: Every display's number and area, main one first.
    ///   - islands: Every island, in display order.
    ///   - followsPointer: Whether popups go to the display with the pointer, or to all of them.
    static func reach(
        of screens: [(id: DisplayID?, frame: CGRect)], islands: [IslandController], followsPointer: Bool
    ) -> [IslandReach.Display] {
        // Each display.
        screens.map { screen in
            // Where a popup would go: to one island, or to all of them.
            let targets = followsPointer ? [island(on: screen.id, of: islands)].compactMap { $0 } : islands
            // This display's answers. With popups everywhere, one island that shows a level is enough.
            return IslandReach.Display(
                frame: screen.frame, showsLevels: targets.contains(where: \.showsLevels),
                cardIslands: Set(targets.filter(\.showsCards).map(\.displayID)))
        }
    }

    // MARK: Lock screen

    /// Shows the islands above the lock screen or puts them back, as things stand now.
    private func updateLock() {
        // The state.
        let lock = services.screenLock
        // Covered, and a feature wants them there.
        if lock.isCovered && lock.wantsIsland {
            // No plans to put them back.
            lockAlarm.cancel()
            // Up.
            return setRaised(true)
        }
        // They're where they belong.
        guard areRaised else { return }
        // Nobody wants them there any more.
        guard lock.wantsIsland else {
            // No plans.
            lockAlarm.cancel()
            // Down at once.
            return setRaised(false)
        }
        // Unlocked: after the last animation.
        lockAlarm.arm(at: .now + Self.unlockLinger) { [weak self] in
            // Down.
            self?.setRaised(false)
        }
    }

    /// Moves every island up or down. Their windows go up a moment after a lock (`LockLift`); what's private is put
    /// away at once.
    /// - Parameter raised: Whether they go above the lock screen.
    private func setRaised(_ raised: Bool) {
        // Kept.
        areRaised = raised
        // Only what's made for the lock screen is shown there.
        if services.activities.isLocked != raised { services.activities.isLocked = raised }
        // Nor the icons beside the notch.
        if services.status.isLocked != raised { services.status.isLocked = raised }
        // The new size at once: an animation would show the old one above the lock screen.
        refreshLayouts(animated: false)
        // Each window.
        for panel in panels.values { panel.setRaised(raised) }
        // Full-screen apps and menus matter again, or don't.
        refreshVisibility()
    }

    // MARK: Settings

    /// Applies a settings change everywhere.
    private func settingsChanged() {
        // Motion presets, speed, Reduce Motion and haptics.
        applyMotionSettings()
        // Split island.
        applyActivitySettings()
        // Displays turned on or off, shapes and sizes, animating open panels.
        rebuild(animated: true)
        // New visibility rules, only when they changed.
        reconfigureVisibilityIfNeeded()
    }

    /// Re-arms the visibility monitor when one of its settings changed.
    private func reconfigureVisibilityIfNeeded() {
        // Shorthand.
        let settings = services.settings
        // Everything the monitor's observers depend on, as text.
        let snapshot =
            settings[BehaviorSettings.hiddenApps] + [
                String(settings[BehaviorSettings.hideWhenMenusOverlap]), settings[BehaviorSettings.fullScreen].rawValue,
                settings[BehaviorSettings.capturePrivacy].rawValue,
            ]
        // Unchanged: nothing to do.
        guard snapshot != visibilitySnapshot else { return }
        // Remember it.
        visibilitySnapshot = snapshot
        // Re-arm.
        visibility.reconfigure()
    }

    /// Copies the motion settings into the shared motion system (LOOK-09).
    private func applyMotionSettings() {
        // Shorthand.
        let settings = services.settings
        // The motion system.
        let motion = services.motion
        // The style preset.
        if motion.style != settings[AppearanceSettings.motionStyle] {
            motion.style = settings[AppearanceSettings.motionStyle]
        }
        // The speed, clamped.
        let speed = Self.clamp(settings[AppearanceSettings.motionSpeed], MotionSystem.speedRange)
        // Only on change.
        if motion.speedMultiplier != speed { motion.speedMultiplier = speed }
        // The app's own Reduce Motion.
        if motion.appReduceMotion != settings[AppearanceSettings.reduceMotion] {
            // Store it.
            motion.appReduceMotion = settings[AppearanceSettings.reduceMotion]
        }
        // Haptics.
        if motion.hapticsEnabled != settings[AppearanceSettings.haptics] {
            // Store it.
            motion.hapticsEnabled = settings[AppearanceSettings.haptics]
        }
    }

    /// Copies the activity settings into the shared activity center (CORE-09).
    private func applyActivitySettings() {
        // The split-island switch.
        let split = services.settings[ActivitySettings.splitIsland]
        // Only on change, so the island doesn't redraw for nothing.
        if services.activities.allowsSplit != split { services.activities.allowsSplit = split }
    }

    /// Applies the hide-the-notch settings to the current displays (LOOK-12).
    private func updateNotchHider() {
        // Shorthand.
        let settings = services.settings
        // Every display, with whether it has a notch.
        let screens = NSScreen.screens.map { screen in
            // The screen and whether it has a camera housing.
            (screen: screen, hasNotch: screen.safeAreaInsets.top > 0)
        }
        // Apply.
        notchHider.update(
            screens: screens, hideNotch: settings[AppearanceSettings.hideNotch],
            roundCorners: settings[AppearanceSettings.roundScreenCorners],
            radius: Self.clamp(
                settings[AppearanceSettings.screenCornerRadius], AppearanceSettings.screenCornerRadiusRange))
    }

    /// Clamps a value into a range.
    /// - Parameters:
    ///   - value: The value.
    ///   - range: The allowed range.
    static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> CGFloat {
        // Bound both ends.
        CGFloat(min(max(value, range.lowerBound), range.upperBound))
    }
}
