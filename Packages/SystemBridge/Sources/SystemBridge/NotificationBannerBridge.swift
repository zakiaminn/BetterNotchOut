// AppKit finds Notification Center's process.
import AppKit
// ApplicationServices provides the Accessibility (AX) C API.
import ApplicationServices
// Foundation provides dispatch sources and UUID.
import Foundation

/// Something a system banner can do, like "Accept" on an AirDrop request.
public struct BannerAction: Equatable, Sendable, Identifiable {
    /// How to ask for it: the Accessibility action's full name, or a button's number.
    public let id: String
    /// What it's called, in the system's language.
    public let title: String

    /// Creates an action.
    /// - Parameters:
    ///   - id: How to ask for it.
    ///   - title: What it's called.
    public init(id: String, title: String) {
        // Kept.
        self.id = id
        // Kept.
        self.title = title
    }
}

/// A notification macOS is showing in the corner of the screen.
public struct ScreenBanner: Identifiable, Equatable, Sendable {
    /// Notification Center's identifier for it.
    public let id: String
    /// The app's name, as Notification Center says it.
    public let appName: String
    /// The first line.
    public let title: String
    /// The second line, or empty.
    public let subtitle: String
    /// The text, or empty.
    public let body: String
    /// It stays until it's answered (an alert), instead of leaving after a few seconds.
    public let staysUntilAnswered: Bool
    /// Its own buttons; opening and closing it aren't among them.
    public let actions: [BannerAction]
    /// Where it is, in global coordinates from the top-left.
    public let frame: CGRect

    /// Creates a banner.
    public init(
        id: String, appName: String, title: String, subtitle: String = "", body: String = "",
        staysUntilAnswered: Bool = false, actions: [BannerAction] = [], frame: CGRect = .zero
    ) {
        // Kept.
        self.id = id
        // Kept.
        self.appName = appName
        // Kept.
        self.title = title
        // Kept.
        self.subtitle = subtitle
        // Kept.
        self.body = body
        // Kept.
        self.staysUntilAnswered = staysUntilAnswered
        // Kept.
        self.actions = actions
        // Kept.
        self.frame = frame
    }
}

/// A corner or edge of the screen.
public enum BannerPlace: String, CaseIterable, Sendable {
    /// The top row.
    case topLeft, topCenter, topRight
    /// The middle of the sides.
    case left, right
    /// The bottom row.
    case bottomLeft, bottomCenter, bottomRight
}

/// What to do with banners while a feature asks for it.
public struct BannerRule: Sendable {
    /// Where they go.
    public enum Action: Equatable, Sendable {
        /// Off the screen. macOS still ends them itself, so they stay in Notification Center.
        case hide
        /// To a corner or edge, above a Dock of this height.
        case move(to: BannerPlace, bottomInset: CGFloat)
    }

    /// What to do.
    public let action: Action
    /// Whether it applies to the banners on screen. All of them share one window, so it's asked about all at once. It's
    /// asked each time they change, also with none when the last one has left, on the bridge's own thread.
    public let fits: @Sendable ([ScreenBanner]) -> Bool

    /// Creates a rule for the whole window.
    /// - Parameters:
    ///   - action: What to do.
    ///   - fits: Whether it applies to the banners on screen.
    public init(_ action: Action, fits: @escaping @Sendable ([ScreenBanner]) -> Bool) {
        // Kept.
        self.action = action
        // Kept.
        self.fits = fits
    }

    /// Creates a rule for some banners. It applies only when it fits every one on screen.
    /// - Parameters:
    ///   - action: What to do.
    ///   - applies: Which banners.
    public init(_ action: Action, applies: @escaping @Sendable (ScreenBanner) -> Bool = { _ in true }) {
        // Every one, and at least one.
        self.init(action, fits: { banners in !banners.isEmpty && banners.allSatisfy(applies) })
    }

    /// Whether it applies while a banner is the only one on screen.
    /// - Parameter banner: The banner.
    public func applies(_ banner: ScreenBanner) -> Bool {
        // Alone.
        fits([banner])
    }
}

/// Reads, moves and answers the notification banners macOS shows.
public protocol NotificationBannerWatching: Sendable {
    /// Checks the kill switch.
    func availability() async -> BridgeAvailability
    /// Calls `onChange` with the banners on screen each time they change, until `unwatch`.
    /// - Returns: What to pass to `unwatch`.
    func watch(_ onChange: @escaping @MainActor @Sendable ([ScreenBanner]) -> Void) async -> UUID
    /// Stops the calls.
    func unwatch(_ id: UUID) async
    /// Hides or moves banners from now on; nil stops. Hiding wins over moving. What's on screen follows at once, so a
    /// feature whose rule has changed its mind sets it again.
    /// - Parameters:
    ///   - rule: The rule.
    ///   - owner: Whose it is, so features don't replace each other's.
    func setRule(_ rule: BannerRule?, for owner: String) async
    /// Uses one of a banner's own actions.
    /// - Returns: Whether the banner took it.
    func perform(_ actionID: String, on bannerID: String) async -> Bool
    /// Clicks a banner, which opens its app.
    func open(_ bannerID: String) async -> Bool
    /// Closes a banner, which also takes it out of Notification Center.
    func close(_ bannerID: String) async -> Bool
}

