// AppKit provides windows, displays and the front app.
import AppKit

/// Brings one of the app's windows to the front after a click, and gives the keyboard back when it closes.
///
/// The app has no Dock icon and the island never makes it active, so another app is in front when somebody clicks
/// Settings. Since macOS 14 `NSApp.activate()` only asks for the front, and macOS sometimes says no without a word.
/// The window then opened behind the others, and it took a second click to see it. So the window is put in front
/// on its own, whatever macOS answers, and the app asks again if it doesn't get the keyboard.
///
/// Every window that opens because of a click goes through here. Panels that must not take the keyboard don't.
@MainActor
public final class WindowFront {
    /// The one the app uses.
    public static let shared = WindowFront(tools: .mac)

    /// How often it's looked at whether the app is active: every 50 ms, for a second.
    static let looks = 20
    /// The looks at which macOS is asked once more.
    static let asksAgain: Set<Int> = [2, 6, 12]

    /// The Mac, or stand-ins.
    private let tools: FrontTools
    /// Where macOS says which app comes to the front; tests have their own.
    private let workspace: NotificationCenter
    /// The app that was in front last, other than this one.
    private(set) var previousApp: pid_t?
    /// What follows each window: until it's in front, and until it closes.
    private var followed: [ObjectIdentifier: Followed] = [:]
    /// Hears which app comes to the front while a window is open.
    private var appObserver: (any NSObjectProtocol)?

    /// What belongs to one open window.
    private struct Followed {
        /// Asks until the window is in front.
        var asking: Task<Void, Never>?
        /// Hears that it closes.
        var observer: (any NSObjectProtocol)?
    }

    /// Creates it.
    /// - Parameters:
    ///   - tools: The Mac, or stand-ins.
    ///   - workspace: Where macOS says which app comes to the front.
    init(tools: FrontTools, workspace: NotificationCenter = NSWorkspace.shared.notificationCenter) {
        // Kept.
        self.tools = tools
        // Kept.
        self.workspace = workspace
    }

