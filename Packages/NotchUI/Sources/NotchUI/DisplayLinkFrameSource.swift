// AppKit provides NSView and its display link.
import AppKit
// QuartzCore provides CADisplayLink and CACurrentMediaTime.
import QuartzCore

/// Frame times from a view's display link: one callback per refresh of whichever display shows
/// the view, at that display's own rate.
///
/// The link exists only between `start()` and `stop()`, so a resting island has no timer at all.
@MainActor
public final class DisplayLinkFrameSource: OutlineFrameSource {
    /// The view whose display paces the frames.
    private weak var view: NSView?
    /// The running link, if any.
    private var link: CADisplayLink?
    /// What each refresh calls.
    private var tick: (@MainActor (TimeInterval) -> Void)?

    /// Creates a frame source for a view.
    /// - Parameter view: The view whose display paces the frames.
    public init(view: NSView) {
        // Keep it weakly: the window owns the view.
        self.view = view
    }

    /// Now, on the clock display links report frame times on.
    public var now: TimeInterval {
        // Core Animation's media clock.
        CACurrentMediaTime()
    }

    /// Starts calling `tick` once per refresh with the time that refresh's frame will appear.
    /// - Parameter tick: Receives each frame's target time.
    public func start(_ tick: @escaping @MainActor (TimeInterval) -> Void) {
        // Use the latest callback.
        self.tick = tick
        // One link at a time; a view must still exist to pace it.
        guard link == nil, let view else { return }
        // The link keeps its target alive, so the target only holds a weak path back here.
        let target = DisplayLinkTarget { [weak self] frameTime in
            // Forward the frame's time.
            self?.tick?(frameTime)
        }
        // A link that follows the view from display to display (macOS 14+).
        let link = view.displayLink(target: target, selector: #selector(DisplayLinkTarget.step(_:)))
        // Fire on the main run loop, including while menus track or windows resize.
        link.add(to: .main, forMode: .common)
        // Keep it so stop() can end it.
        self.link = link
    }

    /// Ends the link; nothing fires until the next `start`.
    public func stop() {
        // Remove the link from the run loop and release its target.
        link?.invalidate()
        // Forget it.
        link = nil
        // Drop the callback too.
        tick = nil
    }
}

/// The object a display link calls; it hands each frame's target time to a closure.
@MainActor
private final class DisplayLinkTarget: NSObject {
    /// Receives each frame's target time.
    private let handler: @MainActor (TimeInterval) -> Void

    /// Creates a target.
    /// - Parameter handler: Receives each frame's target time.
    init(handler: @escaping @MainActor (TimeInterval) -> Void) {
        // Keep the closure.
        self.handler = handler
    }

    /// Called by the display link before each refresh; links added to the main run loop fire on
    /// the main thread.
    /// - Parameter link: The link that fired.
    @objc func step(_ link: CADisplayLink) {
        // The moment this refresh's frame will reach the screen.
        handler(link.targetTimestamp)
    }
}