/// Banners from Notification Center's Accessibility tree (NOTI-01, NOTI-02, NOTI-03).
///
/// macOS has no public way to see other apps' notifications. Notification Center draws them in one
/// transparent window as large as the screen, which exists only while something shows, so nothing
/// is polled: macOS says when the window appears, and only then does the bridge read or move it.
/// While the user has Notification Center itself open, that same window is left alone.
///
/// Off with `defaults write io.github.zakiaminn.betternotchout SystemBridge.NotificationBanners.disabled -bool YES`.
public actor NotificationBannerBridge: NotificationBannerWatching {
    /// The shared instance.
    public static let shared = NotificationBannerBridge()
    /// The bridge's kill switch (`SystemBridge.NotificationBanners.disabled`).
    public static let killSwitch = KillSwitch(bridgeName: "NotificationBanners")
    /// The process that draws banners.
    static let processName = "com.apple.notificationcenterui"
    /// What tells that the window appeared; all that's watched while nothing shows.
    private static let appearing = ["AXCreated", "AXWindowCreated"]
    /// What tells about changes in it, watched only while it's there.
    private static let changing = ["AXLayoutChanged", "AXUIElementDestroyed"]
    /// How long to wait before looking for a restarted Notification Center.
    private static let restartDelay: Duration = .seconds(3)
    /// How deep to look for banners in the window (they are five levels down).
    private static let searchDepth = 7

    /// Notification Center as it's being watched.
    private struct Attachment {
        /// Its process.
        let processID: pid_t
        /// Its Accessibility element.
        let app: AXUIElement
        /// The observer.
        let observer: AXObserver
        /// What the observer calls.
        let handler: Handler
        /// Tells when the process ends.
        let exit: any DispatchSourceProcess
        /// Whether changes inside the window are watched too.
        var followsChanges = false
    }

    /// What a notification calls. An object, because the C callback carries only a pointer.
    private final class Handler: Sendable {
        /// The bridge's closure.
        let onEvent: @Sendable () -> Void

        /// Wraps a closure.
        /// - Parameter onEvent: The closure.
        init(_ onEvent: @escaping @Sendable () -> Void) {
            // Kept.
            self.onEvent = onEvent
        }
    }

    /// The defaults the kill switch reads; tests pass a private suite.
    private let defaults: UserDefaults
    /// Who hears about changes.
    private var watchers: [UUID: @MainActor @Sendable ([ScreenBanner]) -> Void] = [:]
    /// Each feature's rule.
    private var rules: [String: BannerRule] = [:]
    /// Notification Center, while watched.
    private var attachment: Attachment?
    /// The banners on screen.
    private var banners: [ScreenBanner] = []
    /// Their elements, for actions.
    private var elements: [String: AXUIElement] = [:]
    /// Where macOS put the window, and where the rules moved it, while it's there.
    private var placement: (home: CGPoint, last: CGPoint)?
    /// Looks for Notification Center again after it ended.
    private var restart: Task<Void, Never>?

    /// Creates a bridge that reads its kill switch from the given defaults suite.
    /// - Parameter defaultsSuiteName: A suite for the kill switch; nil means the app's own.
    public init(defaultsSuiteName: String? = nil) {
        // The named suite (tests) or the app's defaults.
        defaults = defaultsSuiteName.flatMap { UserDefaults(suiteName: $0) } ?? .standard
    }

    /// Checks the kill switch.
    public func availability() -> BridgeAvailability {
        // Nothing to load; Accessibility itself is the permission center's business.
        Self.killSwitch.isEngaged(in: defaults) ? .killed : .available
    }

    /// Calls `onChange` with the banners on screen each time they change.
    /// - Parameter onChange: Runs on the main actor.
    public func watch(_ onChange: @escaping @MainActor @Sendable ([ScreenBanner]) -> Void) -> UUID {
        // Its name.
        let id = UUID()
        // Kept.
        watchers[id] = onChange
        // Attached when this is the first use.
        attachIfNeeded()
        // To stop with.
        return id
    }

    /// Stops the calls.
    /// - Parameter id: What `watch` returned.
    public func unwatch(_ id: UUID) {
        // Forgotten.
        watchers[id] = nil
        // Let go when nobody is left.
        detachIfUnused()
    }

    /// Hides or moves banners from now on.
    /// - Parameters:
    ///   - rule: The rule, or nil for none.
    ///   - owner: Whose it is.
    public func setRule(_ rule: BannerRule?, for owner: String) {
        // Kept or forgotten.
        rules[owner] = rule
        // Attached when this is the first use.
        attachIfNeeded()
        // What's on screen follows at once, or goes back.
        refresh()
        // Let go when nobody is left.
        detachIfUnused()
    }

    /// Uses one of a banner's own actions.
    /// - Parameters:
    ///   - actionID: The action.
    ///   - bannerID: The banner.
    public func perform(_ actionID: String, on bannerID: String) -> Bool {
        // It may have left already.
        guard let banner = elements[bannerID] else { return false }
        // A button inside it.
        if let number = BannerReading.buttonNumber(actionID) {
            // All of them, in the same order as when it was read.
            let buttons = Self.buttons(in: banner)
            // It must still be there.
            guard buttons.indices.contains(number) else { return false }
            // Pressed.
            return AXUIElementPerformAction(buttons[number], "AXPress" as CFString) == .success
        }
        // A named action.
        return AXUIElementPerformAction(banner, actionID as CFString) == .success
    }

    /// Clicks a banner, which opens its app.
    /// - Parameter bannerID: The banner.
    public func open(_ bannerID: String) -> Bool {
        // It may have left already.
        guard let banner = elements[bannerID] else { return false }
        // Clicked.
        return AXUIElementPerformAction(banner, "AXPress" as CFString) == .success
    }

    /// Closes a banner.
    /// - Parameter bannerID: The banner.
    public func close(_ bannerID: String) -> Bool {
        // It may have left already.
        guard let banner = elements[bannerID],
            // Named in the system's language, but always for the same thing.
            let action = Self.actionNames(of: banner).last(where: BannerReading.isClose)
        else { return false }
        // Closed.
        return AXUIElementPerformAction(banner, action as CFString) == .success
    }

    // MARK: - Attaching

    /// Starts watching Notification Center, if someone needs it and it isn't watched yet.
    private func attachIfNeeded() {
        // Needed, allowed and not done yet. `AXIsProcessTrusted` never prompts.
        guard attachment == nil, !watchers.isEmpty || !rules.isEmpty, availability().isAvailable, AXIsProcessTrusted()
        else { return }
        // Its process; it runs from login to logout.
        guard
            let processID = NSRunningApplication.runningApplications(withBundleIdentifier: Self.processName).first?
                .processIdentifier
        else {
            // Restarting: look again soon.
            attachLater()
            // Not yet.
            return
        }
        // The observer.
        var created: AXObserver?
        // It runs on the main run loop, where the source is added below.
        let status = AXObserverCreate(
            processID,
            { _, _, _, context in
                // Our handler.
                guard let context else { return }
                // Borrowed; the bridge holds it.
                Unmanaged<Handler>.fromOpaque(context).takeUnretainedValue().onEvent()
            }, &created)
        // It ended just now.
        guard status == .success, let observer = created else {
            // Look again soon.
            attachLater()
            // Not yet.
            return
        }
        // Each event means a look at the window, off the main thread.
        let handler = Handler { [weak self] in Task { await self?.refresh() } }
        // Its element.
        let app = AXUIElementCreateApplication(processID)
        // It can't hold us up for long.
        AXUIElementSetMessagingTimeout(app, AccessibilityBridge.messagingTimeout)
        // Tells when it ends, so its successor is found.
        let exit = DispatchSource.makeProcessSource(identifier: processID, eventMask: .exit, queue: .global())
        // On the end.
        exit.setEventHandler { [weak self] in Task { await self?.ended() } }
        // Listening.
        exit.resume()
        // Kept.
        attachment = Attachment(processID: processID, app: app, observer: observer, handler: handler, exit: exit)
        // Only the window appearing, for now.
        for name in Self.appearing { observe(name, true) }
        // Delivered on the main thread.
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        // Something may be on screen already.
        refresh()
    }

    /// Adds or removes one of the observer's notifications.
    /// - Parameters:
    ///   - name: The notification.
    ///   - wanted: Add or remove it.
    private func observe(_ name: String, _ wanted: Bool) {
        // Only while attached.
        guard let attachment else { return }
        // Add it, with a pointer to the handler.
        if wanted {
            // The bridge holds the handler for as long as the observer lives.
            let context = Unmanaged.passUnretained(attachment.handler).toOpaque()
            // Added.
            AXObserverAddNotification(attachment.observer, attachment.app, name as CFString, context)
        } else {
            // Removed.
            AXObserverRemoveNotification(attachment.observer, attachment.app, name as CFString)
        }
    }

    /// Looks for Notification Center again in a moment.
    private func attachLater() {
        // One wait at a time.
        restart?.cancel()
        // Wait, then try.
        restart = Task { [weak self] in
            // It takes a moment to come back.
            try? await Task.sleep(for: Self.restartDelay)
            // Nobody needs it any more.
            guard !Task.isCancelled else { return }
            // Try.
            await self?.attachIfNeeded()
        }
    }

    /// Notification Center ended (macOS restarts it at once).
    private func ended() {
        // Nothing to watch.
        detach()
        // Its banners went with it.
        tellRulesNothingShows()
        // The watchers, too.
        publish([], [:])
        // Its successor.
        attachLater()
    }

    /// Stops watching when no feature needs it.
    private func detachIfUnused() {
        // Still needed.
        guard watchers.isEmpty, rules.isEmpty else { return }
        // No more looking.
        restart?.cancel()
        // Forget it.
        restart = nil
        // Stop.
        detach()
        // Nothing known.
        banners = []
        // Nothing to act on.
        elements = [:]
    }

    /// Stops watching.
    private func detach() {
        // Something to stop.
        guard let attachment else { return }
        // No more events.
        CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(attachment.observer), .commonModes)
        // Nor news of its end.
        attachment.exit.cancel()
        // Gone.
        self.attachment = nil
        // The handler outlives a callback that is running right now.
        DispatchQueue.main.async { [handler = attachment.handler] in withExtendedLifetime(handler) {} }
    }

    // MARK: - Reading and moving

    /// Looks at the window: reads the banners, tells the watchers and applies the rules.
    private func refresh() {
        // Only while attached.
        guard let attachment else { return }
        // The banner window; desktop widgets are other windows of the same process.
        guard let window = Self.bannerWindow(of: attachment.app) else {
            // Nothing shows, so nothing inside needs watching.
            followChanges(false)
            // The next window starts afresh.
            placement = nil
            // The rules hear that the last one left.
            tellRulesNothingShows()
            // Nothing.
            publish([], [:])
            // Done.
            return
        }
        // Changes matter while it's there.
        followChanges(true)
        // Its banners; nil while the user has Notification Center open.
        let found = Self.banners(in: window)
        // Read each.
        let read = (found ?? []).compactMap { element in Self.read(element).map { ($0, element) } }
        // Put the window where the rules want it, or back.
        place(window, for: read.map(\.0))
        // Tell the watchers.
        publish(read.map(\.0), Dictionary(read.map { ($0.0.id, $0.1) }, uniquingKeysWith: { first, _ in first }))
    }

    /// Has the rules know that no banner is on screen. While there's a window, placing it asks them.
    private func tellRulesNothingShows() {
        // Nothing to move, whatever they say.
        for rule in rules.values { _ = rule.fits([]) }
    }

    /// Watches changes inside the window, or stops.
    /// - Parameter wanted: Whether the window is there.
    private func followChanges(_ wanted: Bool) {
        // Only on change.
        guard let attachment, attachment.followsChanges != wanted else { return }
        // Remember it.
        self.attachment?.followsChanges = wanted
        // Added or removed.
        for name in Self.changing { observe(name, wanted) }
    }

    /// Keeps the banners and tells the watchers when they changed.
    /// - Parameters:
    ///   - new: What's on screen.
    ///   - newElements: Their elements.
    private func publish(_ new: [ScreenBanner], _ newElements: [String: AXUIElement]) {
        // For actions.
        elements = newElements
        // Sliding in changes the frame many times; that's no news.
        let isNews = !BannerReading.sameContent(new, banners)
        // Kept.
        banners = new
        // Nothing to tell.
        guard isNews else { return }
        // Everyone.
        let handlers = Array(watchers.values)
        // On the main actor, in order.
        Task { @MainActor in for handler in handlers { handler(new) } }
    }

    /// Moves the window by the rules.
    /// - Parameters:
    ///   - window: The window.
    ///   - banners: What it shows; empty while Notification Center is open.
    private func place(_ window: AXUIElement, for banners: [ScreenBanner]) {
        // Where it is.
        guard let frame = Self.frame(of: window) else { return }
        // Where macOS put it: known while it's where we left it, else the display it's on now.
        let home =
            placement.flatMap { $0.last == frame.origin ? $0.home : nil }
            ?? BannerReading.home(of: frame, displays: Self.displays())
        // Where it should be.
        let wanted = BannerReading.position(home: home, rules: Array(rules.values), banners: banners, window: frame)
        // Remember both.
        placement = (home, frame.origin)
        // Already there; moving it causes no more events then.
        guard abs(wanted.x - frame.minX) > 0.5 || abs(wanted.y - frame.minY) > 0.5 else { return }
        // Moved.
        var point = wanted
        // Wrapped for the call.
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        // Sent.
        guard AXUIElementSetAttributeValue(window, "AXPosition" as CFString, value) == .success else { return }
        // Where it really ended up, which may be rounded.
        placement = (home, Self.frame(of: window)?.origin ?? wanted)
    }

    // MARK: - Elements

    /// The window banners appear in, if it's there.
    /// - Parameter app: Notification Center.
    private static func bannerWindow(of app: AXUIElement) -> AXUIElement? {
        // It isn't among the app's windows, only among its children.
        children(of: app).first { string($0, "AXRole") == "AXWindow" && string($0, "AXSubrole") == "AXSystemDialog" }
    }

    /// The banners in a window, or nil while the user has Notification Center open.
    /// - Parameter window: The window.
    private static func banners(in window: AXUIElement) -> [AXUIElement]? {
        // The list they're in.
        guard let list = first("AXScrollArea", in: window, depth: 0) else { return [] }
        // What's in it.
        let children = children(of: list)
        // What each is.
        let kinds = children.map { string($0, "AXSubrole") ?? "" }
        // The open Notification Center has widgets, buttons and groups in the same list.
        guard kinds.allSatisfy(BannerReading.isBanner) else { return nil }
        // Only banners.
        return children
    }

    /// The first element with a role, looking down a few levels.
    /// - Parameters:
    ///   - role: The role.
    ///   - element: Where to start.
    ///   - depth: How deep this is.
    private static func first(_ role: String, in element: AXUIElement, depth: Int) -> AXUIElement? {
        // Deep enough.
        guard depth < searchDepth else { return nil }
        // Each child, then its own children.
        for child in children(of: element) {
            // Found.
            if string(child, "AXRole") == role { return child }
            // Deeper.
            if let found = first(role, in: child, depth: depth + 1) { return found }
        }
        // Not there.
        return nil
    }

    /// Reads a banner.
    /// - Parameter element: Its element.
    private static func read(_ element: AXUIElement) -> ScreenBanner? {
        // Without a name it can't be told apart from the next.
        guard let id = string(element, "AXIdentifier"), let kind = string(element, "AXSubrole") else { return nil }
        // Its texts by name.
        var texts: [String: String] = [:]
        // Texts without a name, in order.
        var others: [String] = []
        // Each text in it.
        for text in descendants("AXStaticText", of: element, depth: 0) {
            // What it says.
            guard let value = string(text, "AXValue"), !value.isEmpty else { continue }
            // By its name, or in order.
            if let name = string(text, "AXIdentifier"), !name.isEmpty {
                texts[name] = value
            } else {
                others.append(value)
            }
        }
        // Its own actions, then its buttons.
        let named = actionNames(of: element).compactMap(BannerReading.action(named:))
        // Buttons may repeat the actions.
        let pressed = buttons(in: element).enumerated().compactMap { number, button in
            // A button without a name is no use.
            title(of: button).map { BannerAction(id: BannerReading.buttonID(number), title: $0) }
        }
        // Everything together.
        return BannerReading.banner(
            id: id, kind: kind, description: string(element, "AXDescription") ?? "", texts: texts, others: others,
            actions: named + pressed.filter { button in !named.contains { $0.title == button.title } },
            frame: frame(of: element) ?? .zero)
    }

    /// The buttons in a banner, in order.
    /// - Parameter banner: Its element.
    private static func buttons(in banner: AXUIElement) -> [AXUIElement] {
        // At any depth.
        descendants("AXButton", of: banner, depth: 0)
    }

    /// What a button is called.
    /// - Parameter button: Its element.
    private static func title(of button: AXUIElement) -> String? {
        // The first of these that says something.
        ["AXTitle", "AXDescription", "AXHelp"].lazy.compactMap { string(button, $0) }.first { !$0.isEmpty }
    }

    /// The elements with a role inside another.
    /// - Parameters:
    ///   - role: The role.
    ///   - element: Where to start.
    ///   - depth: How deep this is.
    private static func descendants(_ role: String, of element: AXUIElement, depth: Int) -> [AXUIElement] {
        // Deep enough.
        guard depth < searchDepth else { return [] }
        // Each child, and what's in it.
        return children(of: element).flatMap { child in
            // Itself, or deeper.
            string(child, "AXRole") == role ? [child] : descendants(role, of: child, depth: depth + 1)
        }
    }

    /// An element's children.
    /// - Parameter element: The element.
    private static func children(of element: AXUIElement) -> [AXUIElement] {
        // The raw value.
        var value: CFTypeRef?
        // Ask for it.
        guard AXUIElementCopyAttributeValue(element, "AXChildren" as CFString, &value) == .success else { return [] }
        // As elements.
        return value as? [AXUIElement] ?? []
    }

    /// The names of an element's actions.
    /// - Parameter element: The element.
    private static func actionNames(of element: AXUIElement) -> [String] {
        // The raw value.
        var names: CFArray?
        // Ask for it.
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        // As text.
        return names as? [String] ?? []
    }

    /// A text attribute.
    /// - Parameters:
    ///   - element: The element.
    ///   - attribute: The attribute's name.
    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        // The raw value.
        var value: CFTypeRef?
        // Ask for it.
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        // As text.
        return value as? String
    }

    /// An element's place and size.
    /// - Parameter element: The element.
    private static func frame(of element: AXUIElement) -> CGRect? {
        // The raw value.
        var raw: CFTypeRef?
        // Ask for it, and check it's an AXValue.
        guard AXUIElementCopyAttributeValue(element, "AXFrame" as CFString, &raw) == .success, let raw,
            CFGetTypeID(raw) == AXValueGetTypeID()
        else { return nil }
        // Unwrapped.
        var frame = CGRect.zero
        // The type ID check above makes this cast safe.
        return AXValueGetValue(unsafeDowncast(raw, to: AXValue.self), .cgRect, &frame) ? frame : nil
    }

    /// Every display, in global coordinates.
    private static func displays() -> [CGRect] {
        // Room for plenty.
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        // How many there are.
        var count: UInt32 = 0
        // Ask the window server.
        guard CGGetActiveDisplayList(UInt32(ids.count), &ids, &count) == .success else { return [] }
        // Their places.
        return ids.prefix(Int(count)).map(CGDisplayBounds)
    }
}

