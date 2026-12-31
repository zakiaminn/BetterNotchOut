// AppKit tells which app is in front.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge moves the windows.
import SystemBridge
// WindowsBelow knows the room windows are kept out of.
import WindowsBelow

/// What window snapping needs from the outside world.
struct WindowSnappingEnvironment {
    /// Other apps' windows.
    var windows: any WindowControlling
    /// The event tap.
    var tapCenter: EventTapCenter
    /// The screens, in global top-left points.
    var areas: @MainActor () -> [ScreenArea]
    /// The strip at the top of each screen that the closed island sits in.
    var strips: @MainActor () -> [TopStrip]
    /// The app in front.
    var frontApp: @MainActor () -> OtherApp?
    /// Shows where a window will land.
    var preview: @MainActor () -> any SnapPreviewing

    /// The real world.
    /// - Parameter settings: The island's settings, which decide its size.
    @MainActor static func live(settings: SettingsStore) -> WindowSnappingEnvironment {
        // Real windows, events and screens.
        WindowSnappingEnvironment(
            windows: WindowControlBridge.shared, tapCenter: .shared, areas: { ScreenMap.current() },
            strips: { TopStrip.current(settings: settings) },
            frontApp: { OtherApp.frontmost() }, preview: { SnapPreviewPanel() })
    }
}

