import AppKit
import SystemBridge

/// What the person picked to capture.
public enum CaptureSelection: Equatable, Sendable {
    /// An area, in global points with the origin at the top left of the main display.
    case area(CGRect)
    /// One window.
    case window(CapturableWindow)
    /// A whole display, by its frame in global top-left points.
    case screen(CGRect)

    /// The selection's frame in global top-left points.
    public var frame: CGRect {
        // Each kind's frame.
        switch self {
        // The area itself.
        case .area(let rect): rect
        // The window's frame.
        case .window(let window): window.frame
        // The display's frame.
        case .screen(let rect): rect
        }
    }
}

/// How the picker starts.
public enum CapturePickerMode: Equatable, Sendable {
    /// Drag out an area (Space switches to windows).
    case area
    /// Click a window (Space switches to an area).
    case window
    /// Click a display.
    case screen
}

/// The picker's pure geometry, kept apart so it can be tested.
public enum CaptureGeometry {
    /// The rectangle between two drag points.
    /// - Parameters:
    ///   - start: Where the drag began.
    ///   - end: Where it is now.
    public static func rect(from start: CGPoint, to end: CGPoint) -> CGRect {
        // The smaller corner and the size, whichever way the drag went.
        CGRect(
            x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x),
            height: abs(end.y - start.y))
    }

    /// Turns an AppKit screen point (origin at the main display's bottom left) into a global top-left point.
    /// - Parameters:
    ///   - point: The AppKit point.
    ///   - mainHeight: The main display's height.
    public static func topLeft(_ point: CGPoint, mainHeight: CGFloat) -> CGPoint {
        // Flip the vertical axis.
        CGPoint(x: point.x, y: mainHeight - point.y)
    }

    /// Turns an AppKit screen rectangle into a global top-left one (and back: the flip is its own inverse).
    /// - Parameters:
    ///   - rect: The rectangle.
    ///   - mainHeight: The main display's height.
    public static func flipped(_ rect: CGRect, mainHeight: CGFloat) -> CGRect {
        // The top edge becomes the origin.
        CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    /// The front-most window under a point.
    /// - Parameters:
    ///   - point: The point in global top-left points.
    ///   - windows: Windows front to back.
    public static func window(at point: CGPoint, in windows: [CapturableWindow]) -> CapturableWindow? {
        // The first one that contains it is in front.
        windows.first { $0.frame.contains(point) }
    }

    /// Keeps a point inside a rectangle.
    /// - Parameters:
    ///   - point: The point.
    ///   - bounds: The rectangle.
    public static func clamp(_ point: CGPoint, to bounds: CGRect) -> CGPoint {
        // Each axis on its own.
        CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
    }
}

/// Full-screen overlays where the person drags out an area or clicks a window or display. One picker runs
/// at a time; starting another cancels the first.
@MainActor
public final class CapturePicker {
    /// The picker on screen, if any.
    private static var current: CapturePicker?

    /// The current way of picking.
    fileprivate var mode: CapturePickerMode
    /// Windows that can be picked, front to back.
    fileprivate let windows: [CapturableWindow]
    /// One overlay per display.
    private var overlays: [CapturePickerWindow] = []
    /// Who's waiting for the answer.
    private var continuation: CheckedContinuation<CaptureSelection?, Never>?
    /// The app that was in front, given focus back afterwards.
    private let previousApp: NSRunningApplication?
    /// Where a drag began, in global top-left points.
    fileprivate var dragStart: CGPoint?
    /// Where the drag is now.
    fileprivate var dragEnd: CGPoint?
    /// The display the drag is on, in global top-left points.
    fileprivate var dragBounds: CGRect?
    /// The pointer's place, in global top-left points.
    fileprivate var pointer: CGPoint?
    /// The main display's height, for flipping.
    fileprivate let mainHeight: CGFloat

    /// Shows the picker and waits for the person to pick or cancel.
    /// - Parameters:
    ///   - mode: How to start.
    ///   - windows: Windows that can be picked, front to back (`ScreenCapturing.windows()`).
    /// - Returns: The selection, or nil when cancelled.
    public static func pick(_ mode: CapturePickerMode, windows: [CapturableWindow] = []) async -> CaptureSelection? {
        // Cancel one already open.
        current?.finish(nil)
        // A new picker.
        let picker = CapturePicker(mode: mode, windows: windows)
        // It's the one on screen.
        current = picker
        // Wait for the answer.
        return await withCheckedContinuation { continuation in
            // Kept until it finishes.
            picker.continuation = continuation
            // Put it up.
            picker.show()
        }
    }