    /// Opens a window in front of everything, or brings it there: out of the Dock, from behind other windows, from
    /// another desktop, and to the display with the pointer, over an app that fills the screen too.
    /// - Parameters:
    ///   - window: The window.
    ///   - name: What it's called in the log, the same in every language and without anything private.
    public func bring(_ window: NSWindow, as name: String) {
        // As with any window.
        show(window, as: name)
        // Once is enough.
        guard followed[ObjectIdentifier(window)]?.observer == nil else { return }
        // When it closes, somebody else types.
        followed[ObjectIdentifier(window)]?.observer = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: nil
        ) { [weak self, weak window] _ in
            // AppKit closes windows on the main thread.
            MainActor.assumeIsolated {
                // Still there.
                guard let self, let window else { return }
                // After AppKit has closed it and chosen another one.
                Task { self.closed(window) }
            }
        }
    }

    /// Shows a panel for choosing a file in front of everything, and gives the keyboard back afterwards.
    /// - Parameters:
    ///   - panel: The panel, ready to show.
    ///   - name: What it's called in the log.
    ///   - answered: Gets the answer.
    public func begin(
        _ panel: NSSavePanel, as name: String,
        answered: @escaping @MainActor (_ response: NSApplication.ModalResponse) -> Void
    ) {
        // Shown by AppKit.
        panel.begin { [weak self] response in
            // On the main thread, like every panel.
            MainActor.assumeIsolated {
                // What was chosen.
                answered(response)
                // The keyboard goes back.
                self?.closed(panel)
            }
        }
        // In front, whatever AppKit made of it.
        show(panel, as: name)
    }

    /// Takes the keyboard for a window that's in front already, such as the picture of the screen to choose from.
    /// - Parameters:
    ///   - window: The window.
    ///   - name: What it's called in the log.
    public func takeKeyboard(for window: NSWindow, as name: String) {
        // For later.
        noteAppInFront()
        // The first time.
        tools.activate(0)
        // And again if that didn't help.
        ask(for: window, as: name)
    }

    /// The window needs the keyboard no longer.
    /// - Parameter window: The window.
    public func stopAsking(for window: NSWindow) {
        // Nothing to look after; whoever took the keyboard gives it back.
        forget(window)
    }

    /// Gives the keyboard to another app, as far as it's still there.
    /// - Parameter app: Its process.
    public func giveKeyboard(to app: pid_t) {
        // Asked by the app that has it, so macOS agrees.
        tools.giveKeyboard(app)
    }

    /// Brings a window to the front.
    /// - Parameters:
    ///   - window: The window.
    ///   - name: What it's called in the log.
    func show(_ window: any FrontWindow, as name: String) {
        // Who gets the keyboard back.
        noteAppInFront()
        // Where the user is looking.
        place(window)
        // Also when that's an app that fills the screen.
        window.allowOverFullScreen()
        // In the Dock, or somewhere else.
        if window.isMiniaturized {
            // Out of it, onto this desktop.
            window.deminiaturize(nil)
        } else if window.isVisible, !window.isOnActiveSpace {
            // Off its desktop; it comes back on the one that shows now.
            window.orderOut(nil)
        }
        // The one to type in. Before the app is active, or macOS would go to a desktop with another window of ours.
        window.makeKeyAndOrderFront(nil)
        // In front of the other apps' windows, even if macOS says no.
        window.orderFrontRegardless()
        // And the keyboard, if it says yes.
        tools.activate(0)
        // Whether that worked.
        ask(for: window, as: name)
    }

    /// The window has closed: gives the keyboard back to the app that had it before.
    /// - Parameter window: The window.
    func closed(_ window: any FrontWindow) {
        // Once per window.
        guard forget(window) else { return }
        // Another app has the keyboard already, or another window of ours takes it.
        guard tools.isActive(), !tools.hasAnotherWindow(window), let previousApp else { return }
        // Without this nobody would have it: an app without a Dock icon stays active with no window at all.
        tools.giveKeyboard(previousApp)
    }

    /// Stops following a window.
    /// - Parameter window: The window.
    /// - Returns: Whether it was followed.
    @discardableResult
    private func forget(_ window: any FrontWindow) -> Bool {
        // Opened somewhere else, or closed already.
        guard let entry = followed.removeValue(forKey: ObjectIdentifier(window)) else { return false }
        // Nothing more to ask for.
        entry.asking?.cancel()
        // Unregistered.
        if let observer = entry.observer { NotificationCenter.default.removeObserver(observer) }
        // Nobody has to be told about other apps any more.
        if followed.isEmpty, let appObserver {
            // Unregistered.
            workspace.removeObserver(appObserver)
            // Made again with the next window.
            self.appObserver = nil
        }
        // It was.
        return true
    }

    /// Another app has come to the front.
    /// - Parameter app: Its process.
    func cameToFront(_ app: pid_t) {
        // It gets the keyboard back.
        previousApp = app
    }

    /// Waits until the window is in front and has the keyboard, asks macOS again if it doesn't, and notes in the
    /// log how it went.
    /// - Parameters:
    ///   - window: The window.
    ///   - name: What it's called in the log.
    private func ask(for window: any FrontWindow, as name: String) {
        // What's known about it, if it was opened before.
        var entry = followed[ObjectIdentifier(window)] ?? Followed()
        // One at a time.
        entry.asking?.cancel()
        // Not waited for by the click.
        entry.asking = Task { [weak self] in
            // What came of it.
            await self?.follow(window, as: name)
        }
        // Kept until it closes.
        followed[ObjectIdentifier(window)] = entry
    }

    /// The looks after a window was brought to the front.
    /// - Parameters:
    ///   - window: The window.
    ///   - name: What it's called in the log.
    private func follow(_ window: any FrontWindow, as name: String) async {
        // Who was in front.
        let app = tools.otherAppInFront()
        // How often macOS was asked, and how often it was looked.
        var (asked, look) = (1, 0)
        // For a second at most.
        while look < Self.looks, !(tools.isActive() && window.isKeyWindow) {
            // Asked again now and then, but not once the user has gone somewhere else.
            if Self.asksAgain.contains(look), tools.otherAppInFront() == app || tools.isActive() {
                // The app is there and the window isn't: another one of ours took the keyboard.
                if tools.isActive() { window.makeKeyAndOrderFront(nil) } else { tools.activate(asked) }
                // Counted.
                asked += 1
            }
            // A little later.
            await tools.pause()
            // Closed, or clicked again.
            if Task.isCancelled { return }
            // One more.
            look += 1
        }
        // The one line that a report about this needs.
        tools.log(
            Self.line(
                name: name, isActive: tools.isActive(), look: look, asked: asked,
                isInFront: window.isVisible && window.isOnActiveSpace && tools.isUncovered(window),
                hasKeyboard: tools.isActive() && window.isKeyWindow))
    }

    /// The line in the log.
    /// - Parameters:
    ///   - name: The window.
    ///   - isActive: Whether the app is active.
    ///   - look: How many looks that took.
    ///   - asked: How often macOS was asked.
    ///   - isInFront: Whether nothing covers the window.
    ///   - hasKeyboard: Whether typing goes there.
    static func line(name: String, isActive: Bool, look: Int, asked: Int, isInFront: Bool, hasKeyboard: Bool) -> String
    {
        // Yes or no.
        func word(_ value: Bool) -> String { value ? "yes" : "no" }
        // Without anything about other apps.
        return "\(name) asked for: app active \(word(isActive)) (asked \(asked)x, \(look * 50) ms), "
            + "window in front \(word(isInFront)), keyboard \(word(hasKeyboard))"
    }

    /// Remembers the app in front, now and while a window is open.
    private func noteAppInFront() {
        // Not this one.
        if let app = tools.otherAppInFront() { previousApp = app }
        // Once is enough.
        guard appObserver == nil else { return }
        // The user may go to another app and come back before the window closes.
        appObserver = workspace.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] note in
            // Which one.
            let app = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier
            // On the main queue.
            MainActor.assumeIsolated {
                // Not this one.
                if let app, app != getpid() { self?.cameToFront(app) }
            }
        }
    }

    /// Puts a window on the display with the pointer, if it's on another one.
    /// - Parameter window: The window.
    private func place(_ window: any FrontWindow) {
        // Where it belongs.
        guard let frame = Self.frame(window.frame, pointer: tools.pointer(), displays: tools.displays()) else { return }
        // Moved.
        window.move(to: frame)
    }

    /// Where a window goes so that it's on the display with the pointer.
    /// - Parameters:
    ///   - frame: Where it is.
    ///   - pointer: Where the pointer is.
    ///   - displays: The displays.
    /// - Returns: Its new place, or nil if it can stay.
    static func frame(_ frame: CGRect, pointer: CGPoint, displays: [FrontDisplay]) -> CGRect? {
        // The display somebody clicked on. The edges count, because the pointer rests there.
        guard let target = displays.first(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(pointer) }) else {
            // Between two displays.
            return nil
        }
        // How much of the window is on a display.
        func part(_ display: FrontDisplay) -> CGFloat {
            // What they share.
            let shared = display.frame.intersection(frame)
            // Its area.
            return shared.isNull ? 0 : shared.width * shared.height
        }
        // The one with most of it.
        let current = displays.max { part($0) < part($1) }.flatMap { part($0) > 0 ? $0 : nil }
        // It's there already.
        guard current != target else { return nil }
        // No larger than the display.
        let size = CGSize(
            width: min(frame.width, target.visible.width), height: min(frame.height, target.visible.height))
        // As far from the left and the bottom as before, or in the middle when it was nowhere.
        func share(_ place: CGFloat, _ length: CGFloat, _ start: CGFloat, _ whole: CGFloat) -> CGFloat {
            // Without room to move, either is the same.
            whole > length ? min(max((place - start) / (whole - length), 0), 1) : 0.5
        }
        // From the left.
        let across = current.map { share(frame.minX, frame.width, $0.visible.minX, $0.visible.width) } ?? 0.5
        // From the bottom.
        let up = current.map { share(frame.minY, frame.height, $0.visible.minY, $0.visible.height) } ?? 0.5
        // On whole points, so text stays sharp.
        return CGRect(
            origin: CGPoint(
                x: (target.visible.minX + across * (target.visible.width - size.width)).rounded(),
                y: (target.visible.minY + up * (target.visible.height - size.height)).rounded()),
            size: size)
    }
}
