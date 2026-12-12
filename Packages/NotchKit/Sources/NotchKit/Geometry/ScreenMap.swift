// AppKit provides NSScreen.
import AppKit
// NotchUI provides the pill's size on displays without a notch.
import NotchUI

/// A display's area in the coordinates windows and events use: global points with the origin at the
/// top left of the main display, y growing downward. (AppKit's own start at the bottom left.)
public struct ScreenArea: Equatable, Sendable {
    /// The display.
    public let displayID: DisplayID
    /// The whole display.
    public let frame: CGRect
    /// The part windows may use: without the menu bar and the Dock.
    public let visibleFrame: CGRect
    /// The notch, or where the pill sits on displays without one.
    public let notch: CGRect

    /// Creates an area.
    /// - Parameters:
    ///   - displayID: The display.
    ///   - frame: The whole display.
    ///   - visibleFrame: Without the menu bar and the Dock.
    ///   - notch: The notch or pill.
    public init(displayID: DisplayID, frame: CGRect, visibleFrame: CGRect, notch: CGRect = .zero) {
        // The display.
        self.displayID = displayID
        // Everything.
        self.frame = frame
        // The usable part.
        self.visibleFrame = visibleFrame
        // The notch.
        self.notch = notch
    }
}

/// Converts between AppKit's screen coordinates and the window server's, and finds displays.
public enum ScreenMap {
    /// Every connected display, main one first.
    @MainActor public static func current() -> [ScreenArea] {
        // The main display's height decides the flip.
        let height = primaryHeight
        // Each screen.
        return NSScreen.screens.compactMap { screen in
            // Its number.
            guard let displayID = screen.displayID else { return nil }
            // Its notch or pill.
            let notch = NotchGeometry.resolve(for: screen, metrics: .standard).notchRect
            // Flipped.
            return ScreenArea(
                displayID: displayID, frame: flip(screen.frame, primaryHeight: height),
                visibleFrame: flip(screen.visibleFrame, primaryHeight: height),
                notch: flip(notch, primaryHeight: height))
        }
    }

    /// The main display's height, which both coordinate systems are measured from.
    @MainActor public static var primaryHeight: CGFloat {
        // AppKit lists the main display (the one with the menu bar) first.
        NSScreen.screens.first?.frame.height ?? 0
    }

    /// Turns a rectangle from one system into the other; doing it twice gives it back.
    /// - Parameters:
    ///   - rect: The rectangle.
    ///   - primaryHeight: The main display's height.
    public static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        // Same size; the top edge becomes the distance from the other side.
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// Turns a point from one system into the other.
    /// - Parameters:
    ///   - point: The point.
    ///   - primaryHeight: The main display's height.
    public static func flip(_ point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        // Only y changes.
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    /// The display a window is on: the one it overlaps most, or the nearest when it's on none.
    /// - Parameters:
    ///   - rect: The window's frame.
    ///   - areas: The displays.
    public static func area(for rect: CGRect, in areas: [ScreenArea]) -> ScreenArea? {
        // How much of the window is on a display.
        func overlap(_ area: ScreenArea) -> CGFloat {
            // The shared part.
            let shared = rect.intersection(area.frame)
            // Its size.
            return shared.isNull ? 0 : shared.width * shared.height
        }
        // The best one.
        let best = areas.max { overlap($0) < overlap($1) }
        // It overlaps.
        if let best, overlap(best) > 0 { return best }
        // Otherwise the nearest by center.
        return areas.min { distance($0.frame, rect) < distance($1.frame, rect) }
    }

    /// The display under a point.
    /// - Parameters:
    ///   - point: The point.
    ///   - areas: The displays.
    public static func area(at point: CGPoint, in areas: [ScreenArea]) -> ScreenArea? {
        // Insets by nothing, but counts the far edges too (the pointer can sit on them).
        areas.first { $0.frame.insetBy(dx: -0.5, dy: -0.5).contains(point) }
    }

    /// The distance between two rectangles' centers.
    /// - Parameters:
    ///   - first: One rectangle.
    ///   - second: The other.
    private static func distance(_ first: CGRect, _ second: CGRect) -> CGFloat {
        // Straight line.
        hypot(first.midX - second.midX, first.midY - second.midY)
    }
}
