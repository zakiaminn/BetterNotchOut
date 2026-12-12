// AppKit provides the overlay window.
import AppKit
// NotchKit converts screen coordinates.
import NotchKit

/// Shows where a dragged window will land.
@MainActor
protocol SnapPreviewing: AnyObject {
    /// Shows the outline at a frame, or hides it.
    /// - Parameter frame: The frame in global top-left points, or nil to hide it.
    func show(_ frame: CGRect?)
}

/// A translucent rounded rectangle above other apps' windows. The window exists only while a
/// dragged window is over a tile.
@MainActor
final class SnapPreviewPanel: SnapPreviewing {
    /// The overlay, while shown.
    private var panel: NSPanel?

    /// Creates a hidden preview.
    init() {}

    /// Shows the outline at a frame, or hides it.
    /// - Parameter frame: The frame in global top-left points, or nil to hide it.
    func show(_ frame: CGRect?) {
        // Nothing to show.
        guard let frame else {
            // Off screen.
            panel?.orderOut(nil)
            // Released.
            panel = nil
            // Done.
            return
        }
        // Made on first use.
        let panel = panel ?? Self.makePanel()
        // Kept while shown.
        self.panel = panel
        // In AppKit's points, a little inside the zone so neighbouring edges stay visible.
        let place = ScreenMap.flip(frame, primaryHeight: ScreenMap.primaryHeight).insetBy(dx: 4, dy: 4)
        // Moved.
        panel.setFrame(place, display: true)
        // Shown without taking focus.
        panel.orderFrontRegardless()
    }

    /// Makes the overlay.
    private static func makePanel() -> NSPanel {
        // A bare window that never activates the app.
        let panel = NSPanel(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above normal windows, below the island.
        panel.level = .floating
        // On every Space, also over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        // Only a picture.
        panel.ignoresMouseEvents = true
        // See-through.
        panel.backgroundColor = .clear
        // Not a solid window.
        panel.isOpaque = false
        // No shadow around glass.
        panel.hasShadow = false
        // Kept by the reference above, not by AppKit.
        panel.isReleasedWhenClosed = false
        // The picture.
        let view = NSView()
        // Drawn by a layer.
        view.wantsLayer = true
        // Tinted with the user's accent color.
        view.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.22).cgColor
        // A clear edge.
        view.layer?.borderColor = NSColor.controlAccentColor.withAlphaComponent(0.85).cgColor
        // Two points wide.
        view.layer?.borderWidth = 2
        // Like a window's corners.
        view.layer?.cornerRadius = 12
        // Smooth corners.
        view.layer?.cornerCurve = .continuous
        // In the window.
        panel.contentView = view
        // Ready.
        return panel
    }
}