/// Makes sense of what Notification Center's elements say. Apart from the bridge, so it can be tested.
enum BannerReading {
    /// Marks the ID of a button, as opposed to a named action.
    private static let buttonPrefix = "button:"
    /// How far off the screen hidden banners go, below every display.
    static let hiddenOffset: CGFloat = 8_000
    /// The gap banners keep from the screen's edges.
    static let margin: CGFloat = 16

    /// Whether an element's kind is a notification (or a stack of them).
    /// - Parameter kind: Its subrole.
    static func isBanner(_ kind: String) -> Bool {
        // Banner, Alert, BannerStack and AlertStack.
        kind.hasPrefix("AXNotificationCenter")
    }

    /// Puts a banner together.
    /// - Parameters:
    ///   - id: Its identifier.
    ///   - kind: Its subrole.
    ///   - description: What VoiceOver says: the app, then the texts, with commas.
    ///   - texts: Its texts by name (`title`, `subtitle`, `body`).
    ///   - others: Texts without a name.
    ///   - actions: Its actions.
    ///   - frame: Where it is.
    static func banner(
        id: String, kind: String, description: String, texts: [String: String], others: [String],
        actions: [BannerAction], frame: CGRect
    ) -> ScreenBanner {
        // The first line, by name or the first there is.
        let title = texts["title"] ?? others.first ?? ""
        // The second.
        let subtitle = texts["subtitle"] ?? ""
        // The text, by name or what else there is.
        let body = texts["body"] ?? others.dropFirst(texts["title"] == nil ? 1 : 0).joined(separator: "\n")
        // The app comes before the first line.
        let appName: String
        // Where the first line starts.
        if !title.isEmpty, let range = description.range(of: ", " + title) {
            // What's before it.
            appName = String(description[..<range.lowerBound])
        } else {
            // Up to the first comma.
            appName = description.split(separator: ",").first.map(String.init) ?? ""
        }
        // Together.
        return ScreenBanner(
            id: id, appName: appName, title: title, subtitle: subtitle, body: body,
            staysUntilAnswered: kind.contains("Alert"), actions: actions, frame: frame)
    }

