import AppKit
import SwiftUI

/// The thumbnail that appears in a screen corner after a screenshot. The file is already saved; the
/// buttons edit, copy, show or trash it. It stays while the pointer is over it, then goes.
@MainActor
enum ScreenshotPreview {
    /// What the buttons do.
    struct Actions {
        /// Opens the editor.
        let edit: @MainActor () -> Void
        /// Copies the file.
        let copy: @MainActor () -> Void
        /// Shows it in Finder.
        let reveal: @MainActor () -> Void
        /// Moves it to the Trash.
        let delete: @MainActor () -> Void
    }

    /// The preview on screen, if any.
    private static var panel: NSPanel?
    /// Hides it after the delay.
    private static var hideTask: Task<Void, Never>?

    /// Shows a preview, replacing one already up.
    /// - Parameters:
    ///   - image: The picture.
    ///   - url: The saved file.
    ///   - leading: Bottom left instead of bottom right.
    ///   - seconds: How long it stays without the pointer over it.
    ///   - actions: What the buttons do.
    static func show(image: CGImage, url: URL, leading: Bool, seconds: Double, actions: Actions) {
        // Only one at a time.
        hide()
        // The thumbnail's longest side.
        let longest: CGFloat = 200
        // Scaled to fit.
        let scale = min(longest / CGFloat(max(image.width, 1)), longest / CGFloat(max(image.height, 1)), 1)
        // At least a little room for the buttons.
        let size = CGSize(width: max(CGFloat(image.width) * scale, 150), height: max(CGFloat(image.height) * scale, 90))
        // A borderless panel that doesn't take focus.
        let preview = NSPanel(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: false)
        // Above normal windows.
        preview.level = .floating
        // On every Space.
        preview.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        // Rounded corners need a clear background.
        preview.backgroundColor = .clear
        // So the corners stay see-through.
        preview.isOpaque = false
        // A soft shadow.
        preview.hasShadow = true
        // Kept by this type.
        preview.isReleasedWhenClosed = false
        // The view.
        preview.contentView = NSHostingView(
            rootView: PreviewView(
                image: NSImage(cgImage: image, size: size), url: url, actions: actions,
                onHover: { inside in
                    // Wait while the pointer is over it; start again when it leaves.
                    if inside { hideTask?.cancel() } else { scheduleHide(after: seconds) }
                },
                onClose: { hide() }))
        // The screen with the pointer.
        let mouse = NSEvent.mouseLocation
        // That screen, or the main one.
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        // Its usable area.
        let visible = screen?.visibleFrame ?? .zero
        // A margin from the edges.
        let margin: CGFloat = 20
        // Bottom left or bottom right.
        let origin = CGPoint(
            x: leading ? visible.minX + margin : visible.maxX - size.width - margin, y: visible.minY + margin)
        // Placed.
        preview.setFrameOrigin(origin)
        // Shown without taking focus.
        preview.orderFrontRegardless()
        // Kept.
        panel = preview
        // Goes after the delay.
        scheduleHide(after: seconds)
    }

    /// Hides the preview after a delay.
    /// - Parameter seconds: The delay.
    private static func scheduleHide(after seconds: Double) {
        // Replace any earlier timer.
        hideTask?.cancel()
        // A new one.
        hideTask = Task {
            // Wait (cancelling ends it early).
            try? await Task.sleep(for: .seconds(max(1, seconds)))
            // Unless cancelled.
            guard !Task.isCancelled else { return }
            // Gone.
            hide()
        }
    }

    /// Removes the preview.
    static func hide() {
        // No timer.
        hideTask?.cancel()
        // Forget it.
        hideTask = nil
        // Off screen.
        panel?.orderOut(nil)
        // Let it go.
        panel = nil
    }
}

/// The preview's content: the picture with buttons over it on hover.
private struct PreviewView: View {
    /// The thumbnail.
    let image: NSImage
    /// The file.
    let url: URL
    /// The buttons' actions.
    let actions: ScreenshotPreview.Actions
    /// Called when the pointer enters or leaves.
    let onHover: @MainActor (Bool) -> Void
    /// Closes the preview.
    let onClose: @MainActor () -> Void
    /// Whether the pointer is over it.
    @State private var hovering = false

    /// The view.
    var body: some View {
        // The picture with the buttons on top.
        ZStack {
            // The picture.
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            // The buttons while hovered.
            if hovering {
                // A dark wash so they read.
                Color.black.opacity(0.35)
                // The buttons.
                VStack {
                    // Close at the top right.
                    HStack {
                        // Push it right.
                        Spacer()
                        // Close.
                        icon("xmark", label: String(localized: "Close", bundle: .module), action: onClose)
                    }
                    // Push the rest down.
                    Spacer()
                    // The actions.
                    HStack(spacing: 10) {
                        // Edit.
                        icon("pencil.tip.crop.circle", label: String(localized: "Edit", bundle: .module)) {
                            onClose()
                            actions.edit()
                        }
                        // Copy.
                        icon("doc.on.doc", label: String(localized: "Copy", bundle: .module)) { actions.copy() }
                        // Finder.
                        icon("folder", label: String(localized: "Show in Finder", bundle: .module)) {
                            onClose()
                            actions.reveal()
                        }
                        // Trash.
                        icon("trash", label: String(localized: "Move to Trash", bundle: .module)) {
                            onClose()
                            actions.delete()
                        }
                    }
                }
                // Inset from the edges.
                .padding(8)
            }
        }
        // Rounded.
        .clipShape(RoundedRectangle(cornerRadius: 10))
        // A thin edge.
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.3), lineWidth: 1))
        // Track the pointer.
        .onHover { inside in
            // Show the buttons.
            hovering = inside
            // Pause or restart the timer.
            onHover(inside)
        }
        // Drag the file into other apps.
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
    }

    /// A round white icon button.
    /// - Parameters:
    ///   - symbol: The icon.
    ///   - label: What it's read as.
    ///   - action: What it does.
    private func icon(_ symbol: String, label: String, action: @escaping @MainActor () -> Void) -> some View {
        // A plain button.
        Button(action: action) {
            // The icon.
            Image(systemName: symbol)
                // Small and bold.
                .font(.system(size: 12, weight: .semibold))
                // White.
                .foregroundStyle(.white)
                // A round tile.
                .frame(width: 26, height: 26).background(Circle().fill(Color.black.opacity(0.55)))
        }
        // No system chrome.
        .buttonStyle(.plain)
        // Read out.
        .accessibilityLabel(Text(label))
        // A tooltip.
        .help(label)
    }
}
