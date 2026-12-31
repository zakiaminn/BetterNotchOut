// AppKit announces apps being launched.
import AppKit
// NotchKit provides the Feature protocol and context.
import NotchKit
// SystemBridge moves the windows.
import SystemBridge

/// The settings for moving windows with modifiers (WIN-03).
enum WindowGrabSettings {
    /// The modifiers, as a `GrabModifiers` raw value.
    static let modifiers = SettingKey<String>("windowGrab.modifiers", default: GrabModifiers.controlOption.rawValue)
    /// Whether the right button resizes.
    static let resizes = SettingKey<Bool>("windowGrab.resizes", default: true)
    /// Whether holding the modifiers is enough to move a window.
    static let movesWithoutClick = SettingKey<Bool>("windowGrab.movesWithoutClick", default: false)
    /// Whether a grabbed window comes to the front.
    static let raises = SettingKey<Bool>("windowGrab.raises", default: true)
    /// Bundle IDs of apps that keep their own modifier-clicks.
    static let ignoredApps = SettingKey<[String]>("windowGrab.ignoredApps", default: [])
}

/// The modifier combinations on offer.
enum GrabModifiers: String, CaseIterable {
    /// ⌃⌥.
    case controlOption
    /// ⌃⌘.
    case controlCommand
    /// ⌥⌘.
    case optionCommand
    /// ⌥⇧.
    case optionShift

    /// The flags an event carries while they're held.
    var flags: CGEventFlags {
        // One by one.
        switch self {
        // ⌃⌥.
        case .controlOption: [.maskControl, .maskAlternate]
        // ⌃⌘.
        case .controlCommand: [.maskControl, .maskCommand]
        // ⌥⌘.
        case .optionCommand: [.maskAlternate, .maskCommand]
        // ⌥⇧.
        case .optionShift: [.maskAlternate, .maskShift]
        }
    }

    /// The symbols, as menus show them.
    var symbols: String {
        // The same everywhere, so not localized.
        switch self {
        // ⌃⌥.
        case .controlOption: "⌃⌥"
        // ⌃⌘.
        case .controlCommand: "⌃⌘"
        // ⌥⌘.
        case .optionCommand: "⌥⌘"
        // ⌥⇧.
        case .optionShift: "⌥⇧"
        }
    }
}

/// What moving windows needs from the outside world.
struct WindowGrabEnvironment {
    /// Other apps' windows.
    var windows: any WindowControlling
    /// The event tap.
    var tapCenter: EventTapCenter
    /// The running apps, to find the ignored ones' processes.
    var apps: @MainActor () -> [OtherApp]
    /// How long the modifiers are held before pointer moves are watched, so shortcuts using the
    /// same modifiers cost nothing.
    var holdDelay: Duration

    /// The real world.
    @MainActor static var live: WindowGrabEnvironment {
        // Real windows and events.
        WindowGrabEnvironment(
            windows: WindowControlBridge.shared, tapCenter: .shared, apps: { OtherApp.regular() },
            holdDelay: .milliseconds(120))
    }
}

/// Moves a window by dragging anywhere in it with modifiers held, and resizes it from the nearest
/// corner with the right button (WIN-03).
@MainActor
final class WindowGrabFeature: Feature {
    /// The feature's identifier.
    static let id: FeatureID = "windowGrab"
    /// Its place in Settings.
    static let group: FeatureGroup = .windows
    /// The name in Settings.
    static var displayName: String {
        // Localized.
        String(localized: "Move Windows Anywhere", bundle: .texts)
    }
    /// The one-line description.
    static var summary: String {
        // Localized.
        String(
            localized: "Hold ⌃⌥ and drag anywhere in a window to move it, or right-drag to resize it.", bundle: .texts)
    }

    /// The feature's context.
    private let context: FeatureContext
    /// The outside world.
    private let environment: WindowGrabEnvironment
    /// Decides on the tap's thread.
    let watcher = GrabWatcher()
    /// Open while Accessibility is granted.
    private var gate: PermissionGate?
    /// The click and drag subscription, while allowed.
    private var tapToken: ResourceLedger.Token?
    /// The pointer subscription, while the modifiers are held.
    private var moveToken: ResourceLedger.Token?
    /// Waits before subscribing to the pointer.
    private var holdTask: Task<Void, Never>?
    /// News, handled one piece after another.
    private(set) var work: Task<Void, Never>?
    /// The grabbed window and its arithmetic.
    private var grab: (window: ControlledWindow, geometry: GrabGeometry)?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's context.
    convenience init(context: FeatureContext) {
        // Real windows.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's context.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: WindowGrabEnvironment) {
        // Kept.
        self.context = context
        // The world.
        self.environment = environment
    }

    /// Filters clicks with modifiers once Accessibility is granted.
    func start() async throws {
        // The current rules.
        updateRules()
        // The modifiers.
        context.onSettingChange(WindowGrabSettings.modifiers) { [weak self] _ in self?.updateRules() }
        // Resizing.
        context.onSettingChange(WindowGrabSettings.resizes) { [weak self] _ in self?.updateRules() }
        // Ignored apps.
        context.onSettingChange(WindowGrabSettings.ignoredApps) { [weak self] _ in self?.updateRules() }
        // Moving without a click also needs modifier changes.
        context.onSettingChange(WindowGrabSettings.movesWithoutClick) { [weak self] _ in
            // New rules.
            self?.updateRules()
            // A different subscription.
            self?.subscribe()
        }
        // An ignored app's process changes when it's reopened.
        context.resources.observe(
            NSWorkspace.didLaunchApplicationNotification, in: NSWorkspace.shared.notificationCenter
        ) { [weak self] in self?.updateRules() }
        // While granted.
        gate = context.whileGranted(
            [.accessibility],
            begin: { [weak self] in
                // Start filtering.
                self?.subscribe(allowed: true)
                // The subscription follows a setting, so it's held apart from the gate's tokens.
                return []
            }, end: { [weak self] in self?.subscribe(allowed: false) })
        // Noted.
        context.logger.info("window grabbing started")
    }

