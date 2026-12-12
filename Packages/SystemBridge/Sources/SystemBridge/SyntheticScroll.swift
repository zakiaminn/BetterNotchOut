import ApplicationServices
import CoreGraphics
import Foundation

/// Posts scroll events: page steps for scrolling captures, and smooth pixel steps for smooth scrolling.
/// Posting needs Accessibility. Every event carries `marker`, so the app's own event tap lets them pass.
public enum ScrollPoster {
    /// Marks events this app posts ("BNOS" in ASCII).
    public static let marker: Int64 = 0x424E_4F53

    /// Whether this app may post events.
    public static func canPost() -> Bool {
        // Accessibility, without prompting.
        AXIsProcessTrusted()
    }

    /// Scrolls the content under a point down by some points (negative scrolls up).
    /// - Parameters:
    ///   - point: Where, in global top-left points.
    ///   - pixels: How far, in points; zero only checks that posting is allowed.
    /// - Returns: Whether the event was posted.
    @discardableResult
    public static func scroll(at point: CGPoint, pixels: Int) -> Bool {
        // Not allowed.
        guard canPost() else { return false }
        // Nothing to move.
        guard pixels != 0 else { return true }
        // Content moves up (showing what's below) for a negative wheel value.
        guard
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: Int32(clamping: -pixels), wheel2: 0,
                wheel3: 0)
        else { return false }
        // Over the content to scroll.
        event.location = point
        // Ours.
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        // Into the system's stream.
        event.post(tap: .cghidEventTap)
        // Posted.
        return true
    }

    /// Posts one smooth, trackpad-like scroll step.
    /// - Parameters:
    ///   - deltaY: Vertical points, as a wheel reports them (positive shows what's above).
    ///   - deltaX: Horizontal points.
    ///   - checksPermission: Whether to check Accessibility first; a glide checks once, not every frame.
    /// - Returns: Whether the event was posted.
    @discardableResult
    public static func smoothStep(deltaY: Double, deltaX: Double, checksPermission: Bool = true) -> Bool {
        // Not allowed.
        guard !checksPermission || canPost() else { return false }
        // Whole points, as the event takes them.
        let vertical = Int32(clamping: Int(deltaY.rounded()))
        // Whole points.
        let horizontal = Int32(clamping: Int(deltaX.rounded()))
        // Nothing to move.
        guard vertical != 0 || horizontal != 0 else { return true }
        // A pixel scroll on two axes.
        guard
            let event = CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: vertical, wheel2: horizontal,
                wheel3: 0)
        else { return false }
        // Marked continuous, so apps treat it like a trackpad, not wheel notches.
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        // Ours.
        event.setIntegerValueField(.eventSourceUserData, value: marker)
        // At the pointer, where the wheel turned.
        event.location = CGEvent(source: nil)?.location ?? .zero
        // Into the system's stream.
        event.post(tap: .cghidEventTap)
        // Posted.
        return true
    }
}