    /// The name part of an action like "Name:Close\nTarget:0x0\nSelector:(null)"; nil for plain ones.
    /// - Parameter raw: The action's full name.
    static func name(of raw: String) -> String? {
        // Its first line.
        guard let line = raw.split(separator: "\n").first, line.hasPrefix("Name:") else { return nil }
        // After the label.
        return String(line.dropFirst("Name:".count))
    }

    /// The names macOS gives to closing a banner.
    private static let closeNames = [
        "Close", "Clear", "Clear All", "Schließen", "Entfernen", "Alle entfernen", "Fermer", "Effacer", "Tout effacer",
        "Cerrar", "Borrar", "Borrar todo", "Chiudi", "Cancella", "Cancella tutto", "Fechar", "Limpar", "Limpar Tudo",
        "Sluit", "Wis", "Wis alles", "Stäng", "Rensa", "Rensa alla", "Luk", "Ryd", "Ryd alle", "Lukk", "Tøm", "Sulje",
        "Tyhjennä", "Zamknij", "Wymaż", "Закрыть", "Очистить", "Kapat", "Temizle", "閉じる", "消去", "关闭", "清除", "關閉",
        "닫기", "지우기",
    ]
    /// The names macOS gives to showing a banner or more of it.
    private static let showNames = [
        "Show", "Show Details", "Options", "Einblenden", "Anzeigen", "Details einblenden", "Afficher",
        "Afficher les détails", "Mostrar", "Mostrar detalles", "Mostra", "Mostra dettagli", "Mostrar Detalhes",
        "Toon", "Toon details", "Visa", "Visa detaljer", "Vis", "Vis detaljer", "Näytä", "Pokaż", "Показать", "Göster",
        "表示",
        "詳細を表示", "显示", "显示详细信息", "顯示", "보기", "세부사항 보기",
    ]

