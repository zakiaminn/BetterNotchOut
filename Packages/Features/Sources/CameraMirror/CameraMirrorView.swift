import AppKit
import NotchKit
import SwiftUI

/// The Mirror tab: the camera's picture while shown, or a button to allow the camera.
struct CameraMirrorView: View {
    /// What to show.
    let model: CameraMirrorModel
    /// The settings, for mirroring and shape.
    let settings: SettingsStore
    /// The camera's layer.
    let layer: CALayer?
    /// The tab came on screen.
    let onShow: @MainActor () -> Void
    /// The tab went away.
    let onHide: @MainActor () -> Void
    /// Asks for the camera.
    let onAllow: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tab.
    var body: some View {
        // Centered.
        Group {
            // Allowed.
            if model.permission == .granted, let layer {
                // The picture, clipped to the chosen shape.
                LayerView(layer: layer, mirrored: settings.value(CameraMirrorSettings.mirrored))
                    // A square for the circle, wider otherwise.
                    .aspectRatio(isCircle ? 1 : 4 / 3, contentMode: .fit)
                    // The shape.
                    .clipShape(isCircle ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: 14)))
            } else {
                // Why it's dark, and the way to fix it.
                VStack(spacing: 8) {
                    // A camera.
                    Image(systemName: "video.slash").font(.system(size: 26)).foregroundStyle(theme.secondary)
                    // Words.
                    Text(
                        model.permission == .denied
                            ? String(localized: "Camera access is off for BetterNotchOut.", bundle: .module)
                            : String(
                                localized: "The mirror needs your camera. It's on only while this tab is open.",
                                bundle: .module)
                    )
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary).multilineTextAlignment(.center)
                    // Ask.
                    Button(String(localized: "Allow Camera", bundle: .module), action: onAllow)
                }
            }
        }
        // Centered in the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Camera on while shown.
        .onAppear(perform: onShow)
        // Off when hidden.
        .onDisappear(perform: onHide)
    }

    /// Whether the circle shape is chosen.
    private var isCircle: Bool { settings.value(CameraMirrorSettings.shape) == "circle" }
}

/// Hosts a Core Animation layer in SwiftUI.
private struct LayerView: NSViewRepresentable {
    /// The layer.
    let layer: CALayer
    /// Flipped left to right.
    let mirrored: Bool

    /// Makes the host view.
    /// - Parameter context: SwiftUI's context.
    func makeNSView(context: Context) -> LayerHostView {
        // A view that keeps the layer sized to it.
        LayerHostView(hosted: layer)
    }

    /// Applies the mirroring.
    /// - Parameters:
    ///   - view: The host view.
    ///   - context: SwiftUI's context.
    func updateNSView(_ view: LayerHostView, context: Context) {
        // Flipped or not.
        view.mirrored = mirrored
    }
}

/// An NSView with a sublayer that follows its size.
private final class LayerHostView: NSView {
    /// The hosted layer.
    let hosted: CALayer
    /// Flipped left to right.
    var mirrored = true {
        // Re-applied.
        didSet { needsLayout = true }
    }

    /// Creates the view.
    /// - Parameter hosted: The layer to show.
    init(hosted: CALayer) {
        // Kept.
        self.hosted = hosted
        // No frame yet.
        super.init(frame: .zero)
        // Layer-backed.
        wantsLayer = true
        // Added.
        layer?.addSublayer(hosted)
    }

    /// Not used.
    /// - Parameter coder: Unused.
    required init?(coder: NSCoder) { nil }

    /// Keeps the layer the view's size, mirrored if wanted.
    override func layout() {
        // Superclass first.
        super.layout()
        // No implicit animation while resizing.
        CATransaction.begin()
        // Off.
        CATransaction.setDisableActions(true)
        // Full size (bounds and position, since a transform makes frame unreliable).
        hosted.bounds = bounds
        // Centered.
        hosted.position = CGPoint(x: bounds.midX, y: bounds.midY)
        // Mirrored around the middle, or as the camera sees.
        hosted.setAffineTransform(mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
        // Applied.
        CATransaction.commit()
    }
}
