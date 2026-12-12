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
    private let panel: NotchPanel
    /// The SwiftUI host and event bridge.
    private let hostingView: IslandHostingView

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
        panel.onBecomeKey = { [weak island] in island?.typingBegan() }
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

    /// The window's sharing type, for tests and diagnostics.
    var sharingType: NSWindow.SharingType {
        // Read it from the window.
        panel.sharingType
    }

    /// Hides and releases the window; call when the display goes away.
    func tearDown() {
        // Stop the island's timers and monitors.
        island.tearDown()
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
        // Opening allows typing in text fields from the first frame.
        if island.state == .open { panel.allowsKeyFocus = true }
        // Make sure the window is on screen when something will be visible.
        if willBeVisible {
            // Show without activating the app.
            panel.orderFrontRegardless()
        }
    }

    /// Takes the keyboard now instead of waiting for a click in a text field. The front app stays
    /// active (the panel doesn't activate ours) and gets typing back when the island closes.
    func takeKeyFocus() {
        // Only while open.
        guard island.state == .open else { return }
        // Allowed.
        panel.allowsKeyFocus = true
        // Taken.
        panel.makeKey()
    }

    /// Lets text fields take typing only while the island is open, and hands typing back to the
    /// front app once it isn't.
    private func syncKeyFocus() {
        // Open islands may hold a focused text field.
        let isOpen = island.state == .open
        // Allow or forbid.
        panel.allowsKeyFocus = isOpen
        // Closed but still key (the search field had focus): give typing back.
        guard !isOpen, panel.isKeyWindow else { return }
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
                ClosureMenuItem(title: String(localized: "Open Island", bundle: .module)) { [weak island] in
                    // Same as the shortcut.
                    island?.send(.open)
                })
        }
        // Settings, on the Appearance page.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Settings…", bundle: .module)) { [services] in
                // Open the window.
                services.actions.openSettings(CorePageID.appearance)
            })
        // A divider.
        menu.addItem(.separator())
        // Hide every island until the shortcut or the menu bar shows them again.
        menu.addItem(
            ClosureMenuItem(title: String(localized: "Hide Island", bundle: .module)) { [services] in
                // Hide.
                services.actions.toggleHidden()
            })
        // Pop it up at the pointer.
        NSMenu.popUpContextMenu(menu, with: event, for: hostingView)
    }
}

/// A menu item that runs a closure, so menus don't need a target object and selector each.
final class ClosureMenuItem: NSMenuItem {
    /// What choosing the item does.
    private let handler: @MainActor () -> Void

    /// Creates the item.
    /// - Parameters:
    ///   - title: The item's text.
    ///   - handler: What choosing it does.
    init(title: String, handler: @escaping @MainActor () -> Void) {
        // Keep the closure.
        self.handler = handler
        // A plain item with no key equivalent.
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        // Send the action to the item itself.
        target = self
    }

    /// Not used: items are always created in code.
    @available(*, unavailable)
    required init(coder: NSCoder) {
        // Refuse nib/storyboard creation.
        fatalError("init(coder:) is not supported")
    }

    /// Runs the closure; menu actions arrive on the main thread.
    @MainActor @objc private func run() {
        // Run it.
        handler()
    }
}