    /// Whether an action closes the banner.
    /// - Parameter raw: The action's full name.
    static func isClose(_ raw: String) -> Bool {
        // By its name.
        name(of: raw).map(closeNames.contains) ?? false
    }

    /// A banner's own action; nil for clicking, showing and closing, which every banner has.
    /// - Parameter raw: The action's full name.
    static func action(named raw: String) -> BannerAction? {
        // Plain Accessibility actions have no name of their own.
        guard let name = name(of: raw), !name.isEmpty, !closeNames.contains(name), !showNames.contains(name)
        else { return nil }
        // The app's own.
        return BannerAction(id: raw, title: name)
    }

    /// The ID for a button.
    /// - Parameter number: Its place among the buttons.
    static func buttonID(_ number: Int) -> String {
        // Marked.
        "\(buttonPrefix)\(number)"
    }

    /// The button an ID stands for; nil for a named action.
    /// - Parameter id: The ID.
    static func buttonNumber(_ id: String) -> Int? {
        // Only marked ones.
        id.hasPrefix(buttonPrefix) ? Int(id.dropFirst(buttonPrefix.count)) : nil
    }

    /// Whether two lists say the same, wherever their banners are.
    static func sameContent(_ one: [ScreenBanner], _ other: [ScreenBanner]) -> Bool {
        // The same number, and each the same but for its place.
        one.count == other.count
            && zip(one, other).allSatisfy {
                // Everything but the frame.
                $0.id == $1.id && $0.title == $1.title && $0.subtitle == $1.subtitle && $0.body == $1.body
                    && $0.actions == $1.actions && $0.staysUntilAnswered == $1.staysUntilAnswered
            }
    }

