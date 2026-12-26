// AppKit provides NSEvent, NSMenu and window ordering.
import AppKit
// NotchUI provides the motion system.
import NotchUI

/// Owns one display's panel and keeps its frame matched to the island.
///
/// Before a transition the window grows to fit both the old and the new island, so nothing is
/// clipped while it animates; once the transition settles, the window shrinks to exactly the
/// island's frame. Clicks outside the island therefore reach the apps underneath.
@MainActor
final class NotchPanelController {
    /// The island this panel shows.
    let island: IslandController
    /// The shared services (for the right-click menu).
    private let services: IslandServices
    /// The window.
    let panel: NotchPanel
    /// The SwiftUI host and event bridge.
    private let hostingView: IslandHostingView
    /// Whether the window is above the lock screen.
    private(set) var isRaised = false

    /// Creates the panel for an island.
    /// - Parameters:
    ///   - island: The island controller.
    ///   - services: The shared services.
    init(island: IslandController, services: IslandServices) {
        // Keep the island.
        self.island = island
        // Keep the services.
        self.services = services
        // Create the window.
        panel = NotchPanel()
        // Create the SwiftUI host.
        hostingView = IslandHostingView(rootView: IslandRootView(island: island, services: services))
        // Put the host in the window.
        panel.contentView = hostingView
        // Typing in the island takes the arrows back from tab switching.
        panel.onBecomeKey = { [weak island] in
            // The open panel's arrows.
            island?.typingBegan()
            // Or a popup card's text field, which keeps the card up.
            island?.setTypingInCard(true)
        }
        // The keyboard went elsewhere.
        panel.onResignKey = { [weak island] in
            // The island's own keys work again.
            island?.typingEnded()
            // A popup card counts down again.
            island?.setTypingInCard(false)
        }
        // Every key pressed keeps the island open for another while.
        panel.onKeyPress = { [weak island] in island?.keyPressed() }
        // The pose moves on the refreshes of whichever display shows this window.
        island.pose.frameSource = DisplayLinkFrameSource(view: hostingView)
        // Enter/exit events trigger a geometry check rather than being trusted as they are.
        hostingView.onPointerActivity = { [weak self] in
            // Tell the island where the pointer really is.
            self?.syncPointer()
        }
        // A click on the closed or peeking island opens it (or needs a second click).
        hostingView.onMouseDown = { [weak island] clickCount in
            // Without an island there's nothing to open.
            guard let island else { return false }
            // The island decides.
            return island.handleClick(count: clickCount)
        }
        // A right-click on the closed island shows its menu (LOOK-11).
        hostingView.onRightMouseDown = { [weak self] event in
            // Without self there's no menu.
            guard let self else { return false }
            // Inside the open panel, SwiftUI's own context menus win.
            guard self.island.state != .open else { return false }
            // A level over a full-screen app has no island to open or hide.
            guard self.island.state != .hidden else { return false }
            // Show the menu.
            self.showContextMenu(for: event)
            // Handled.
            return true
        }
        // Two-finger swipes (BEH-07).
        hostingView.onSwipe = { [weak island] swipe, inHeader in
            // The island decides.
            island?.handleSwipe(swipe, inHeader: inHeader) ?? false
        }
        // Where the notch row ends, for swipes that must start in it.
        hostingView.headerHeight = { [weak island] in
            // The notch row's height.
            island?.layout.notchRowHeight ?? 0
        }
        // Grow the window before each transition.
        island.onFrameWillChange = { [weak self] frame, willBeVisible in
            // Fit both frames.
            self?.frameWillChange(frame, willBeVisible: willBeVisible)
        }
        // Shrink it when the transition settles.
        island.onFrameDidSettle = { [weak self] frame in
            // Fit the final frame.
            self?.frameDidSettle(frame)
        }
    }

    /// Applies the window options that come from settings.
    /// - Parameters:
    ///   - capturePrivacy: Whether captures may include the island (BEH-05).
    ///   - hideInMissionControl: Fade out in Mission Control and App Exposé (BEH-03).
    func applyWindowOptions(capturePrivacy: CapturePrivacy, hideInMissionControl: Bool) {
        // Left out of screenshots, recordings and screen sharing unless the user wants it captured.
        let sharing: NSWindow.SharingType = capturePrivacy == .visible ? .readOnly : .none
        // Only write real changes.
        if panel.sharingType != sharing { panel.sharingType = sharing }
        // Transient windows are hidden by Exposé; stationary ones stay put through it.
        let behavior = NotchPanel.collectionBehavior(hiddenInExpose: hideInMissionControl)
        // Only write real changes.
        if panel.collectionBehavior != behavior { panel.collectionBehavior = behavior }
    }

    /// Shows the island above the lock screen or the screen saver, or puts it back on the desktop.
    /// - Parameter raised: Whether it goes above the lock screen.
    func setRaised(_ raised: Bool) {
        // Only on change.
        guard raised != isRaised else { return }
        // Kept.
        isRaised = raised
        // Nobody clicks it on the lock screen; the login window gets every click.
        panel.ignoresMouseEvents = raised
        // Going up.
        if raised {
            // Whatever was open is put away first.
            island.setLocked(true)
            // Laid out without it.
            hostingView.layoutSubtreeIfNeeded()
            // Drawn without it.
            panel.displayIfNeeded()
            // On its way to the window server before the window goes up.
            CATransaction.flush()
            // Up, when it's on screen at all.
            if panel.isVisible { moveAboveLock() }
            // Done.
            return
        }
        // Down; then AppKit puts it on every desktop again.
        services.screenLock.move(window: panel.windowNumber, raised: false) { [weak self] in
            // Still here, and not up again.
            guard let self, !isRaised else { return }
            // What it should have.
            let behavior = panel.collectionBehavior
            // Something else first, or setting it changes nothing.
            panel.collectionBehavior = []
            // On every desktop.
            panel.collectionBehavior = behavior
            // In front again.
            if island.currentFrame != nil { panel.orderFrontRegardless() }
        }
        // Usable again.
        island.setLocked(false)
    }

