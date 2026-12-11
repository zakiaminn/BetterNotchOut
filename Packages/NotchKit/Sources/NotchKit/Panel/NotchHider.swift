// AppKit provides the overlay windows and drawing.
import AppKit

/// Blacks out the menu-bar strip on notched displays and rounds the screen's corners (LOOK-12).
///
/// Each piece is a small borderless window that ignores the mouse, stays on every Space and is
/// left out of screen captures, so screenshots show the real screen. Nothing runs between display
/// or setting changes.
@MainActor
final class NotchHider {
    /// The black strips, one per notched display.
    private var strips: [NSWindow] = []
    /// The corner pieces, four per display.
    private var corners: [NSWindow] = []
    /// The last inputs, so repeated updates with the same values do nothing.
    private var lastSignature: [String] = []

    /// Rebuilds the overlays for the given displays and settings.
    /// - Parameters:
    ///   - screens: Each display and whether it has a camera housing.
    ///   - hideNotch: Whether to black out the menu-bar strip on notched displays.
    ///   - roundCorners: Whether to round every display's four corners.
    ///   - radius: The corner radius in points.
    func update(screens: [(screen: NSScreen, hasNotch: Bool)], hideNotch: Bool, roundCorners: Bool, radius: CGFloat) {
        // Describe the inputs so unchanged updates are skipped.
        let signature =
            screens.map { "\($0.screen.frame)|\($0.screen.safeAreaInsets.top)|\($0.hasNotch)" } + [
                "\(hideNotch)|\(roundCorners)|\(radius)"
            ]
        // Nothing changed.
        guard signature != lastSignature else { return }
        // Remember it.
        lastSignature = signature
        // Remove the old overlays.
        for window in strips + corners {
            // Take it off screen.
            window.orderOut(nil)
        }
        // Forget them.
        strips.removeAll()
        // Forget the corners too.
        corners.removeAll()
        // Build the new ones per display.
        for (screen, hasNotch) in screens {
            // The menu bar's height on a notched display is the camera housing's.
            let stripHeight = hideNotch && hasNotch ? screen.safeAreaInsets.top : 0
            // The strip, when wanted.
            if stripHeight > 0 {
                // Along the top edge.
                let frame = CGRect(
                    x: screen.frame.minX, y: screen.frame.maxY - stripHeight, width: screen.frame.width,
                    height: stripHeight)
                // Just under the menu bar, so its titles stay readable on top.
                let window = Self.overlay(frame: frame, level: Self.stripLevel, fullScreen: false, view: StripView())
                // Keep it.
                strips.append(window)
            }
            // The corners, when wanted.
            guard roundCorners else { continue }
            // The usable area: below the strip when there is one.
            let area = CGRect(
                x: screen.frame.minX, y: screen.frame.minY, width: screen.frame.width,
                height: screen.frame.height - stripHeight)
            // One piece per corner.
            for corner in ScreenCorner.allCases {
                // Its square in the area's corner.
                let frame = corner.square(in: area, radius: radius)
                // Above everything, including full-screen apps.
                let window = Self.overlay(
                    frame: frame, level: .screenSaver, fullScreen: true, view: CornerView(corner: corner))
                // Keep it.
                corners.append(window)
            }
        }
    }

    /// The strip's level: one below the menu bar, above the Dock and app windows.
    private static var stripLevel: NSWindow.Level {
        // Core Graphics' menu bar level minus one.
        NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
    }

