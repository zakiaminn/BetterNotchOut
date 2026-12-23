// AppKit provides NSPanel.
import AppKit

/// The borderless, non-activating window the island lives in (one per display, CORE-01/02).
///
/// - Non-activating: clicking the island never pulls focus from the app the user is in.
/// - Status-bar level: above the menu bar, so it can sit on the notch.
/// - Joins every Space, stays put during Mission Control and shows over full-screen apps.
/// - Key only while open, and only when a text field is clicked (`becomesKeyOnlyIfNeeded`): the
///   clipboard search field takes typing, buttons never do, and closing gives typing back.
final class NotchPanel: NSPanel {
    /// Whether a text field may take typing; the controller sets it while the island is open.
    var allowsKeyFocus = false
    /// Called when the panel takes the keyboard.
    var onBecomeKey: (() -> Void)?
    /// Called when the keyboard goes elsewhere.
    var onResignKey: (() -> Void)?
    /// Called for every key pressed in the panel.
    var onKeyPress: (() -> Void)?

    /// Creates an empty, hidden panel; the panel controller sets its frame and content.
    init() {
        // Borderless + non-activating; deferred so no window-server resources exist until shown.
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        // A floating panel stays above normal windows.
        isFloatingPanel = true
        // Status-bar level sits above the menu bar.
        level = .statusBar
        // Every Space, faded out by Mission Control, allowed over full-screen apps, skipped by ⌘`.
        collectionBehavior = Self.collectionBehavior(hiddenInExpose: true)
        // Hit-test the whole window even where it's transparent, so an invisible resting island
        // (BEH-01) still notices the pointer. The window is always sized to the island anyway.
        ignoresMouseEvents = false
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
        // Only controls that need typing (text fields) make it key; other clicks leave focus alone.
        becomesKeyOnlyIfNeeded = true
    }

    /// The Spaces behavior for the island's window.
    ///
    /// Transient windows are hidden by Exposé (Mission Control and App Exposé, BEH-03); stationary
    /// ones stay put through it, as M0 did.
    /// - Parameter hiddenInExpose: Fade out in Mission Control and App Exposé.
    static func collectionBehavior(hiddenInExpose: Bool) -> NSWindow.CollectionBehavior {
        // Every Space, over full-screen apps, skipped by ⌘`.
        let base: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Add the Exposé behavior.
        return base.union(hiddenInExpose ? .transient : .stationary)
    }

    /// Becomes key only while open, so a closed island never takes typing from the front app.
    override var canBecomeKey: Bool {
        // Set by the controller.
        allowsKeyFocus
    }

    /// Tells the controller when a text field takes the keyboard.
    override func becomeKey() {
        // As usual.
        super.becomeKey()
        // Told.
        onBecomeKey?()
    }

    /// Tells the controller when the keyboard goes elsewhere.
    override func resignKey() {
        // As usual.
        super.resignKey()
        // Told.
        onResignKey?()
    }

    /// Reports typing before the text field gets it.
    override func sendEvent(_ event: NSEvent) {
        // Only keys going down.
        if event.type == .keyDown { onKeyPress?() }
        // As usual.
        super.sendEvent(event)
    }

    /// Reports ⌘ shortcuts such as ⌘V, which don't come through `sendEvent`.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Told.
        onKeyPress?()
        // As usual.
        return super.performKeyEquivalent(with: event)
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
