// AppKit provides NSVisualEffectView, the blur used before macOS 26.
import AppKit
// SwiftUI provides the view types.
import SwiftUI

/// The island's body: black, a custom fill, or glass, inside the island's outline (LOOK-03, LOOK-04).
///
/// The resting pill stays plain black unless the user asked it to match the panel; the panel and
/// popups use the custom look. `expansion` moves between the two, one frame at a time, so the
/// switch follows the island's own motion. Draws nothing that animates by itself, so a resting
/// island costs nothing to keep on screen.
public struct IslandBackground: View {
    /// The appearance settings.
    let theme: IslandTheme
    /// The outline to fill.
    let shape: IslandShape
    /// 0 for the resting or peeking pill, 1 for the open panel and popups; in between while moving.
    let expansion: Double

    /// Creates the background.
    /// - Parameters:
    ///   - theme: The appearance settings.
    ///   - shape: The outline to fill.
    ///   - expansion: 0 for the resting pill, 1 for the panel and popups.
    public init(theme: IslandTheme, shape: IslandShape, expansion: Double) {
        // Store the theme.
        self.theme = theme
        // Store the outline.
        self.shape = shape
        // Store the expansion.
        self.expansion = expansion
    }

    /// How much of the custom look shows, from 0 (plain black) to 1 (the full custom look).
    var customStrength: Double {
        // A pill that matches the panel always wears the custom look.
        if theme.pillMatchesPanel { return 1 }
        // Otherwise it follows the expansion; springs may overshoot, so clamp.
        return min(1, max(0, expansion))
    }

    /// Whether the custom fill is plain solid black, which only differs from the pill in opacity.
    var customIsBlack: Bool {
        // Solid material with the black fill style.
        theme.material == .solid && theme.fill.style == .black
    }

    /// The fill, material and optional edge.
    public var body: some View {
        // The custom look's share.
        let strength = customStrength
        // Layer the pieces.
        ZStack {
            // A black custom fill only changes its opacity, so it blends rather than crossfades.
            if customIsBlack {
                // Opaque black for the pill, the fill's opacity for the panel.
                shape.fill(IslandPalette.background.opacity(1 + (theme.fill.opacity - 1) * strength))
            } else {
                // The pill's plain black, fading out as the custom look comes in.
                if strength < 1 {
                    // Opaque black.
                    shape.fill(IslandPalette.background)
                        // Fades with the expansion.
                        .opacity(1 - strength)
                }
                // The custom look, fading in.
                if strength > 0 {
                    // Glass or a solid custom fill.
                    customFill
                        // Fades with the expansion.
                        .opacity(strength)
                }
            }
            // The highlighted edge (LOOK-03), part of the custom look.
            if theme.highlightsEdge && strength > 0 {
                // A thin light line just inside the outline.
                shape.stroke(Color.white.opacity(0.28), lineWidth: 1.5)
                    // Clipping keeps only the inner half of the stroke.
                    .clipShape(shape)
                    // Fade it in from the top, so no line runs along the screen's top edge.
                    .mask(
                        LinearGradient(
                            stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.35)],
                            startPoint: .top, endPoint: .bottom)
                    )
                    // Fades with the expansion.
                    .opacity(strength)
            }
        }
        // Fading the bottom edge applies to everything above (LOOK-04), as strongly as the custom look shows.
        .mask(BottomFadeMask(strength: theme.fill.fadesBottomEdge ? strength : 0))
    }

    /// The custom look that isn't plain black: glass, a color or a gradient.
    @ViewBuilder private var customFill: some View {
        // Glass carries its own tint.
        if theme.material == .glass {
            // Glass with the fill tinting it.
            GlassBody(theme: theme, shape: shape)
        } else {
            // A solid custom fill.
            FillLayer(fill: theme.fill, opacity: theme.fill.opacity)
                // Cut to the outline.
                .clipShape(shape)
        }
    }
}

/// A gradient mask that fades the bottom of the island out, or a plain opaque mask.
struct BottomFadeMask: View {
    /// How strongly to fade: 0 keeps everything opaque, 1 fades the bottom edge to a quarter.
    let strength: Double

    /// Opaque at the top, fading toward the bottom by the strength.
    var body: some View {
        // No fade at all: a plain opaque mask is cheapest.
        if strength <= 0 {
            // Fully opaque.
            Rectangle()
        } else {
            // Solid for the top 60 %, then fading out.
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0), .init(color: .black, location: 0.6),
                    .init(color: .black.opacity(1 - 0.75 * min(1, strength)), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
    }
}

/// The fill's color or gradient, unclipped.
struct FillLayer: View {
    /// The fill settings.
    let fill: IslandFill
    /// The opacity to draw at.
    let opacity: Double