    /// Creates a picker.
    /// - Parameters:
    ///   - mode: How to start.
    ///   - windows: Pickable windows.
    private init(mode: CapturePickerMode, windows: [CapturableWindow]) {
        // Keep the mode.
        self.mode = mode
        // Keep the windows.
        self.windows = windows
        // The app in front now.
        previousApp = NSWorkspace.shared.frontmostApplication
        // The main display is the first screen.
        mainHeight = NSScreen.screens.first?.frame.height ?? 0
    }

    /// Puts an overlay on every display and takes focus so Escape and Space work.
    private func show() {
        // One per display.
        for screen in NSScreen.screens {
            // A borderless window covering it.
            let window = CapturePickerWindow(
                contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            // Above menus and the Dock.
            window.level = .screenSaver
            // On every Space, and over full-screen apps.
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            // See-through apart from what's drawn.
            window.isOpaque = false
            // No background of its own.
            window.backgroundColor = .clear
            // No shadow around the overlay.
            window.hasShadow = false
            // Kept until closed by the picker.
            window.isReleasedWhenClosed = false
            // The drawing and input view.
            let view = CapturePickerView(frame: CGRect(origin: .zero, size: screen.frame.size))
            // It reads the picker's state.
            view.picker = self
            // The display's frame, to place drawings.
            view.screenFrame = screen.frame
            // Put it in.
            window.contentView = view
            // Pointer moves arrive without a click.
            window.acceptsMouseMovedEvents = true
            // Keep it.
            overlays.append(window)
        }
        // Show each.
        for window in overlays { window.orderFrontRegardless() }
        // The one under the pointer takes the keys.
        let mouse = NSEvent.mouseLocation
        // That display's overlay, or the first.
        let keyWindow = overlays.first { $0.frame.contains(mouse) } ?? overlays.first
        // Keys go there, once the app is active.
        keyWindow?.makeKey()
        // It has no Dock icon and another app is in front, so it has to ask for the keyboard.
        if let keyWindow { WindowFront.shared.takeKeyboard(for: keyWindow, as: "Capture") }
        // Its view handles them.
        keyWindow?.makeFirstResponder(keyWindow?.contentView)
        // Start with the pointer's place.
        pointer = CaptureGeometry.topLeft(mouse, mainHeight: mainHeight)
        // The crosshair.
        NSCursor.crosshair.set()
        // Draw.
        redraw()
    }

    /// Ends the picker with an answer.
    /// - Parameter selection: What was picked, or nil when cancelled.
    fileprivate func finish(_ selection: CaptureSelection?) {
        // Close every overlay.
        for window in overlays {
            // Nobody asks for the keyboard for it any more.
            WindowFront.shared.stopAsking(for: window)
            // Gone.
            window.orderOut(nil)
        }
        // Let them go.
        overlays.removeAll()
        // The normal pointer.
        NSCursor.arrow.set()
        // Give focus back to the app that had it.
        if let previousApp { WindowFront.shared.giveKeyboard(to: previousApp.processIdentifier) }
        // No longer on screen.
        if Self.current === self { Self.current = nil }
        // Answer once.
        continuation?.resume(returning: selection)
        // Never twice.
        continuation = nil
    }

    /// Redraws every overlay.
    fileprivate func redraw() {
        // Each display's view.
        for window in overlays { window.contentView?.needsDisplay = true }
    }

    /// The window under the pointer, in window mode.
    fileprivate var hoveredWindow: CapturableWindow? {
        // Only when picking windows.
        guard mode == .window, let pointer else { return nil }
        // The front-most one there.
        return CaptureGeometry.window(at: pointer, in: windows)
    }

    /// The display under the pointer, in screen mode, in global top-left points.
    fileprivate var hoveredScreen: CGRect? {
        // Only when picking displays.
        guard mode == .screen, let pointer else { return nil }
        // Each display's frame, flipped.
        let frames = NSScreen.screens.map { CaptureGeometry.flipped($0.frame, mainHeight: mainHeight) }
        // The one under the pointer.
        return frames.first { $0.contains(pointer) }
    }

    /// The area being dragged out, in global top-left points.
    fileprivate var dragRect: CGRect? {
        // Only during a drag.
        guard let dragStart, let dragEnd else { return nil }
        // Between the two points.
        return CaptureGeometry.rect(from: dragStart, to: dragEnd)
    }

    /// What to highlight now, in global top-left points.
    fileprivate var highlight: CGRect? {
        // Each mode's highlight.
        switch mode {
        // The dragged area.
        case .area: dragRect
        // The hovered window.
        case .window: hoveredWindow?.frame
        // The hovered display.
        case .screen: hoveredScreen
        }
    }

    /// Handles a key.
    /// - Parameter code: The key code.
    fileprivate func key(_ code: UInt16) {
        // Escape cancels.
        if code == 53 { finish(nil) }
        // Space switches between an area and windows.
        if code == 49, mode != .screen {
            // The other one.
            mode = mode == .area ? .window : .area
            // Drop a half-made drag.
            dragStart = nil
            // And its end.
            dragEnd = nil
            // Show it.
            redraw()
        }
    }

    /// Handles the pointer going down.
    /// - Parameters:
    ///   - point: Where, in global top-left points.
    ///   - bounds: The display it's on, in global top-left points.
    fileprivate func mouseDown(at point: CGPoint, on bounds: CGRect) {
        // Remember the place.
        pointer = point
        // Only an area drag starts here.
        guard mode == .area else { return }
        // Its start.
        dragStart = point
        // And end, for now.
        dragEnd = point
        // The drag stays on this display.
        dragBounds = bounds
        // Show it.
        redraw()
    }

    /// Handles the pointer moving, with or without a button down.
    /// - Parameter point: Where, in global top-left points.
    fileprivate func mouseMoved(to point: CGPoint) {
        // Remember the place.
        pointer = point
        // Mid-drag: move the end, kept on the drag's display.
        if dragStart != nil, let dragBounds { dragEnd = CaptureGeometry.clamp(point, to: dragBounds) }
        // Show it.
        redraw()
    }

    /// Handles the pointer going up: finishes a drag or a click.
    /// - Parameter point: Where, in global top-left points.
    fileprivate func mouseUp(at point: CGPoint) {
        // Remember the place.
        pointer = point
        // Each mode's answer.
        switch mode {
        // An area big enough to mean it.
        case .area:
            // The dragged area.
            guard let rect = dragRect, rect.width >= 4, rect.height >= 4 else {
                // A click: start over.
                dragStart = nil
                // And its end.
                dragEnd = nil
                // Show it.
                redraw()
                // Still picking.
                return
            }
            // Done.
            finish(.area(rect.integral))
        // The window under the pointer, if any.
        case .window:
            // Done when there is one.
            if let window = hoveredWindow { finish(.window(window)) }
        // The display under the pointer.
        case .screen:
            // Done when there is one.
            if let screen = hoveredScreen { finish(.screen(screen)) }
        }
    }
}

/// The overlay window: borderless but able to take keys.
private final class CapturePickerWindow: NSWindow {
    /// Takes keys so Escape and Space reach the view.
    override var canBecomeKey: Bool {
        // Always.
        true
    }
}

/// Draws the dimmed screen, the highlight and the hint, and passes input to the picker.
private final class CapturePickerView: NSView {
    /// The picker it shows.
    weak var picker: CapturePicker?
    /// This display's frame in AppKit coordinates.
    var screenFrame: CGRect = .zero

