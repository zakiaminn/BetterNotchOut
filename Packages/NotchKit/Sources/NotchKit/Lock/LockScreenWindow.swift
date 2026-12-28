// AppKit provides windows.
import AppKit
// SwiftUI provides the content.
import SwiftUI

/// A window on the lock screen: widgets, lyrics.
///
/// It never takes the keyboard, so typing always goes to the password field, and clicks where nothing is
/// drawn fall through to the lock screen below. It's closed, not hidden, when its feature is done with
/// it, so nothing is left above the lock screen.
@MainActor
public final class LockScreenWindow {
    /// The window. It can be another one after it went above the lock screen (`LockLift`).
    public private(set) var window: NSPanel
    /// Whether it has buttons.
    private let takesClicks: Bool
    /// The way onto the lock screen.
    private let screenLock: ScreenLock
    /// Takes the window up at the right moment.
    private lazy var lift = LockLift(lock: screenLock, owner: self)
    /// Whether it was put above the lock screen.
    private var isRaised = false
    /// Whether it was closed.
    private var isClosed = false

    /// Creates a window; `showAboveLock()` or `showPreview()` brings it on screen.
    /// - Parameters:
    ///   - frame: Where, in screen coordinates.
    ///   - takesClicks: Whether it has buttons.
    ///   - screenLock: The way onto the lock screen.
    ///   - settings: The settings, for capture privacy.
    ///   - content: What it shows.
    public init(
        frame: CGRect, takesClicks: Bool, screenLock: ScreenLock, settings: SettingsStore, content: AnyView
    ) {
        // Left out of captures when the user wants that for the island.
        let sharing: NSWindow.SharingType = settings[BehaviorSettings.capturePrivacy] == .visible ? .readOnly : .none
        // Kept.
        window = Self.makePanel(frame: frame, takesClicks: takesClicks, sharing: sharing)
        // Kept.
        self.takesClicks = takesClicks
        // Kept.
        self.screenLock = screenLock
        // The content, whose buttons work with the first click.
        window.contentView = FirstClickHostingView(rootView: content)
        // Exactly there; content can bring a size of its own.
        window.setFrame(frame, display: false)
    }

    /// Makes an empty window.
    /// - Parameters:
    ///   - frame: Where, in screen coordinates.
    ///   - takesClicks: Whether it has buttons.
    ///   - sharing: Whether captures may include it.
    private static func makePanel(frame: CGRect, takesClicks: Bool, sharing: NSWindow.SharingType) -> NSPanel {
        // Without a title bar, and never activating the app.
        let panel = LockNSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Clear where nothing is drawn.
        panel.isOpaque = false
        // No fill of its own.
        panel.backgroundColor = .clear
        // The content brings its own shadow.
        panel.hasShadow = false
        // On every desktop, and out of ⌘` and Mission Control.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Stays when another app comes in front.
        panel.hidesOnDeactivate = false
        // Its owner releases it.
        panel.isReleasedWhenClosed = false
        // No zoom effect.
        panel.animationBehavior = .none
        // Not in the Window menu.
        panel.isExcludedFromWindowsMenu = true
        // Only ever set to true: setting it at all makes clear areas take clicks too.
        if !takesClicks { panel.ignoresMouseEvents = true }
        // As asked.
        panel.sharingType = sharing
        // Making a window can move it below the menu bar.
        panel.setFrame(frame, display: false)
        // Ready.
        return panel
    }

    /// Shows it above the lock screen, once macOS has finished shrinking the desktop behind that. It isn't on
    /// screen before.
    public func showAboveLock() {
        // Remembered, to take it down later.
        isRaised = true
        // Up.
        lift.raise()
    }

    /// Shows it on the desktop, above everything, to try a layout without locking the Mac.
    public func showPreview() {
        // Above the menu bar and full-screen apps.
        window.level = .screenSaver
        // On screen.
        window.orderFrontRegardless()
    }

    /// Takes it off the screen for good.
    public func close() {
        // Only once.
        guard !isClosed else { return }
        // Remembered.
        isClosed = true
        // Gone from the screen at once.
        window.orderOut(nil)
        // Never raised.
        guard isRaised else { return window.close() }
        // The window has to live until the window server took it back.
        lift.lower { [window] in
            // Gone for good.
            window.close()
        }
    }
}

extension LockScreenWindow: LockLifting {
    /// The window's number; the window server knows it once the window is on screen.
    var liftNumber: Int {
        // The one that's there now.
        window.windowNumber
    }

    /// Where it belongs.
    var liftFrame: CGRect {
        // As the window server measures.
        window.liftFrame
    }

    /// Brings it on screen, behind the lock screen.
    /// - Parameter unseen: Whether it's clear until `reveal`.
    func prepareToRise(unseen: Bool) -> Bool {
        // Closed for good.
        guard !isClosed else { return false }
        // Before anybody can see it.
        if unseen { window.conceal() }
        // Only now does it have a number the window server knows.
        window.orderFrontRegardless()
        // Ready.
        return true
    }

    /// Lets it be seen.
    /// - Parameter softly: Whether it fades in.
    func reveal(softly: Bool) {
        // The one that's there now.
        window.reveal(softly: softly)
    }

    /// Moves the content into a new window at the same place.
    func replaceWindow() -> (number: Int, discard: @MainActor () -> Void) {
        // The one that's stuck.
        let old = window
        // The same again.
        let new = Self.makePanel(frame: old.frame, takesClicks: takesClicks, sharing: old.sharingType)
        // Nobody sees it yet.
        new.conceal()
        // The content, with everything it remembers.
        let content = old.contentView
        // Out of the old one first.
        old.contentView = nil
        // Into the new one.
        new.contentView = content
        // Exactly there; content can bring a size of its own.
        new.setFrame(old.frame, display: false)
        // On screen, for its number.
        new.orderFrontRegardless()
        // The number has to be read before it's gone.
        let number = old.windowNumber
        // Empty, and off the screen.
        old.orderOut(nil)
        // Kept.
        window = new
        // The old one can go once the window server took it back.
        return (number, { old.close() })
    }
}

/// The panel class behind `LockScreenWindow`.
private final class LockNSPanel: NSPanel {
    /// Typing belongs to the password field.
    override var canBecomeKey: Bool {
        // Never.
        false
    }

    /// Nor is it the app's main window.
    override var canBecomeMain: Bool {
        // Never.
        false
    }

    /// Keeps the frame it's given; AppKit would move it below the menu bar.
    /// - Parameters:
    ///   - frameRect: The frame asked for.
    ///   - screen: The screen it's on.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // As asked.
        frameRect
    }
}

/// A SwiftUI host whose buttons work with the first click, though the app is never in front.
final class FirstClickHostingView: NSHostingView<AnyView> {
    /// The first click counts.
    /// - Parameter event: The click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Always.
        true
    }
}

extension ResourceLedger {
    /// Tracks a lock screen window: releasing it closes the window.
    /// - Parameter window: The window.
    /// - Returns: The token.
    @discardableResult
    public func own(_ window: LockScreenWindow) -> Token {
        // Counted among the windows.
        track(.window) {
            // Off the screen.
            window.close()
        }
    }
}