    /// Stops filtering and lets go.
    func stop() async {
        // No more events.
        subscribe(allowed: false)
        // Let a move in progress finish.
        await work?.value
        // Closed.
        gate = nil
        // Everything else.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("window grabbing stopped")
    }

    /// Hands the settings to the tap's thread.
    private func updateRules() {
        // The store.
        let settings = context.settings
        // The apps to leave alone.
        let ignored = Set(settings.value(WindowGrabSettings.ignoredApps))
        // Put together.
        watcher.setRules(
            GrabRules(
                modifiers: (GrabModifiers(rawValue: settings.value(WindowGrabSettings.modifiers)) ?? .controlOption)
                    .flags,
                resizes: settings.value(WindowGrabSettings.resizes),
                movesWithoutClick: settings.value(WindowGrabSettings.movesWithoutClick),
                ignored: ignored.isEmpty
                    ? []
                    : Set(
                        environment.apps().filter { $0.bundleID.map(ignored.contains) == true }.map(\.processID))))
    }

    /// Subscribes to clicks and drags, or stops.
    /// - Parameter allowed: Whether Accessibility is granted; nil asks the gate.
    private func subscribe(allowed: Bool? = nil) {
        // Away with the old subscription.
        if let tapToken { context.resources.release(tapToken) }
        // Gone.
        tapToken = nil
        // Not watching the pointer either.
        stopFollowing()
        // Nothing grabbed.
        watcher.reset()
        // Nothing to move.
        grab = nil
        // Not allowed.
        guard allowed ?? gate?.isOpen ?? false else { return }
        // Modifier changes only when they're enough to move a window.
        let mask =
            context.settings.value(WindowGrabSettings.movesWithoutClick)
            ? TapEventMask.drags.union(TapEventMask([.flagsChanged])) : .drags
        // Filtering, so the app underneath doesn't see grabs.
        tapToken = listen(to: mask, mode: .filter)
    }

    /// Sends events to the watcher.
    /// - Parameters:
    ///   - mask: The events.
    ///   - mode: Whether they may be swallowed.
    private func listen(to mask: TapEventMask, mode: TapMode) -> ResourceLedger.Token {
        // Shared with the tap's thread.
        let watcher = watcher
        // Subscribed.
        return context.listen(to: mask, mode: mode, center: environment.tapCenter) { [weak self] event in
            // Decided at once.
            let answer = watcher.record(event)
            // Wake the main actor only when something happened.
            if answer.wakes { Task { @MainActor [weak self] in self?.collectNews() } }
            // Swallowed or passed on.
            return answer.decision
        }
    }

    /// Handles news in order; moves that pile up behind a slow app collapse into the latest one.
    func collectNews() {
        // After what's still being handled.
        let previous = work
        // One after another.
        work = Task { [weak self] in
            // In order.
            await previous?.value
            // Everything so far.
            for item in self?.watcher.drain() ?? [] { await self?.handle(item) }
        }
    }

    /// Handles one piece of news.
    /// - Parameter news: What happened.
    private func handle(_ news: GrabNews) async {
        // By kind.
        switch news {
        // The modifiers are held alone.
        case .held(true): followSoon()
        // Or not any more.
        case .held(false): stopFollowing()
        // A window was grabbed.
        case .began(let kind, let point):
            // Which one.
            guard let window = await environment.windows.window(at: point), !window.isFullScreen,
                kind == .move || window.isResizable
            else {
                // Nothing to move.
                grab = nil
                // Done.
                return
            }
            // Remembered with where it started.
            grab = (window, GrabGeometry(kind: kind, start: window.frame, pointer: point))
            // The click that would have raised it was swallowed.
            if context.settings.value(WindowGrabSettings.raises) { await environment.windows.focus(window.id) }
        // The pointer moved.
        case .moved(let point):
            // Something is grabbed.
            guard let grab else { return }
            // Where it goes.
            let frame = grab.geometry.frame(at: point)
            // Moving is a single call.
            guard grab.geometry.kind == .resize else {
                // Moved.
                return await environment.windows.move(grab.window.id, to: frame.origin)
            }
            // Resized, as far as the app allows.
            guard let result = await environment.windows.setFrame(frame, of: grab.window.id),
                abs(result.width - frame.width) > 1 || abs(result.height - frame.height) > 1
            else { return }
            // The app refused: keep the opposite corner still instead of letting the window wander.
            await environment.windows.move(grab.window.id, to: grab.geometry.anchored(result.size).origin)
        // Let go.
        case .ended: grab = nil
        }
    }

    /// Watches the pointer once the modifiers have been held for a moment.
    private func followSoon() {
        // Starting over.
        holdTask?.cancel()
        // The wait.
        let delay = environment.holdDelay
        // Then.
        holdTask = Task { [weak self] in
            // A shortcut with the same modifiers is over by then.
            try? await Task.sleep(for: delay)
            // Released meanwhile, or already watching.
            guard !Task.isCancelled, let self, self.moveToken == nil else { return }
            // Only while held.
            self.moveToken = self.listen(to: TapEventMask([.mouseMoved]), mode: .listen)
        }
    }

    /// Stops watching the pointer.
    private func stopFollowing() {
        // Not waiting.
        holdTask?.cancel()
        // Forgotten.
        holdTask = nil
        // Unsubscribed.
        if let moveToken { context.resources.release(moveToken) }
        // Gone.
        moveToken = nil
    }
}