    /// The display a window belongs to, which may have been moved off it.
    /// - Parameters:
    ///   - window: The window, as large as its display.
    ///   - displays: Every display.
    static func home(of window: CGRect, displays: [CGRect]) -> CGPoint {
        // Displays of its size; it's as large as the one it's on.
        let matching = displays.filter { abs($0.width - window.width) < 1 && abs($0.height - window.height) < 1 }
        // The nearest of them, or where it is.
        return matching.min { distance($0.origin, window.origin) < distance($1.origin, window.origin) }?.origin
            ?? window.origin
    }

    /// How far apart two points are, squared.
    private static func distance(_ one: CGPoint, _ other: CGPoint) -> CGFloat {
        // Enough to compare.
        (one.x - other.x) * (one.x - other.x) + (one.y - other.y) * (one.y - other.y)
    }

    /// Where the window goes.
    /// - Parameters:
    ///   - home: Its own place.
    ///   - rules: What the features want.
    ///   - banners: What it shows; empty means it goes home.
    ///   - window: Where it is now.
    static func position(home: CGPoint, rules: [BannerRule], banners: [ScreenBanner], window: CGRect) -> CGPoint {
        // Only rules that fit everything on screen. Each is asked, also when there's nothing.
        let fitting = rules.filter { $0.fits(banners) }
        // Nothing to move.
        guard !banners.isEmpty else { return home }
        // Hidden: below everything.
        if fitting.contains(where: { $0.action == .hide }) { return CGPoint(x: home.x, y: home.y + hiddenOffset) }
        // Moved, or home.
        for rule in fitting {
            // To a corner or edge.
            guard case .move(let place, let inset) = rule.action else { continue }
            // By how much.
            let shift = shift(to: place, bottomInset: inset, banners: banners, window: window)
            // From home.
            return CGPoint(x: home.x + shift.width, y: home.y + shift.height)
        }
        // Where macOS put it.
        return home
    }

