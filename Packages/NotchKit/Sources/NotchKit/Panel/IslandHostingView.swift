// AppKit provides NSTrackingArea and mouse events.
import AppKit
// SwiftUI provides NSHostingView.
import SwiftUI

/// Hosts the SwiftUI island and reports pointer and click events to the island controller.
///
/// The panel is always resized to the island's own frame once a transition settles, so this
/// view's bounds *are* the island: entering them is hovering the island, and clicks anywhere else
/// on screen never reach us. A tracking area costs nothing while the pointer is elsewhere.
final class IslandHostingView: NSHostingView<IslandRootView> {
    /// Called when the tracking area reports the pointer entering or leaving.
    ///
    /// Only a cue to re-check: AppKit also sends enter/exit pairs when the window is resized under a
    /// pointer that never moved, so the receiver decides from geometry where the pointer really is.
    var onPointerActivity: (() -> Void)?
    /// Called on mouse-down; return true to consume the click (opening the island).
    var onMouseDown: (() -> Bool)?
    /// The current tracking area.
    private var pointerTrackingArea: NSTrackingArea?

    /// Creates the hosting view.
    /// - Parameter rootView: The island view.
    required init(rootView: IslandRootView) {
        // Let NSHostingView set up SwiftUI.
        super.init(rootView: rootView)
        // Never let SwiftUI resize the window: the panel controller owns the frame.
        sizingOptions = []
    }

    /// Not used: the view is always created in code.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        // Refuse nib/storyboard creation.
        nil
    }

    /// Rebuilds the tracking area whenever the view's geometry changes.
    override func updateTrackingAreas() {
        // Let SwiftUI update its own areas.
        super.updateTrackingAreas()
        // Remove our old area.
        if let pointerTrackingArea {
            // Detach it.
            removeTrackingArea(pointerTrackingArea)
        }
        // Enter/exit events, even though our app is never active, following the visible rect.
        let area = NSTrackingArea(
            rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        // Attach it.
        addTrackingArea(area)
        // Remember it for next time.
        pointerTrackingArea = area
    }

    /// The pointer entered the island.
    override func mouseEntered(with event: NSEvent) {
        // Let SwiftUI see it too (hover effects inside the panel).
        super.mouseEntered(with: event)
        // Only our own area reports hover to the island.
        if event.trackingArea === pointerTrackingArea {
            // Ask the owner to re-check.
            onPointerActivity?()
        }
    }

    /// The pointer left the island.
    override func mouseExited(with event: NSEvent) {
        // Let SwiftUI see it too.
        super.mouseExited(with: event)
        // Only our own area reports hover to the island.
        if event.trackingArea === pointerTrackingArea {
            // Ask the owner to re-check.
            onPointerActivity?()
        }
    }

    /// Accepts the first click even though the panel isn't key, so one click opens the island.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Always.
        true
    }

    /// Opens the island on click; inside the open panel, clicks go to SwiftUI as usual.
    override func mouseDown(with event: NSEvent) {
        // The controller decides whether this click opens the island.
        if onMouseDown?() == true {
            // Consumed.
            return
        }
        // Let SwiftUI handle buttons and gestures.
        super.mouseDown(with: event)
    }
}