    /// Takes keys.
    override var acceptsFirstResponder: Bool {
        // Always.
        true
    }

    /// The first click on an inactive overlay still counts.
    /// - Parameter event: The click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Yes.
        true
    }

    /// The crosshair over the whole overlay.
    override func resetCursorRects() {
        // Everywhere.
        addCursorRect(bounds, cursor: .crosshair)
    }

    /// The event's place in global top-left points.
    /// - Parameter event: A mouse event.
    private func globalPoint(_ event: NSEvent) -> CGPoint {
        // In AppKit screen coordinates.
        let screenPoint = CGPoint(
            x: screenFrame.minX + event.locationInWindow.x, y: screenFrame.minY + event.locationInWindow.y)
        // Flipped.
        return CaptureGeometry.topLeft(screenPoint, mainHeight: picker?.mainHeight ?? 0)
    }

    /// This display's frame in global top-left points.
    private var globalBounds: CGRect {
        // Flipped.
        CaptureGeometry.flipped(screenFrame, mainHeight: picker?.mainHeight ?? 0)
    }

    /// A press.
    /// - Parameter event: The click.
    override func mouseDown(with event: NSEvent) {
        // Hand it on.
        picker?.mouseDown(at: globalPoint(event), on: globalBounds)
    }

    /// A drag.
    /// - Parameter event: The drag.
    override func mouseDragged(with event: NSEvent) {
        // Hand it on.
        picker?.mouseMoved(to: globalPoint(event))
    }

    /// A move.
    /// - Parameter event: The move.
    override func mouseMoved(with event: NSEvent) {
        // Hand it on.
        picker?.mouseMoved(to: globalPoint(event))
    }

    /// A release.
    /// - Parameter event: The release.
    override func mouseUp(with event: NSEvent) {
        // Hand it on.
        picker?.mouseUp(at: globalPoint(event))
    }