    /// How far the window moves so its banners land in a corner or at an edge.
    /// - Parameters:
    ///   - place: The corner or edge.
    ///   - bottomInset: The Dock's height, if it's at the bottom.
    ///   - banners: What it shows, at the top right of the window.
    ///   - window: Where it is now.
    static func shift(to place: BannerPlace, bottomInset: CGFloat, banners: [ScreenBanner], window: CGRect) -> CGSize {
        // The widest banner; while sliding in, its width can be larger for a moment.
        let width = banners.map(\.frame.width).min() ?? 0
        // The top of the first, from the window's top.
        let top = (banners.map(\.frame.minY).min() ?? window.minY) - window.minY
        // The bottom of the last, from the window's top.
        let bottom = (banners.map(\.frame.maxY).max() ?? window.minY) - window.minY
        // From the right edge to the left one, both with the same gap.
        let toLeft = -(window.width - width - 2 * margin)
        // From the top to the bottom, above the Dock.
        let toBottom = window.height - bottomInset - margin - bottom
        // From the top to the middle.
        let toMiddle = (window.height - (bottom - top)) / 2 - top
        // Each place.
        return switch place {
        // The top row.
        case .topLeft: CGSize(width: toLeft, height: 0)
        // Centered.
        case .topCenter: CGSize(width: toLeft / 2, height: 0)
        // Where macOS puts them.
        case .topRight: .zero
        // The middle.
        case .left: CGSize(width: toLeft, height: toMiddle)
        // The middle.
        case .right: CGSize(width: 0, height: toMiddle)
        // The bottom row.
        case .bottomLeft: CGSize(width: toLeft, height: toBottom)
        // Centered.
        case .bottomCenter: CGSize(width: toLeft / 2, height: toBottom)
        // Under where macOS puts them.
        case .bottomRight: CGSize(width: 0, height: toBottom)
        }
    }
}

