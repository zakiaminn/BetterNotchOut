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
    /// The window.
    public let window: NSPanel
    /// The way onto the lock screen.
    private let screenLock: ScreenLock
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
        // Left out of captures when the user wants that for the island.
        panel.sharingType = settings[BehaviorSettings.capturePrivacy] == .visible ? .readOnly : .none
        // The content, whose buttons work with the first click.
        panel.contentView = FirstClickHostingView(rootView: content)
        // Kept.
        window = panel
        // Kept.
        self.screenLock = screenLock
        // Exactly there; making the window can move it below the menu bar.
        panel.setFrame(frame, display: false)
    }

    /// Shows it above the lock screen.
    public func showAboveLock() {
        // On screen first: only then has it a number the window server knows.
        window.orderFrontRegardless()
        // Remembered, to take it down later.
        isRaised = true
        // Up.
        screenLock.move(window: window.windowNumber, raised: true)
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
        screenLock.move(window: window.windowNumber, raised: false) { [window] in
            // Gone for good.
            window.close()
        }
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