    /// Makes one overlay window and puts it on screen.
    /// - Parameters:
    ///   - frame: Its frame.
    ///   - level: Its window level.
    ///   - fullScreen: Whether it also shows over full-screen apps.
    ///   - view: What it draws.
    private static func overlay(frame: CGRect, level: NSWindow.Level, fullScreen: Bool, view: NSView) -> NSWindow {
        // A borderless panel that never becomes key and keeps its frame over the menu bar.
        let window = OverlayPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Transparent outside what the view draws.
        window.isOpaque = false
        // No background of its own.
        window.backgroundColor = .clear
        // No shadow.
        window.hasShadow = false
        // Clicks go through to whatever is below.
        window.ignoresMouseEvents = true
        // Its level.
        window.level = level
        // Left out of screenshots and recordings.
        window.sharingType = .none
        // On every Space, still during Space changes, never in the window cycle.
        var behavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle]
        // Over full-screen apps too, when asked.
        if fullScreen { behavior.insert(.fullScreenAuxiliary) }
        // Apply.
        window.collectionBehavior = behavior
        // Not released when closed; this class owns it.
        window.isReleasedWhenClosed = false
        // What it draws.
        window.contentView = view
        // Show it without activating the app.
        window.orderFrontRegardless()
        // Hand it back.
        return window
    }
}

/// One corner of a display.
enum ScreenCorner: CaseIterable {
    /// Top left.
    case topLeft
    /// Top right.
    case topRight
    /// Bottom left.
    case bottomLeft
    /// Bottom right.
    case bottomRight

    /// The square a corner piece covers, in AppKit coordinates (y up).
    /// - Parameters:
    ///   - area: The area whose corner it is.
    ///   - radius: The corner radius.
    func square(in area: CGRect, radius: CGFloat) -> CGRect {
        // The left or right edge.
        let x = self == .topLeft || self == .bottomLeft ? area.minX : area.maxX - radius
        // The top or bottom edge (AppKit's y grows up).
        let y = self == .bottomLeft || self == .bottomRight ? area.minY : area.maxY - radius
        // The square.
        return CGRect(x: x, y: y, width: radius, height: radius)
    }
}

/// A panel that keeps exactly the frame it's given. A plain panel below the menu bar's level is
/// pushed down out of the menu bar by AppKit, which would put the strip under it instead of on it.
private final class OverlayPanel: NSPanel {
    /// Returns the frame unchanged.
    /// - Parameters:
    ///   - frameRect: The requested frame.
    ///   - screen: The screen AppKit would constrain it to (ignored).
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        // Keep exactly the frame we asked for.
        frameRect
    }
}

/// Draws solid black: the menu-bar strip.
private final class StripView: NSView {
    /// Fills the view with black.
    /// - Parameter dirtyRect: The area to redraw.
    override func draw(_ dirtyRect: NSRect) {
        // Black.
        NSColor.black.setFill()
        // Fill.
        dirtyRect.fill()
    }
}

/// Draws the black outside of a quarter circle, so the screen's corner looks rounded.
private final class CornerView: NSView {
    /// Which corner it draws.
    private let corner: ScreenCorner

    /// Creates a corner view.
    /// - Parameter corner: Which corner it draws.
    init(corner: ScreenCorner) {
        // Store the corner.
        self.corner = corner
        // No frame yet; the window sizes it.
        super.init(frame: .zero)
    }

    /// Not used: these views are made in code.
    /// - Parameter coder: Unused.
    required init?(coder: NSCoder) {
        // Never decoded.
        nil
    }

    /// Fills the square minus a quarter circle centered on the inner corner.
    /// - Parameter dirtyRect: The area to redraw.
    override func draw(_ dirtyRect: NSRect) {
        // The radius is the view's size.
        let radius = bounds.width
        // The circle's center: the corner of the square that faces the screen's middle.
        let center = CGPoint(
            x: corner == .topLeft || corner == .bottomLeft ? radius : 0,
            y: corner == .bottomLeft || corner == .bottomRight ? radius : 0)
        // The whole square.
        let path = NSBezierPath(rect: bounds)
        // Cut out the circle (even-odd keeps only the outside).
        path.appendOval(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        // Even-odd fill.
        path.windingRule = .evenOdd
        // Black.
        NSColor.black.setFill()
        // Fill.
        path.fill()
    }
}
