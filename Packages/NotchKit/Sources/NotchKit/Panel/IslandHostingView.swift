// AppKit provides NSTrackingArea and mouse events.
import AppKit
// SwiftUI provides NSHostingView.
import SwiftUI

/// Hosts the SwiftUI island and reports pointer, click, right-click and swipe events to the
/// island's controller.
///
/// The panel is always resized to the island's own frame once a transition settles, so this
/// view's bounds *are* the island: entering them is hovering the island, and clicks anywhere else
/// on screen never reach us. A tracking area costs nothing while the pointer is elsewhere.
final class IslandHostingView: NSHostingView<IslandRootView> {
    /// Points of finger travel before a two-finger movement counts as a swipe (BEH-07).
    static let swipeThreshold: CGFloat = 28

    /// Called when the tracking area reports the pointer entering or leaving.
    ///
    /// Only a cue to re-check: AppKit also sends enter/exit pairs when the window is resized under a
    /// pointer that never moved, so the receiver decides from geometry where the pointer really is.
    var onPointerActivity: (() -> Void)?
    /// Called on mouse-down with the click count; return true to consume the click.
    var onMouseDown: ((Int) -> Bool)?
    /// Called on right mouse-down; return true when a menu was shown.
    var onRightMouseDown: ((NSEvent) -> Bool)?
    /// Called once per two-finger swipe with its direction and whether it started in the notch row;
    /// return true when it was used.
    var onSwipe: ((IslandSwipe, Bool) -> Bool)?
    /// The notch row's height, measured from the top of the view.
    var headerHeight: () -> CGFloat = { 0 }
    /// The current tracking area.
    private var pointerTrackingArea: NSTrackingArea?
    /// Finger travel in this scroll gesture so far (x right, y down).
    private var swipeTravel = CGSize.zero
    /// Whether this scroll gesture already produced a swipe.
    private var swipeFired = false
    /// Whether that swipe was used, so the rest of the gesture shouldn't scroll content.
    private var swipeConsumed = false
    /// Whether this scroll gesture started in the notch row.
    private var swipeStartedInHeader = false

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
        if onMouseDown?(event.clickCount) == true {
            // Consumed.
            return
        }
        // Let SwiftUI handle buttons and gestures.
        super.mouseDown(with: event)
    }

    /// Shows the island's menu on the closed island; inside the open panel SwiftUI's menus win.
    override func rightMouseDown(with event: NSEvent) {
        // The owner shows a menu when it wants to.
        if onRightMouseDown?(event) == true {
            // Handled.
            return
        }
        // Let SwiftUI's context menus (on tabs) run.
        super.rightMouseDown(with: event)
    }

    /// Turns two-finger trackpad movement into one swipe per gesture (BEH-07).
    override func scrollWheel(with event: NSEvent) {
        // Mouse wheels and momentum after the fingers lift aren't swipes.
        guard event.hasPreciseScrollingDeltas, event.momentumPhase == [] else {
            // Let content scroll.
            super.scrollWheel(with: event)
            // Done.
            return
        }
        // Track the gesture by phase.
        switch event.phase {
        case .began:
            // A new gesture: start counting from zero.
            swipeTravel = .zero
            // Nothing fired yet.
            swipeFired = false
            // Nothing consumed yet.
            swipeConsumed = false
            // Where it started, measured from the top.
            let point = convert(event.locationInWindow, from: nil)
            // Distance from the top edge, whichever way the view is flipped.
            let fromTop = isFlipped ? point.y : bounds.height - point.y
            // In the notch row?
            swipeStartedInHeader = fromTop <= headerHeight()
        case .changed:
            // After a used swipe, the rest of the gesture belongs to it.
            if swipeConsumed { return }
            // Natural scrolling reports deltas in finger direction; classic scrolling inverts them.
            let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
            // Add this step's finger travel.
            swipeTravel.width += event.scrollingDeltaX * sign
            // Vertical travel too (positive is fingers moving down).
            swipeTravel.height += event.scrollingDeltaY * sign
            // Fire once per gesture, after enough travel.
            if !swipeFired, let swipe = Self.direction(of: swipeTravel) {
                // Ask the owner; remember it fired either way, so one gesture is one swipe.
                swipeFired = true
                // Remember whether the owner used it.
                swipeConsumed = onSwipe?(swipe, swipeStartedInHeader) == true
                // Used swipes don't scroll content.
                if swipeConsumed { return }
            }
        default:
            // Ended or cancelled: forget the gesture.
            swipeTravel = .zero
            // A used gesture ends without reaching content.
            if swipeConsumed {
                // Reset for the next gesture.
                swipeConsumed = false
                // Swallow the end event.
                return
            }
        }
        // Let content scroll.
        super.scrollWheel(with: event)
    }

    /// The direction of a finger movement once it passes the threshold, or nil before.
    /// - Parameter travel: Finger travel (x right, y down).
    static func direction(of travel: CGSize) -> IslandSwipe? {
        // The dominant axis decides.
        if abs(travel.height) >= abs(travel.width) {
            // Not far enough yet.
            guard abs(travel.height) >= swipeThreshold else { return nil }
            // Down or up.
            return travel.height > 0 ? .down : .up
        }
        // Not far enough yet.
        guard abs(travel.width) >= swipeThreshold else { return nil }
        // Right or left.
        return travel.width > 0 ? .right : .left
    }
}
