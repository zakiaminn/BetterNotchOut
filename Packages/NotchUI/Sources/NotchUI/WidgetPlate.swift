// AppKit provides NSVisualEffectView, the glass before macOS 26.
import AppKit
// SwiftUI provides the shapes and the glass effect.
import SwiftUI

/// What's behind a widget on the lock screen or on the desktop.
public enum WidgetPlateStyle: String, CaseIterable, Sendable {
    /// Glass, with a dark tint so white text can be read on any wallpaper.
    case glass
    /// A flat dark fill.
    case solid
    /// Nothing: only the text, with a shadow.
    case none
}

/// The background of one widget. It never moves, so it costs nothing after it's drawn once.
public struct WidgetPlate: View {
    /// Which background.
    let style: WidgetPlateStyle
    /// How round the corners are, in points.
    let cornerRadius: CGFloat

    /// Creates a background.
    /// - Parameters:
    ///   - style: Which background.
    ///   - cornerRadius: How round the corners are, in points.
    public init(style: WidgetPlateStyle, cornerRadius: CGFloat = 20) {
        // Which one.
        self.style = style
        // How round.
        self.cornerRadius = cornerRadius
    }

    /// The outline all of them share.
    private var shape: RoundedRectangle {
        // Round like the system's own widgets.
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
    }

    /// Glass, dark or nothing.
    public var body: some View {
        // One each.
        switch style {
        // See-through.
        case .glass:
            // The system's glass where there is one.
            if #available(macOS 26, *) {
                // The glass, then a tint that keeps white text readable.
                Color.clear.glassEffect(.regular, in: shape).overlay(shape.fill(.black.opacity(0.28)))
            } else {
                // The blur every macOS has, with the same tint.
                PlateBlur(cornerRadius: cornerRadius).overlay(shape.fill(.black.opacity(0.28)))
            }
        // Flat.
        case .solid:
            // Almost black, with a hairline so it doesn't sink into a dark wallpaper.
            shape.fill(Color(white: 0.09)).overlay(shape.strokeBorder(.white.opacity(0.08), lineWidth: 1))
        // Nothing at all.
        case .none:
            // Takes the room and no more.
            Color.clear
        }
    }
}

/// A blur of what's behind the window, cut to a rounded rectangle, for macOS before 26.
private struct PlateBlur: NSViewRepresentable {
    /// How round the corners are, in points.
    let cornerRadius: CGFloat

    /// Creates the blur.
    func makeNSView(context: Context) -> NSVisualEffectView {
        // The system's blur.
        let view = NSVisualEffectView()
        // The dark one used for things that float.
        view.material = .hudWindow
        // Of the desktop, not of our own window.
        view.blendingMode = .behindWindow
        // Even when another app is in front, which is always.
        view.state = .active
        // Cut out.
        view.maskImage = Self.mask(cornerRadius)
        // Ready.
        return view
    }

    /// Follows the corners.
    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        // Cut out anew.
        view.maskImage = Self.mask(cornerRadius)
    }

    /// A small picture of a rounded rectangle that stretches to any size.
    /// - Parameter radius: How round, in points.
    private static func mask(_ radius: CGFloat) -> NSImage {
        // Two corners and one point between them.
        let side = radius * 2 + 1
        // Drawn when it's needed.
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            // Only the shape matters.
            NSColor.black.setFill()
            // The rounded rectangle.
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            // Drawn.
            return true
        }
        // The corners keep their size.
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        // The middle grows.
        image.resizingMode = .stretch
        // Ready.
        return image
    }
}

extension View {
    /// Puts a widget's background behind this view, and a shadow under its text when there is none.
    /// - Parameters:
    ///   - style: Which background.
    ///   - cornerRadius: How round the corners are, in points.
    public func widgetPlate(_ style: WidgetPlateStyle, cornerRadius: CGFloat = 20) -> some View {
        // Text on a bare wallpaper needs something to stand on.
        shadow(color: style == .none ? .black.opacity(0.55) : .clear, radius: 4, y: 1)
            // Then the plate.
            .background(WidgetPlate(style: style, cornerRadius: cornerRadius))
    }
}
