// AppKit provides screens and windows.
import AppKit
// Metal draws the bright dot.
import Metal
// QuartzCore provides the layer it's drawn in.
import QuartzCore

/// A screen that can show more than plain white.
struct BrightScreen: Equatable, Sendable {
    /// Its display ID.
    let id: CGDirectDisplayID
    /// How many times brighter than plain white it can go right now; 1 until something asks for it.
    let headroom: Double
    /// The most it could ever be; it changes with the display's preset.
    let ceiling: Double

    /// The least that counts as room above white; anything smaller can't be seen.
    static let leastRoom = 1.05

    /// Whether it can go brighter right now.
    var hasRoom: Bool {
        // Enough to be seen.
        headroom > Self.leastRoom
    }
}

/// Asks screens for their extra brightness.
@MainActor
protocol BrightRange: AnyObject {
    /// The screens that could go brighter, with what they allow right now.
    func screens() -> [BrightScreen]
    /// Keeps asking for the extra brightness; called again and again while it's wanted.
    func hold()
    /// Stops asking.
    func release()
}

/// The real screens.
///
/// macOS gives a screen its extra brightness only while something brighter than white is on it, so
/// this shows a dot of one pixel in a corner.
@MainActor
final class ScreenBrightRange: BrightRange {
    /// One screen's dot.
    private struct Dot {
        /// Its window.
        let window: NSPanel
        /// What it's drawn in.
        let layer: CAMetalLayer
    }

    /// The graphics processor, found when it's first needed.
    private lazy var queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()
    /// The dots by display.
    private var dots: [CGDirectDisplayID: Dot] = [:]

    /// Creates the range; nothing is shown yet.
    init() {}

    /// The screens that could go brighter, with what they allow right now.
    func screens() -> [BrightScreen] {
        // Only those with room above white.
        Self.capable().map { id, screen in
            // As of now.
            BrightScreen(
                id: id, headroom: screen.maximumExtendedDynamicRangeColorComponentValue,
                ceiling: screen.maximumPotentialExtendedDynamicRangeColorComponentValue)
        }
    }

    /// Shows the dots, and draws them again so macOS doesn't take the brightness back.
    func hold() {
        // Every screen that can.
        let screens = Self.capable()
        // Screens that went away.
        for id in dots.keys where !screens.contains(where: { $0.0 == id }) {
            // Their dot too.
            dots.removeValue(forKey: id)?.window.orderOut(nil)
        }
        // Each screen.
        for (id, screen) in screens {
            // New.
            if dots[id] == nil { dots[id] = makeDot(on: screen) }
            // Drawn.
            if let dot = dots[id] { draw(dot) }
        }
    }

    /// Takes the dots away.
    func release() {
        // Each one.
        for dot in dots.values { dot.window.orderOut(nil) }
        // Gone.
        dots = [:]
    }

    /// The screens that could go brighter, by display.
    private static func capable() -> [(CGDirectDisplayID, NSScreen)] {
        // Each screen.
        NSScreen.screens.compactMap { screen in
            // macOS's number for it, and room above white.
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                screen.maximumPotentialExtendedDynamicRangeColorComponentValue > BrightScreen.leastRoom
            else { return nil }
            // It can.
            return (id, screen)
        }
    }

    /// Makes one screen's dot.
    /// - Parameter screen: The screen.
    private func makeDot(on screen: NSScreen) -> Dot? {
        // Without a graphics processor there's nothing to draw with.
        guard let device = queue?.device else { return nil }
        // One point in the top left corner.
        let frame = NSRect(x: screen.frame.minX, y: screen.frame.maxY - 1, width: 1, height: 1)
        // Borderless and never active.
        let panel = NSPanel(
            contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above everything, or it wouldn't count.
        panel.level = .screenSaver
        // On every Space and over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Clicks go through.
        panel.ignoresMouseEvents = true
        // No shadow.
        panel.hasShadow = false
        // Kept by us.
        panel.isReleasedWhenClosed = false
        // Not in screenshots.
        panel.sharingType = .none
        // The layer.
        let layer = CAMetalLayer()
        // Drawn by the graphics processor.
        layer.device = device
        // Numbers above 1 need more room than plain colors.
        layer.pixelFormat = .rgba16Float
        // This is what asks for the brightness.
        layer.wantsExtendedDynamicRangeContent = true
        // Where 1 is plain white.
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        // One pixel.
        layer.drawableSize = CGSize(width: 1, height: 1)
        // A view that's only the layer.
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 1, height: 1))
        // Ours.
        view.layer = layer
        // Not AppKit's.
        view.wantsLayer = true
        // In the window.
        panel.contentView = view
        // Shown without taking the keyboard.
        panel.orderFrontRegardless()
        // Both.
        return Dot(window: panel, layer: layer)
    }

    /// Draws a dot: twice as bright as white.
    /// - Parameter dot: The dot.
    private func draw(_ dot: Dot) {
        // Something to draw on.
        guard let drawable = dot.layer.nextDrawable(), let buffer = queue?.makeCommandBuffer() else { return }
        // Only cleared.
        let pass = MTLRenderPassDescriptor()
        // The one pixel.
        pass.colorAttachments[0].texture = drawable.texture
        // Filled.
        pass.colorAttachments[0].loadAction = .clear
        // Twice white.
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 2, green: 2, blue: 2, alpha: 1)
        // Kept.
        pass.colorAttachments[0].storeAction = .store
        // Clearing needs no drawing.
        buffer.makeRenderCommandEncoder(descriptor: pass)?.endEncoding()
        // On screen.
        buffer.present(drawable)
        // Off it goes.
        buffer.commit()
    }
}
