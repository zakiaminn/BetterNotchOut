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
    /// The window. It can be another one after it went above the lock screen (`LockLift`).
    private(set) var panel: NotchPanel
    /// The SwiftUI host and event bridge.
    private let hostingView: IslandHostingView
    /// Whether the window belongs above the lock screen. It gets there a little later.
    private(set) var isRaised = false
    /// Takes the window above the lock screen at the right moment.
    private lazy var lift = LockLift(lock: services.screenLock, owner: self)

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
        // The island hears about typing.
        connectPanel()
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

    /// Tells the island what happens to the keyboard in the window.
    private func connectPanel() {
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
    ///
    /// Everything private is put away at once. The window itself goes up when macOS has finished shrinking the
    /// desktop, about a second after the lock.
    /// - Parameter raised: Whether it goes above the lock screen.
    func setRaised(_ raised: Bool) {
        // Said again: another lock, or displays that woke up or changed.
        guard raised != isRaised else {
            // Up if it isn't, and in its place.
            if raised, panel.isVisible { lift.raise() }
            // Nothing else is new.
            return
        }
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
            if panel.isVisible { lift.raise() }
            // Done.
            return
        }
        // Down; then AppKit puts it on every desktop again.
        lift.lower { [weak self] in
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
        if isRaised { lift.lower() }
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
            // Whether it's there already.
            let wasVisible = panel.isVisible
            // Show without activating the app.
            panel.orderFrontRegardless()
            // Nothing to do with the lock screen.
            guard isRaised else { return }
            // A window that comes on screen starts on the desktop; one that's there may have lost its place.
            if wasVisible { lift.raise() } else { lift.cameOnScreen() }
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
        panel.allowsKeyFocus = island.allowsTyping
        // Closed but still key (the search field had focus): give typing back, also when a card with a field came out.
        guard !island.keepsKeyboard, panel.isKeyWindow else { return }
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

extension NotchPanelController: LockLifting {
    /// The window's number.
    var liftNumber: Int {
        // The one that's there now.
        panel.windowNumber
    }

    /// Where the window belongs.
    var liftFrame: CGRect {
        // As the window server measures.
        panel.liftFrame
    }

    /// Gets the window ready. A hidden island has none on screen, and it isn't brought there for this.
    /// - Parameter unseen: Whether it's clear until `reveal`.
    func prepareToRise(unseen: Bool) -> Bool {
        // Nothing to show.
        guard panel.isVisible else { return false }
        // The lock screen covers it, so nobody sees it go.
        if unseen { panel.conceal() }
        // Ready.
        return true
    }

    /// Lets the window be seen.
    /// - Parameter softly: Whether it fades in.
    func reveal(softly: Bool) {
        // The one that's there now.
        panel.reveal(softly: softly)
    }

    /// Moves the island into a new window at the same place.
    func replaceWindow() -> (number: Int, discard: @MainActor () -> Void) {
        // The one that's stuck.
        let old = panel
        // The same again.
        let new = NotchPanel()
        // Nobody sees it yet.
        new.conceal()
        // Left out of captures, if the old one was. Before anything is in it.
        new.sharingType = old.sharingType
        // In Mission Control as before.
        new.collectionBehavior = old.collectionBehavior
        // Clicks go to the login window as before.
        new.ignoresMouseEvents = old.ignoresMouseEvents
        // No keyboard on the lock screen, but as before.
        new.allowsKeyFocus = old.allowsKeyFocus
        // The island comes out of the old one first.
        old.contentView = nil
        // Into the new one, with everything it remembers.
        new.contentView = hostingView
        // Exactly there.
        new.setFrame(old.frame, display: true)
        // On screen, if the old one was; it needs a number.
        if old.isVisible { new.orderFrontRegardless() }
        // The number has to be read before it's gone.
        let number = old.windowNumber
        // Empty, and off the screen.
        old.orderOut(nil)
        // Kept.
        panel = new
        // The island hears about typing.
        connectPanel()
        // The old one can go once the window server took it back.
        return (number, { old.close() })
    }
}