    /// Moves the window above the lock screen.
    private func moveAboveLock() {
        // By its number.
        services.screenLock.move(window: panel.windowNumber, raised: true)
    }

    /// The window's sharing type, for tests and diagnostics.
    var sharingType: NSWindow.SharingType {
        // Read it from the window.
        panel.sharingType
    }

    /// Hides and releases the window; call when the display goes away.
    func tearDown() {
        // Stop the island's timers and monitors.
        island.tearDown()
        // Nothing stays above the lock screen.
        if isRaised { services.screenLock.move(window: panel.windowNumber, raised: false) }
        // Take the window off screen.
        panel.orderOut(nil)
        // Close it.
        panel.close()
    }

    /// Grows the window to fit both the old and the new island, then shows it.
    /// - Parameters:
    ///   - frame: The union of the old and new island frames.
    ///   - willBeVisible: Whether anything will be on screen afterwards.
    private func frameWillChange(_ frame: CGRect, willBeVisible: Bool) {
        // Never shrink here; shrinking waits for the settle.
        setFrame(frame.union(panel.isVisible ? panel.frame : frame))
        // Opening allows typing in text fields from the first frame, and so does a card with one.
        if island.allowsTyping { panel.allowsKeyFocus = true }
        // Make sure the window is on screen when something will be visible.
        if willBeVisible {
            // Show without activating the app.
            panel.orderFrontRegardless()
            // A window that comes on screen starts on the desktop.
            if isRaised { moveAboveLock() }
        }
    }

    /// Takes the keyboard now instead of waiting for a click in a text field. The front app stays
    /// active (the panel doesn't activate ours) and gets typing back when the island closes.
    func takeKeyFocus() {
        // Only while something can be typed in.
        guard island.allowsTyping else { return }
        // Allowed.
        panel.allowsKeyFocus = true
        // Taken.
        panel.makeKey()
    }

    /// Lets text fields take typing only while the island is open or shows a card with one, and hands
    /// typing back to the front app afterwards.
    private func syncKeyFocus() {
        // Open islands and cards with a text field may hold a focused one.
        let allowsTyping = island.allowsTyping
        // Allow or forbid.
        panel.allowsKeyFocus = allowsTyping
        // Closed but still key (the search field had focus): give typing back.
        guard !allowsTyping, panel.isKeyWindow else { return }
        // Ordering out drops key status; the window server returns typing to the active app.
        panel.orderOut(nil)
        // Back on screen unless the island is hidden.
        if island.currentFrame != nil { panel.orderFrontRegardless() }
    }

    /// Shrinks the window to the settled island and resyncs the pointer state.
    /// - Parameter frame: The island's frame, or nil when it's hidden.
    private func frameDidSettle(_ frame: CGRect?) {
        // Typing goes back to the front app once the island isn't open.
        syncKeyFocus()
        // A hidden island's window leaves the screen.
        guard let frame else {
            // Remove it from the window list.
            panel.orderOut(nil)
            // Done.
            return
        }
        // Exactly the island's frame.
        setFrame(frame)
        // After a resize AppKit may not send enter/exit, so tell the island where the pointer is.
        syncPointer()
    }

    /// Tells the island whether the pointer is over its current shape.
    ///
    /// Resizing the window under a still pointer makes AppKit send a spurious exit and enter. Taken
    /// at face value, that pair would clear the "wait for the pointer to leave" rule after Esc and
    /// reopen the island at once; checking the frame turns it into a no-op.
    private func syncPointer() {
        // A hidden island has no frame to be inside.
        guard let frame = island.currentFrame else { return }
        // Inside means within that frame, in screen coordinates.
        island.pointerMoved(inside: frame.contains(NSEvent.mouseLocation))
    }

    /// Sets the window frame without animation, skipping no-op changes.
    /// - Parameter frame: The new frame in screen coordinates.
    private func setFrame(_ frame: CGRect) {
        // Skip identical frames to avoid needless layout passes.
        guard panel.frame != frame else { return }
        // Apply immediately; the island animates its own shape.
        panel.setFrame(frame, display: true, animate: false)
    }

    /// Shows the closed island's menu: open, Settings, hide (LOOK-11).
    /// - Parameter event: The right-click.
    private func showContextMenu(for event: NSEvent) {
        // An empty menu.
        let menu = NSMenu()
        // Notifications-only mode never opens from here either.
        if !services.settings[AppearanceSettings.notificationsOnly] {
            // Open the island.
            menu.addItem(
                ClosureMenuItem(title: String(localized: "Open Island", bundle: .texts)) { [weak island] in
                    // Same as the shortcut.
                    island?.send(.open)
                })
        }
        // Settings, on the Appearance page.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Settings…", bundle: .texts)) { [services] in
                // Open the window.
                services.actions.openSettings(CorePageID.appearance)
            })
        // A divider.
        menu.addItem(.separator())
        // Hide every island until the shortcut or the menu bar shows them again.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Hide Island", bundle: .texts)) { [services] in
                // Hide.
                services.actions.toggleHidden()
            })
        // Pop it up at the pointer.
        NSMenu.popUpContextMenu(menu, with: event, for: hostingView)
    }
}