    /// A right click cancels, like Escape.
    /// - Parameter event: The click.
    override func rightMouseDown(with event: NSEvent) {
        // Cancel.
        picker?.key(53)
    }

    /// A key.
    /// - Parameter event: The key.
    override func keyDown(with event: NSEvent) {
        // Hand it on.
        picker?.key(event.keyCode)
    }

    /// Turns a global top-left rectangle into this view's coordinates.
    /// - Parameter rect: The rectangle.
    private func local(_ rect: CGRect) -> CGRect {
        // Back to AppKit screen coordinates.
        let screenRect = CaptureGeometry.flipped(rect, mainHeight: picker?.mainHeight ?? 0)
        // Relative to this display.
        return screenRect.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    /// Draws the overlay.
    /// - Parameter dirtyRect: The part to draw.
    override func draw(_ dirtyRect: NSRect) {
        // Nothing without a picker.
        guard let picker else { return }
        // The highlight here, if it touches this display.
        let highlight = picker.highlight.map(local).flatMap { $0.intersects(bounds) ? $0 : nil }
        // A light dim over everything else.
        let dim = NSBezierPath(rect: bounds)
        // Cut the highlight out of the dim.
        if let highlight, picker.mode == .area {
            // Even-odd fill leaves the hole clear.
            dim.appendRect(highlight)
            // So the hole isn't filled.
            dim.windingRule = .evenOdd
        }
        // The dim color.
        NSColor.black.withAlphaComponent(0.25).setFill()
        // Fill it.
        dim.fill()
        // The highlight's own look.
        if let highlight {
            // Windows and displays get a tint.
            if picker.mode != .area {
                // A light accent fill.
                NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
                // Over it.
                highlight.fill()
            }
            // A thin outline.
            let outline = NSBezierPath(rect: highlight.insetBy(dx: 0.5, dy: 0.5))
            // One point wide.
            outline.lineWidth = 1
            // White shows on most backgrounds.
            NSColor.white.withAlphaComponent(0.9).setStroke()
            // Draw it.
            outline.stroke()
            // The size, for an area.
            if picker.mode == .area { drawSize(of: highlight) }
        }
        // The hint on the display under the pointer.
        if let pointer = picker.pointer, globalBounds.contains(pointer) { drawHint(for: picker.mode) }
    }

    /// Draws an area's size beside it.
    /// - Parameter rect: The area in view coordinates.
    private func drawSize(of rect: CGRect) {
        // Width × height in points.
        let text = "\(Int(rect.width)) × \(Int(rect.height))" as NSString
        // Small white monospaced digits.
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white,
        ]
        // The text's size.
        let size = text.size(withAttributes: attributes)
        // Below the area's bottom right, or inside when there's no room.
        let origin = CGPoint(
            x: rect.maxX - size.width - 8,
            y: rect.minY - size.height - 10 >= 0 ? rect.minY - size.height - 10 : rect.minY + 6)
        // A dark pill behind it.
        let pill = NSBezierPath(
            roundedRect: CGRect(origin: origin, size: size).insetBy(dx: -6, dy: -3), xRadius: 5, yRadius: 5)
        // Mostly opaque black.
        NSColor.black.withAlphaComponent(0.7).setFill()
        // Fill it.
        pill.fill()
        // The text on top.
        text.draw(at: origin, withAttributes: attributes)
    }

    /// Draws a short hint at the top of the display.
    /// - Parameter mode: The way of picking.
    private func drawHint(for mode: CapturePickerMode) {
        // Each mode's words.
        let text: String
        // Choose them.
        switch mode {
        // Dragging.
        case .area:
            text = String(localized: "Drag to capture an area · Space for windows · Esc to cancel", bundle: .texts)
        // Clicking windows.
        case .window:
            text = String(localized: "Click a window · Space to drag an area · Esc to cancel", bundle: .texts)
        // Clicking displays.
        case .screen: text = String(localized: "Click a display to capture it · Esc to cancel", bundle: .texts)
        }
        // Small white text.
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white,
        ]
        // As an NSString to draw.
        let string = text as NSString
        // Its size.
        let size = string.size(withAttributes: attributes)
        // Centered, below the menu bar and notch.
        let origin = CGPoint(x: bounds.midX - size.width / 2, y: bounds.maxY - 64)
        // A dark pill behind it.
        let pill = NSBezierPath(
            roundedRect: CGRect(origin: origin, size: size).insetBy(dx: -12, dy: -6), xRadius: 10, yRadius: 10)
        // Mostly opaque black.
        NSColor.black.withAlphaComponent(0.7).setFill()
        // Fill it.
        pill.fill()
        // The text on top.
        string.draw(at: origin, withAttributes: attributes)
    }
}
