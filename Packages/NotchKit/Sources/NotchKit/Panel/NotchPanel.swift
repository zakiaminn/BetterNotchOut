// AppKit provides NSPanel.
import AppKit

/// The borderless, non-activating window the island lives in (one per display, CORE-01/02).
///
/// - Non-activating: clicking the island never pulls focus from the app the user is in.
/// - Status-bar level: above the menu bar, so it can sit on the notch.
/// - Joins every Space, stays put during Mission Control and shows over full-screen apps.
/// - Never key: M0 has no text fields, so the panel must not take typing away from the front app.
///   Later features with text input make it key only while open.
final class NotchPanel: NSPanel {
    /// Creates an empty, hidden panel; the panel controller sets its frame and content.
    init() {
        // Borderless + non-activating; deferred so no window-server resources exist until shown.
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // A floating panel stays above normal windows.
        isFloatingPanel = true
        // Status-bar level sits above the menu bar (PRD §8.3).
        level = .statusBar
        // Every Space, fixed during Mission Control, allowed over full-screen apps, skipped by ⌘`.
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        // The window itself draws nothing; only the island shape is visible.
        isOpaque = false
        // Clear background behind the shape.
        backgroundColor = .clear
        // No window shadow (the island is part of the bezel, not a floating card).
        hasShadow = false
        // The user can't drag it around.
        isMovable = false
        // Stay visible when another app is active (we're never active anyway).
        hidesOnDeactivate = false
        // The controller owns the panel; closing must not free it behind our back.
        isReleasedWhenClosed = false
        // No zoom/fade animation when ordering in and out; the island animates itself.
        animationBehavior = .none
        // Keep it out of the Window menu.
        isExcludedFromWindowsMenu = true
    }

    /// Never becomes key, so typing always stays with the front app.
    override var canBecomeKey: Bool {
        // M0 has no text input in the island.
        false
    }

    /// Never becomes main.
    override var canBecomeMain: Bool {
        // It's an accessory panel.
        false
    }

    /// Allows frames over the menu bar; AppKit would otherwise push the window below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Keep exactly the frame we asked for.
        frameRect
    }
}
