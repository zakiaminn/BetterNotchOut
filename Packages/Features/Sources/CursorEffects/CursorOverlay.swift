import AppKit
import SwiftUI

/// How the effects look.
struct CursorStyle: Equatable {
    /// The halo, ripple and trail color.
    var color: Color
    /// Whether the halo shows.
    var halo: Bool
    /// Whether clicks ripple.
    var ripples: Bool
    /// Whether the trail shows.
    var trail: Bool
}

/// A click-through window covering one screen that draws the effects.
@MainActor
final class CursorOverlayPanel: NSPanel {
    /// The scene.
    private let scene: CursorScene
    /// The screen's top-left corner in global top-left points.
    private let origin: CGPoint

    /// Creates the overlay.
    /// - Parameters:
    ///   - screen: The screen it covers.
    ///   - primaryHeight: The primary screen's height, for flipping coordinates.
    ///   - scene: What to draw.
    ///   - style: How it looks.
    init(screen: NSScreen, primaryHeight: CGFloat, scene: CursorScene, style: CursorStyle) {
        // Kept.
        self.scene = scene
        // AppKit's bottom-left origin flipped to the event tap's top-left one.
        self.origin = CGPoint(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY)
        // Borderless and never active.
        super.init(
            contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above everything, including menus and the Dock.
        level = .screenSaver
        // On every Space and over full-screen apps.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        // Clicks go through.
        ignoresMouseEvents = true
        // See-through.
        backgroundColor = .clear
        // Not opaque.
        isOpaque = false
        // No shadow.
        hasShadow = false
        // Not released by closing.
        isReleasedWhenClosed = false
        // Exactly the screen.
        setFrame(screen.frame, display: false)
        // The drawing.
        apply(style)
    }

    /// Never takes keys.
    override var canBecomeKey: Bool { false }
    /// Never becomes main.
    override var canBecomeMain: Bool { false }

    /// Redraws with a new style, keeping the same view (the frames are paced by it).
    /// - Parameter style: The style.
    func apply(_ style: CursorStyle) {
        // The drawing.
        let canvas = CursorCanvas(scene: scene, origin: origin, style: style)
        // Updated in place.
        if let hosting = contentView as? NSHostingView<CursorCanvas> {
            // New style.
            hosting.rootView = canvas
        } else {
            // The first time.
            contentView = NSHostingView(rootView: canvas)
        }
    }
}

/// Draws the spotlight, trail, halo and ripples for one screen.
struct CursorCanvas: View {
    /// The scene.
    let scene: CursorScene
    /// The screen's top-left corner in global points.
    let origin: CGPoint
    /// How it looks.
    let style: CursorStyle

    /// The drawing.
    var body: some View {
        // Read here so the view redraws when it changes.
        let snapshot = scene.snapshot
        // Drawn.
        Canvas { context, size in
            // Global points to this screen's points.
            func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - origin.x, y: point.y - origin.y) }
            // The pointer on this screen, if it's here.
            let pointer = snapshot.pointer.map(local)
            // The spotlight.
            if snapshot.spotlight, let pointer {
                // The whole screen…
                var shade = Path(CGRect(origin: .zero, size: size))
                // …minus a circle around the pointer.
                shade.addEllipse(in: CGRect(x: pointer.x - 130, y: pointer.y - 130, width: 260, height: 260))
                // Darkened.
                context.fill(shade, with: .color(.black.opacity(0.55)), style: FillStyle(eoFill: true))
            }
            // The trail.
            if style.trail, snapshot.trail.count > 1 {
                // Each segment.
                for index in 1..<snapshot.trail.count {
                    // Its two ends.
                    let from = snapshot.trail[index - 1]
                    // The newer end.
                    let to = snapshot.trail[index]
                    // How fresh (1 new, 0 gone).
                    let freshness = max(0, 1 - (snapshot.now - to.time) / CursorScene.trailLife)
                    // The segment.
                    var segment = Path()
                    // Start.
                    segment.move(to: local(from.point))
                    // End.
                    segment.addLine(to: local(to.point))
                    // Thinner and fainter as it ages.
                    context.stroke(
                        segment, with: .color(style.color.opacity(0.8 * freshness)),
                        style: StrokeStyle(lineWidth: 2 + 6 * freshness, lineCap: .round))
                }
            }
            // The halo.
            if style.halo, let pointer {
                // A circle around the pointer.
                let circle = Path(ellipseIn: CGRect(x: pointer.x - 24, y: pointer.y - 24, width: 48, height: 48))
                // Soft fill.
                context.fill(circle, with: .color(style.color.opacity(0.28)))
                // Edge.
                context.stroke(circle, with: .color(style.color.opacity(0.7)), lineWidth: 2)
            }
            // The ripples.
            for ripple in snapshot.ripples {
                // How far along (0 to 1).
                let progress = min(1, max(0, (snapshot.now - ripple.start) / CursorScene.rippleLife))
                // Growing.
                let radius = 10 + 34 * progress
                // Where.
                let center = local(ripple.center)
                // The ring.
                let ring = Path(
                    ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                )
                // Right clicks in a second color.
                let color = ripple.isSecondary ? Color(red: 0.35, green: 0.6, blue: 1) : style.color
                // Fading as it grows.
                context.stroke(ring, with: .color(color.opacity(1 - progress)), lineWidth: 3)
            }
        }
        // Never takes part in hit testing.
        .allowsHitTesting(false)
    }
}
