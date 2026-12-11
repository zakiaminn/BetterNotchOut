// AppKit provides NSEvent and window ordering.
import AppKit
// NotchUI provides the motion system.
import NotchUI

/// Actions the island's views can trigger in the rest of the app.
public struct IslandActions {
    /// Opens the Settings window.
    public var openSettings: @MainActor () -> Void

    /// Creates the action set.
    /// - Parameter openSettings: Opens the Settings window.
    public init(openSettings: @escaping @MainActor () -> Void) {
        // Store the action.
        self.openSettings = openSettings
    }
}

/// Owns one display's panel and keeps its frame matched to the island.
///
/// Before a transition the window grows to fit both the old and the new island, so nothing is
/// clipped while it animates; once the transition settles, the window shrinks to exactly the
/// island's frame. Clicks outside the island therefore reach the apps underneath.
@MainActor
final class NotchPanelController {
    /// The island this panel shows.
    let island: IslandController
    /// The window.
    private let panel: NotchPanel
    /// The SwiftUI host and event bridge.
    private let hostingView: IslandHostingView

    /// Creates the panel for an island.
    /// - Parameters:
    ///   - island: The island controller.
    ///   - tabs: The shared tab registry.
    ///   - motion: The shared motion system.
    ///   - actions: App-level actions for the island's buttons.
    init(island: IslandController, tabs: TabRegistry, motion: MotionSystem, actions: IslandActions) {
        // Keep the island.
        self.island = island
        // Create the window.
        panel = NotchPanel()
        // Create the SwiftUI host.
        hostingView = IslandHostingView(
            rootView: IslandRootView(island: island, tabs: tabs, motion: motion, actions: actions))
        // Put the host in the window.
        panel.contentView = hostingView
        // Enter/exit events trigger a geometry check rather than being trusted as they are.
        hostingView.onPointerActivity = { [weak self] in
            // Tell the island where the pointer really is.
            self?.syncPointer()
        }
        // A click on the closed or peeking island opens it.
        hostingView.onMouseDown = { [weak island] in
            // Without an island there's nothing to open.
            guard let island else { return false }
            // Inside the open panel, clicks belong to its buttons.
            guard island.state != .open else { return false }
            // Open it.
            island.send(.click)
            // Consumed.
            return true
        }
        // Grow the window before each transition.
        island.onPresentationWillChange = { [weak self] from, to in
            // Fit both presentations.
            self?.presentationWillChange(from: from, to: to)
        }
        // Shrink it when the transition settles.
        island.onPresentationDidSettle = { [weak self] presentation in
            // Fit the final presentation.
            self?.presentationDidSettle(presentation)
        }
    }

    /// Re-applies the frame after the display's geometry changed.
    func layoutDidChange() {
        // A hidden island has no frame to update.
        guard island.presentation != .hidden else { return }
        // Fit the current presentation on the new geometry.
        setFrame(island.layout.windowFrame(for: island.presentation))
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
    ///   - from: What's on screen now.
    ///   - to: What's coming.
    private func presentationWillChange(from: IslandPresentation, to: IslandPresentation) {
        // Nothing to show.
        guard to != .hidden || from != .hidden else { return }
        // The layout for this display.
        let layout = island.layout
        // Big enough for both, so neither is clipped mid-animation.
        let frame = layout.windowFrame(for: from).union(layout.windowFrame(for: to))
        // Never shrink here; shrinking waits for the settle.
        setFrame(frame.union(panel.isVisible ? panel.frame : frame))
        // Make sure the window is on screen when something will be visible.
        if to != .hidden {
            // Show without activating the app.
            panel.orderFrontRegardless()
        }
    }

    /// Shrinks the window to the settled island and resyncs the pointer state.
    /// - Parameter presentation: What's on screen now.
    private func presentationDidSettle(_ presentation: IslandPresentation) {
        // A hidden island's window leaves the screen.
        guard presentation != .hidden else {
            // Remove it from the window list.
            panel.orderOut(nil)
            // Done.
            return
        }
        // Exactly the island's frame.
        let frame = island.layout.windowFrame(for: presentation)
        // Apply it.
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
        // The frame of what the island is showing (or animating to).
        let frame = island.layout.windowFrame(for: island.presentation)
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
}