/// Snaps windows to halves, quarters, thirds and the user's own zones: drag a window to the notch
/// and drop it on a tile, click a tile, or press ⌃⌥⌘ with ←, ↩ or → (WIN-01, WIN-02).
@MainActor
final class WindowSnappingFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "windowSnapping"
    /// Its place in Settings.
    static let group: FeatureGroup = .windows
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Window Snapping", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Drag a window to the notch, or press a shortcut, to snap it to a part of the screen.",
            bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "windowSnapping"
    /// ⌃⌥⌘←: the left half.
    static let leftShortcut = FeatureShortcut(id, "left", initial: ShortcutKeys(123, [.control, .option, .command]))
    /// ⌃⌥⌘↩: the full screen.
    static let fullShortcut = FeatureShortcut(id, "full", initial: ShortcutKeys(36, [.control, .option, .command]))
    /// ⌃⌥⌘→: the right half.
    static let rightShortcut = FeatureShortcut(id, "right", initial: ShortcutKeys(124, [.control, .option, .command]))

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: WindowSnappingEnvironment
    /// What the tab shows.
    let model: WindowSnappingModel
    /// Puts windows into zones.
    private let snapper: WindowSnapper
    /// Follows drags on the tap's thread.
    let watcher = DragWatcher()
    /// Shows where a window will land; made when first needed.
    private lazy var preview = environment.preview()
    /// Open while Accessibility is granted.
    private var gate: PermissionGate?
    /// The drag subscription, while dragging to the notch is on and allowed.
    private var dragToken: ResourceLedger.Token?
    /// Drag news, handled one after another so a release never overtakes the lookup before it.
    private(set) var dragWork: Task<Void, Never>?
    /// The last snap, so tests can wait for it.
    private(set) var snapWork: Task<Void, Never>?
    /// The window under the pointer when the drag began, with its frame and the pointer's place then.
    private var candidate: (window: ControlledWindow, pointer: CGPoint)?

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
    init(context: FeatureContext, environment: WindowSnappingEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
        // The tab's state.
        self.model = WindowSnappingModel(settings: context.settings)
        // The mover.
        self.snapper = WindowSnapper(windows: environment.windows)
    }

    /// Adds the tab, shortcuts and commands, and watches drags once Accessibility is granted.
    func start() async throws {
        // Clicking a tile.
        model.snap = { [weak self] zone in self?.snapFront(to: zone, closesIsland: true) }
        // The app in front now…
        model.front = environment.frontApp()
        // …and whenever that changes.
        context.resources.observe(
            NSWorkspace.didActivateApplicationNotification, in: NSWorkspace.shared.notificationCenter
        ) { [weak self] in self?.frontChanged() }
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Windows", bundle: .texts),
                systemImage: "rectangle.split.2x1", order: 64, preferredHeight: 168
            ) { [model] in WindowSnappingTabView(model: model) })
        // Keyboard snapping.
        for (shortcut, zoneID) in [
            (Self.leftShortcut, SnapZones.leftHalf), (Self.fullShortcut, SnapZones.full),
            (Self.rightShortcut, SnapZones.rightHalf),
        ] {
            // Each one snaps the front window.
            context.onShortcut(shortcut) { [weak self] in self?.snapFront(toZone: zoneID) }
        }
        // Every zone by name.
        context.addCommands { [weak self] in self?.commands() ?? [] }
        // Drags only while allowed and wanted.
        context.onSettingChange(WindowSnappingSettings.dragToNotch) { [weak self] _ in self?.updateDragWatching() }
        // Screens come and go.
        context.resources.observe(NSApplication.didChangeScreenParametersNotification) { [weak self] in
            // New notches.
            self?.updateHotZones()
        }
        // While granted.
        gate = context.whileGranted(
            [.accessibility],
            begin: { [weak self] in
                // The tab works.
                self?.model.isAllowed = true
                // The subscription follows the setting, so it's held apart from the gate's tokens.
                self?.updateDragWatching(allowed: true)
                // Nothing else to hold.
                return []
            },
            end: { [weak self] in
                // The tab explains what's missing.
                self?.model.isAllowed = false
                // No more drags.
                self?.updateDragWatching(allowed: false)
            })
        // Noted.
        context.logger.info("window snapping started")
    }

    /// Stops watching drags and removes everything.
    func stop() async {
        // No outline left behind.
        endDrag()
        // Let a snap in progress finish.
        await snapWork?.value
        // And a lookup.
        await dragWork?.value
        // Closed.
        gate = nil
        // Subscriptions, shortcuts, the tab and the commands.
        context.resources.releaseAll()
        // Gone.
        dragToken = nil
        // Noted.
        context.logger.info("window snapping stopped")
    }

    // MARK: Snapping the front window

    /// Snaps the front app's window.
    /// - Parameter zoneID: The zone's ID.
    func snapFront(toZone zoneID: String) {
        // The zone, even one without a tile.
        guard let zone = model.zones.first(where: { $0.id == zoneID }) else { return }
        // Snapped.
        snapFront(to: zone, closesIsland: false)
    }

    /// Snaps the front app's window.
    /// - Parameters:
    ///   - zone: Where.
    ///   - closesIsland: Whether to get out of the way afterwards.
    func snapFront(to zone: SnapZone, closesIsland: Bool) {
        // Without permission there's nothing to try.
        guard gate?.isOpen == true else {
            // Say what's missing.
            context.showPopup(
                IslandPopup(
                    systemImage: "lock.fill", title: String(localized: "Snapping needs Accessibility", bundle: .texts))
            )
            // Not snapped.
            return
        }
        // The app.
        guard let app = environment.frontApp() else { return report(.noWindow) }
        // Where the screens are now.
        let areas = environment.areas()
        // The gap.
        let gap = context.settings.value(WindowSnappingSettings.gap)
        // The room to keep free.
        let strips = stripsKeptFree()
        // Off the main thread, after a snap still running.
        let previous = snapWork
        // The snap.
        snapWork = Task { [weak self, snapper] in
            // One at a time.
            await previous?.value
            // Moved.
            let result = await snapper.snapFocused(
                of: app.processID, to: zone, areas: areas, gap: gap, strips: strips)
            // What happened.
            switch result {
            // Out of the way so the result shows.
            case .success: if closesIsland { self?.context.closeIsland() }
            // Say why not.
            case .failure(let problem): self?.report(problem)
            }
        }
    }

    /// The strips at the top that windows are kept out of; none while Keep Windows Below is off.
    private func stripsKeptFree() -> [TopStrip] {
        // Another feature's switch, asked each time.
        TopStrip.isKeptFree(in: context.settings) ? environment.strips() : []
    }

    /// Says why a window wasn't snapped.
    /// - Parameter problem: Why.
    private func report(_ problem: SnapProblem) {
        // The sentence.
        let title =
            switch problem {
            // Nothing there.
            case .noWindow: String(localized: "No window to snap", bundle: .texts)
            // Can't move.
            case .fullScreen: String(localized: "Full-screen windows can't be snapped", bundle: .texts)
            // Refused.
            case .refused: String(localized: "The app didn't let the window move", bundle: .texts)
            }
        // A short popup.
        context.showPopup(IslandPopup(systemImage: "macwindow", title: title, group: "windowSnapping"))
    }

    /// Every zone as a command, also those without a tile.
    private func commands() -> [IslandCommand] {
        // One each.
        model.zones.map { zone in
            // Named like its tile.
            IslandCommand(
                id: "windowSnapping.\(zone.id)",
                title: String(localized: "Snap Window: \(SnapZones.title(of: zone))", bundle: .texts),
                systemImage: "rectangle.split.2x1", keywords: ["tile", "move", "resize", "window"]
            ) { [weak self] in self?.snapFront(to: zone, closesIsland: false) }
        }
    }

    /// Remembers the app in front.
    private func frontChanged() {
        // Ours never counts: clicking in Settings shouldn't lose the target.
        if let app = environment.frontApp() { model.front = app }
    }

    // MARK: Dragging to the notch

    /// Watches drags only while allowed and turned on.
    /// - Parameter allowed: Whether Accessibility is granted; nil asks the gate.
    private func updateDragWatching(allowed: Bool? = nil) {
        // Both.
        let wanted = (allowed ?? gate?.isOpen ?? false) && context.settings.value(WindowSnappingSettings.dragToNotch)
        // Turned on.
        if wanted, dragToken == nil {
            // Where the notches are.
            updateHotZones()
            // Shared with the tap's thread.
            let watcher = watcher
            // Pointer events only; nothing is swallowed.
            dragToken = context.listen(to: .drags, center: environment.tapCenter) { [weak self] event in
                // Wake the main actor only when something matters.
                if watcher.record(event) { Task { @MainActor [weak self] in self?.collectNews() } }
                // Listen only.
                return .pass
            }
        } else if !wanted, let token = dragToken {
            // Unsubscribed.
            context.resources.release(token)
            // Gone.
            dragToken = nil
            // No drag in progress.
            endDrag()
        }
    }

    /// Tells the tap's thread where the notches are.
    private func updateHotZones() {
        // One area per screen.
        watcher.setHotZones(environment.areas().map(DragJudge.hotZone).filter { !$0.isNull })
    }

    /// Handles drag news in order. The news is taken only once the last piece is done, so moves
    /// that pile up behind a slow app collapse into the latest one.
    func collectNews() {
        // After what's still being handled.
        let previous = dragWork
        // One after another.
        dragWork = Task { [weak self] in
            // In order.
            await previous?.value
            // Everything so far.
            for item in self?.watcher.drain() ?? [] { await self?.handle(item) }
        }
    }

    /// Handles one piece of news.
    /// - Parameter news: What happened.
    private func handle(_ news: DragNews) async {
        // By kind.
        switch news {
        // The window under the pointer might be what's dragged.
        case .began(let point):
            // Looked up once per drag.
            candidate = await environment.windows.window(at: point).map { ($0, point) }
        // Near the notch, or over the tiles.
        case .moved(let point):
            // Already dragging over the tiles.
            if model.isDragging { return aim(at: point) }
            // Something to compare with.
            guard let candidate, !candidate.window.isFullScreen,
                let now = await environment.windows.frame(of: candidate.window.id)
            else { return }
            // How far the pointer went.
            let travel = CGSize(width: point.x - candidate.pointer.x, height: point.y - candidate.pointer.y)
            // Selecting text or dragging a file doesn't count.
            guard DragJudge.isMoving(from: candidate.window.frame, to: now, pointer: travel) else { return }
            // It's a window: show the tiles.
            model.isDragging = true
            // Follow the pointer everywhere until it's dropped.
            watcher.setEngaged(true)
            // The tab, without taking the keyboard.
            context.openTab(Self.tabID)
        // Dropped.
        case .ended(let point):
            // Over a tile?
            if model.isDragging { await drop(at: point) }
            // Over either way.
            endDrag()
        }
    }

    /// Highlights the tile under the pointer and outlines where the window would go.
    /// - Parameter point: The pointer.
    private func aim(at point: CGPoint) {
        // The tile.
        let zone = model.zone(at: point)
        // Unchanged.
        guard zone?.id != model.highlighted else { return }
        // Lit up.
        model.highlighted = zone?.id
        // Outlined on the pointer's screen.
        preview.show(
            zone.flatMap { zone in
                // The screen.
                ScreenMap.area(at: point, in: environment.areas()).map { area in
                    // The zone.
                    let place = SnapGeometry.frame(
                        of: zone, in: area.visibleFrame, gap: context.settings.value(WindowSnappingSettings.gap))
                    // Below the island, like the window.
                    return stripsKeptFree().settled(place, on: area)
                }
            })
    }

    /// Snaps the dragged window to the tile it was dropped on.
    /// - Parameter point: Where it was dropped.
    private func drop(at point: CGPoint) async {
        // The outline goes first.
        preview.show(nil)
        // The window, the tile and the screen.
        guard let window = candidate?.window, let zone = model.zone(at: point),
            let area = ScreenMap.area(at: point, in: environment.areas())
        else {
            // Dropped elsewhere: just get out of the way.
            return context.closeIsland()
        }
        // Snapped.
        let result = await snapper.snap(
            window, to: zone, on: area, gap: context.settings.value(WindowSnappingSettings.gap),
            strips: stripsKeptFree())
        // Out of the way.
        context.closeIsland()
        // Say why not.
        if case .failure(let problem) = result { report(problem) }
    }

    /// Forgets the drag.
    private func endDrag() {
        // No window.
        candidate = nil
        // Only moves near a notch again.
        watcher.setEngaged(false)
        // Nothing to hide unless a window was over the tiles.
        guard model.isDragging else { return }
        // Not dragging.
        model.isDragging = false
        // No tile lit.
        model.highlighted = nil
        // No outline.
        preview.show(nil)
    }
}