    /// One color or a gradient.
    var body: some View {
        // Pick by style.
        Group {
            // Choose the drawing.
            switch fill.style {
            case .black:
                // Plain black.
                IslandPalette.background
            case .color:
                // One color.
                fill.primary.color
            case .linearGradient:
                // The direction from the angle.
                let points = fill.linearPoints
                // Two colors along the angle.
                LinearGradient(
                    colors: [fill.primary.color, fill.secondary.color], startPoint: points.start, endPoint: points.end)
            case .radialGradient:
                // From the top center outward, so the glow sits under the notch.
                RadialGradient(
                    colors: [fill.primary.color, fill.secondary.color], center: .top, startRadius: 0, endRadius: 320)
            }
        }
        // Apply the opacity.
        .opacity(opacity)
    }
}

/// Glass: Liquid Glass on macOS 26, a behind-window blur before that; tinted by the fill.
struct GlassBody: View {
    /// The appearance settings.
    let theme: IslandTheme
    /// The outline.
    let shape: IslandShape

    /// The fill's strength on top of the glass: opaque at 0 translucency, clear at 1.
    var tintOpacity: Double {
        // Translucency 1 lets everything through.
        (1 - theme.translucency) * theme.fill.opacity
    }

    /// The glass plus a tint.
    var body: some View {
        // Liquid Glass exists from macOS 26.
        if #available(macOS 26, *) {
            // Clear content carrying the glass, cut to the outline.
            Color.clear
                // The clear variant: the regular one is dimmed so far in dark appearance that the
                // translucency slider barely changes anything; the tint below sets the strength.
                .glassEffect(.clear, in: shape)
                // The fill on top, at the tint strength.
                .overlay {
                    // The user's colors.
                    FillLayer(fill: theme.fill, opacity: tintOpacity)
                        // Cut to the outline.
                        .clipShape(shape)
                }
        } else {
            // Older systems: the window server blurs whatever is behind the island.
            ZStack {
                // The blur, masked to the outline.
                BehindWindowBlur(shape: shape)
                // The fill on top, at the tint strength.
                FillLayer(fill: theme.fill, opacity: tintOpacity)
                    // Cut to the outline.
                    .clipShape(shape)
            }
        }
    }
}

/// An `NSVisualEffectView` that blurs what's behind the window, masked to the island's outline.
///
/// SwiftUI's own materials blend within the window, which is transparent here, so the blur has to
/// come from AppKit. The mask is drawn from the outline each time the view resizes.
struct BehindWindowBlur: NSViewRepresentable {
    /// The outline used as the mask.
    let shape: IslandShape

    /// Creates the effect view.
    /// - Parameter context: SwiftUI's context (unused).
    func makeNSView(context: Context) -> MaskedEffectView {
        // The AppKit view.
        let view = MaskedEffectView()
        // A dark, HUD-like blur.
        view.material = .hudWindow
        // Blur what's behind the window, not inside it.
        view.blendingMode = .behindWindow
        // Always active, even though our app is never frontmost.
        view.state = .active
        // Start with the current outline.
        view.shape = shape
        // Hand it to SwiftUI.
        return view
    }

    /// Passes a new outline to the view.
    /// - Parameters:
    ///   - nsView: The effect view.
    ///   - context: SwiftUI's context (unused).
    func updateNSView(_ nsView: MaskedEffectView, context: Context) {
        // The view redraws its mask when the outline changes.
        nsView.shape = shape
    }
}

/// An effect view whose mask image follows the island's outline and size.
final class MaskedEffectView: NSVisualEffectView {
    /// The outline; changing it redraws the mask.
    var shape: IslandShape? {
        // Redraw on change.
        didSet { updateMask() }
    }

    /// Redraws the mask when the view is resized.
    override func layout() {
        // Let AppKit lay out first.
        super.layout()
        // Then match the mask to the new size.
        updateMask()
    }

    /// Draws the outline into a mask image of the view's size.
    private func updateMask() {
        // Without an outline or a size there's nothing to mask.
        guard let shape, bounds.width > 0, bounds.height > 0 else { return }
        // The size to draw at.
        let size = bounds.size
        // A flipped image, so SwiftUI's top-left path coordinates draw the right way up.
        maskImage = NSImage(size: size, flipped: true) { rect in
            // The outline at this size.
            let path = shape.path(in: rect)
            // Fill it opaque; the mask uses alpha only.
            NSColor.black.setFill()
            // Draw through a Core Graphics path.
            NSGraphicsContext.current?.cgContext.addPath(path.cgPath)
            // Fill the added path.
            NSGraphicsContext.current?.cgContext.fillPath()
            // Drawing succeeded.
            return true
        }
    }
}
