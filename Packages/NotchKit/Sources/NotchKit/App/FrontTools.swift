// AppKit provides windows, displays and the front app.
import AppKit

/// What bringing a window to the front needs from it. `NSWindow` has all of it; tests use a stand-in, so that
/// no window ever shows and no app loses the keyboard while they run.
@MainActor
protocol FrontWindow: AnyObject {
    /// Where it is, in AppKit's points.
    var frame: CGRect { get }
    /// Whether it's in the Dock.
    var isMiniaturized: Bool { get }
    /// Whether it's open.
    var isVisible: Bool { get }
    /// Whether it's on the desktop that shows now.
    var isOnActiveSpace: Bool { get }
    /// Whether the app would type into it.
    var isKeyWindow: Bool { get }
    /// Its number in the window server.
    var windowNumber: Int { get }
    /// Lets it show over another app that fills the screen.
    func allowOverFullScreen()
    /// Puts it somewhere else.
    func move(to frame: CGRect)
    /// Takes it out of the Dock.
    func deminiaturize(_ sender: Any?)
    /// Takes it off the screen without closing it.
    func orderOut(_ sender: Any?)
    /// In front of the app's other windows, and the one that's typed into.
    func makeKeyAndOrderFront(_ sender: Any?)
    /// In front of every app's windows, also while another app is active.
    func orderFrontRegardless()
}

extension NSWindow: FrontWindow {
    /// Lets it show over another app that fills the screen. Without this it opens on a desktop behind that app, and
    /// only shows if macOS makes this app active and goes there. Nothing is lost by it: in an app without a Dock
    /// icon, the green button never fills the screen anyway.
    func allowOverFullScreen() {
        // Said already.
        guard !collectionBehavior.contains(.fullScreenAuxiliary) else { return }
        // A window is one of the three at most.
        collectionBehavior.subtract([.fullScreenPrimary, .fullScreenNone])
        // A guest on somebody else's screen.
        collectionBehavior.insert(.fullScreenAuxiliary)
    }

    /// Puts it somewhere else.
    /// - Parameter frame: Where to.
    func move(to frame: CGRect) {
        // Drawn when it shows.
        setFrame(frame, display: false)
    }
}

/// One display, for choosing where a window goes.
struct FrontDisplay: Equatable {
    /// All of it, in AppKit's points.
    let frame: CGRect
    /// Without the menu bar and the Dock.
    let visible: CGRect
}

/// What bringing a window to the front needs from macOS; stand-ins in tests.
@MainActor
struct FrontTools {
    /// Whether the app is active, which gives it the keyboard.
    var isActive: () -> Bool
    /// Asks macOS to make the app active. The number says how often it was asked before.
    var activate: (_ try: Int) -> Void
    /// The app in front, if it isn't this one.
    var otherAppInFront: () -> pid_t?
    /// Makes another app active.
    var giveKeyboard: (_ app: pid_t) -> Void
    /// Where the pointer is.
    var pointer: () -> CGPoint
    /// The displays.
    var displays: () -> [FrontDisplay]
    /// Whether nothing of another app covers a window.
    var isUncovered: (_ window: any FrontWindow) -> Bool
    /// Whether another of the app's windows with a title bar is open here.
    var hasAnotherWindow: (_ besides: any FrontWindow) -> Bool
    /// Waits for a moment, until the next look.
    var pause: () async -> Void
    /// Writes a line to the log.
    var log: (_ line: String) -> Void
}

extension FrontTools {
    /// The real Mac.
    static let mac = FrontTools(
        isActive: { NSApp.isActive },
        activate: { again in
            // The way Apple wants it, and then the older one, which says that somebody clicked.
            if again == 0 { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        },
        otherAppInFront: {
            // As AppKit heard last.
            let app = NSWorkspace.shared.frontmostApplication?.processIdentifier
            // Not this one.
            return app == getpid() ? nil : app
        },
        giveKeyboard: { process in
            // Still running, and not hidden by the user: becoming active would show it again.
            guard let app = NSRunningApplication(processIdentifier: process), !app.isTerminated, !app.isHidden else {
                // Nobody to give it to.
                return
            }
            // It may take over from this app.
            NSApp.yieldActivation(to: app)
            // And it does.
            app.activate(from: .current, options: [])
        },
        pointer: { NSEvent.mouseLocation },
        displays: { NSScreen.screens.map { FrontDisplay(frame: $0.frame, visible: $0.visibleFrame) } },
        isUncovered: { window in
            // What's above it on the screen, of every app.
            let above = CGWindowListCopyWindowInfo(
                [.optionOnScreenAboveWindow, .excludeDesktopElements], CGWindowID(max(window.windowNumber, 0)))
            // In the window server's points, which start at the top.
            let frame = ScreenMap.flip(window.frame, primaryHeight: ScreenMap.primaryHeight)
            // Nothing that matters.
            return !covers(frame, windows: above as? [[String: Any]] ?? [], ownProcess: getpid())
        },
        hasAnotherWindow: { window in
            // Of ours.
            NSApp.windows.contains { other in
                // An ordinary one, open on this desktop.
                other !== window && other.styleMask.contains(.titled) && other.isVisible && other.isOnActiveSpace
                    && !other.isMiniaturized
            }
        },
        pause: { try? await Task.sleep(for: .milliseconds(50)) },
        log: { line in Log.windows.notice("\(line, privacy: .public)") })

    /// Whether another app's ordinary window lies over a place.
    /// - Parameters:
    ///   - frame: The place, in the window server's points.
    ///   - windows: The windows above it, as the window server lists them.
    ///   - ownProcess: This app.
    static func covers(_ frame: CGRect, windows: [[String: Any]], ownProcess: pid_t) -> Bool {
        // Any of them.
        windows.contains { entry in
            // On the level of ordinary windows; menus, the Dock and the island are always above.
            guard entry[kCGWindowLayer as String] as? Int == 0,
                // Somebody else's.
                entry[kCGWindowOwnerPID as String] as? pid_t != ownProcess,
                // One that can be seen.
                entry[kCGWindowAlpha as String] as? Double ?? 1 > 0,
                // Where it is.
                let bounds = entry[kCGWindowBounds as String] as? [String: Any],
                let place = CGRect(dictionaryRepresentation: bounds as CFDictionary)
            else { return false }
            // Over it.
            return place.intersects(frame)
        }
    }
}