/// Banners a test shows. Like the bridge, it asks the rules at each change and moves the window.
public actor MemoryNotificationBanners: NotificationBannerWatching {
    /// The window, as large as its display.
    private static let window = CGRect(x: 0, y: 0, width: 1512, height: 982)
    /// The rules set, by owner.
    public private(set) var rules: [String: BannerRule] = [:]
    /// What was done, like "perform accept on 1".
    public private(set) var done: [String] = []
    /// The banners on screen.
    private var banners: [ScreenBanner] = []
    /// Where the rules put the window; it starts where macOS puts it.
    public private(set) var origin = CGPoint.zero
    /// Who watches.
    private var watchers: [UUID: @MainActor @Sendable ([ScreenBanner]) -> Void] = [:]
    /// Whether the kill switch is on.
    private let isKilled: Bool

    /// Creates the double.
    /// - Parameter isKilled: Whether the kill switch is on.
    public init(isKilled: Bool = false) {
        // Kept.
        self.isKilled = isKilled
    }

    /// Whether the banners on screen are hidden.
    public var isHidden: Bool {
        // Below every display.
        origin.y >= BannerReading.hiddenOffset
    }

    /// How many watch.
    public var watcherCount: Int {
        // Counted.
        watchers.count
    }

    /// As told.
    public func availability() -> BridgeAvailability {
        // Killed or not.
        isKilled ? .killed : .available
    }

    /// Remembers a watcher.
    public func watch(_ onChange: @escaping @MainActor @Sendable ([ScreenBanner]) -> Void) -> UUID {
        // Its name.
        let id = UUID()
        // Kept.
        watchers[id] = onChange
        // To stop with.
        return id
    }

    /// Forgets a watcher.
    public func unwatch(_ id: UUID) {
        // Gone.
        watchers[id] = nil
    }

    /// Remembers a rule, and has what's on screen follow it.
    public func setRule(_ rule: BannerRule?, for owner: String) {
        // Kept or forgotten.
        rules[owner] = rule
        // At once.
        place()
    }

    /// Moves the window by the rules.
    private func place() {
        // As the bridge does it.
        origin = BannerReading.position(
            home: .zero, rules: Array(rules.values), banners: banners, window: Self.window)
    }

    /// Records an action.
    public func perform(_ actionID: String, on bannerID: String) -> Bool {
        // Noted.
        done.append("perform \(actionID) on \(bannerID)")
        // Worked.
        return true
    }

    /// Records a click.
    public func open(_ bannerID: String) -> Bool {
        // Noted.
        done.append("open \(bannerID)")
        // Worked.
        return true
    }

    /// Records a close.
    public func close(_ bannerID: String) -> Bool {
        // Noted.
        done.append("close \(bannerID)")
        // Worked.
        return true
    }

    /// Pretends these banners are on screen.
    /// - Parameter banners: The banners.
    public func show(_ banners: [ScreenBanner]) async {
        // On screen.
        self.banners = banners
        // First the rules, as in the bridge.
        place()
        // Told one by one.
        for watcher in Array(watchers.values) { await watcher(banners) }
    }
}
