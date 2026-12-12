// AppKit provides the windows.
import AppKit
// SwiftUI draws the glow.
import SwiftUI

/// Lights up the edges of the screens for a moment.
@MainActor
protocol ScreenGlowing: AnyObject {
    /// Glows once.
    /// - Parameter color: The color.
    func glow(_ color: Color)
    /// Ends a glow early.
    func cancel()
}

/// A soft light along every screen's edges, in windows clicks go through. The windows exist only
/// while it glows.
@MainActor
final class ScreenGlow: ScreenGlowing {
    /// How long one glow takes.
    static let length: Duration = .milliseconds(2400)
    /// The windows while it glows.
    private var windows: [NSPanel] = []
    /// Puts them away.
    private var ending: Task<Void, Never>?

    /// Creates a glow that's dark.
    init() {}

    /// Glows once.
    /// - Parameter color: The color.
    func glow(_ color: Color) {
        // The last one is over.
        cancel()
        // Each screen.
        windows = NSScreen.screens.map { screen in
            // Borderless and never active.
            let panel = NSPanel(
                contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
                defer: false)
            // Above everything.
            panel.level = .screenSaver
            // On every Space and over full-screen apps.
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            // Clicks go through.
            panel.ignoresMouseEvents = true
            // See-through.
            panel.isOpaque = false
            // Nothing behind the glow.
            panel.backgroundColor = .clear
            // No shadow.
            panel.hasShadow = false
            // Kept by us.
            panel.isReleasedWhenClosed = false
            // The light.
            panel.contentView = NSHostingView(rootView: GlowView(color: color))
            // Exactly the screen.
            panel.setFrame(screen.frame, display: false)
            // Shown without taking the keyboard.
            panel.orderFrontRegardless()
            // Kept.
            return panel
        }
        // Gone after a moment.
        ending = Task { @MainActor [weak self] in
            // The light fades by then.
            try? await Task.sleep(for: Self.length)
            // Not if a new one began.
            guard !Task.isCancelled else { return }
            // Away.
            self?.cancel()
        }
    }

    /// Ends a glow early.
    func cancel() {
        // Nothing to wait for.
        ending?.cancel()
        // Forgotten.
        ending = nil
        // Each window.
        for window in windows { window.orderOut(nil) }
        // Gone.
        windows = []
    }
}

/// The light: a blurred frame that comes and goes.
private struct GlowView: View {
    /// The color.
    let color: Color
    /// Whether it's lit.
    @State private var isLit = false

    /// The frame.
    var body: some View {
        // Along the edges.
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            // A wide line, half of it off the screen.
            .strokeBorder(color, lineWidth: 18)
            // Soft.
            .blur(radius: 22)
            // Nothing in the middle.
            .opacity(isLit ? 0.9 : 0)
            // Comes up, then fades.
            .task {
                // Up.
                withAnimation(.easeOut(duration: 0.5)) { isLit = true }
                // A moment.
                try? await Task.sleep(for: .milliseconds(1100))
                // Down.
                withAnimation(.easeIn(duration: 0.8)) { isLit = false }
            }
            // Nothing to read.
            .accessibilityHidden(true)
    }
}
