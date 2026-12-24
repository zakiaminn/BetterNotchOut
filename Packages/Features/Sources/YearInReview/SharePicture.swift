// AppKit provides the pasteboard and the save panel.
import AppKit
// Core Transferable hands the picture to the share menu.
import CoreTransferable
// NotchKit provides the feature protocol.
import NotchKit
// SwiftUI draws the pictures.
import SwiftUI
// The picture's type.
import UniformTypeIdentifiers

/// A picture that's drawn when somebody wants it. Nothing leaves the Mac until the user shares it.
struct SharePicture: Transferable {
    /// The file's name, without its ending.
    let name: String
    /// Draws it.
    let draw: @MainActor @Sendable () -> Data?

    /// As a PNG with its name.
    static var transferRepresentation: some TransferRepresentation {
        // Drawn on the main thread, when it's asked for.
        DataRepresentation(exportedContentType: .png) { picture in
            // Nothing to share when it can't be drawn.
            guard let data = await picture.draw() else { throw CocoaError(.fileWriteUnknown) }
            // The file.
            return data
        }
        // Named.
        .suggestedFileName { $0.name + ".png" }
    }

    /// Draws a view into a PNG with twice as many pixels as points.
    /// - Parameters:
    ///   - view: What to draw.
    ///   - size: How large, in points.
    @MainActor static func png(of view: some View, size: CGSize) -> Data? {
        // The direction doesn't come by itself outside a window.
        let isRightToLeft = NSApplication.shared.userInterfaceLayoutDirection == .rightToLeft
        // The view at its size.
        let renderer = ImageRenderer(
            content: view.frame(width: size.width, height: size.height)
                .environment(\.layoutDirection, isRightToLeft ? .rightToLeft : .leftToRight))
        // Sharp everywhere.
        renderer.scale = 2
        // As a file.
        return renderer.cgImage.flatMap {
            // PNG keeps the edges clean.
            NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])
        }
    }

    /// Puts it on the clipboard.
    @MainActor func copy() {
        // Drawn first, so a failure doesn't empty the clipboard.
        guard let data = draw() else { return }
        // The clipboard.
        let pasteboard = NSPasteboard.general
        // Emptied.
        pasteboard.clearContents()
        // Filled.
        pasteboard.setData(data, forType: .png)
    }

    /// Saves it where the user wants.
    @MainActor func save() {
        // Drawn first.
        guard let data = draw() else { return }
        // A save panel.
        let panel = NSSavePanel()
        // Its name.
        panel.nameFieldStringValue = name + ".png"
        // Its format.
        panel.allowedContentTypes = [.png]
        // To the front; this app has no Dock icon.
        NSApp.activate()
        // When the user is done.
        panel.begin { response in
            // On the main thread, like every panel.
            MainActor.assumeIsolated {
                // Not chosen.
                guard response == .OK, let url = panel.url else { return }
                // Written, or said why not.
                do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
            }
        }
    }
}

/// The backdrop of both pictures.
struct ShareBackdrop: View {
    /// A warm evening.
    var body: some View {
        // From the top left to the bottom right.
        LinearGradient(
            colors: [
                Color(red: 1, green: 0.7, blue: 0.4), Color(red: 0.97, green: 0.42, blue: 0.56),
                Color(red: 0.42, green: 0.27, blue: 0.82),
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// A preview of a picture with everything that can be done with it.
struct SharePictureRow<Preview: View>: View {
    /// The picture.
    let picture: SharePicture
    /// Its size in points.
    let size: CGSize
    /// The same view that's drawn into the picture.
    let preview: Preview
    /// How wide it's shown.
    private let width = 300.0

    /// The picture above its buttons.
    var body: some View {
        // How much smaller than the picture.
        let scale = width / size.width
        // One below the other.
        VStack(spacing: 12) {
            // Only the room it needs.
            Color.clear.frame(width: width, height: size.height * scale)
                // Drawn small, on top: the row would line itself up with text inside the picture otherwise.
                .overlay { preview.frame(width: size.width, height: size.height).scaleEffect(scale) }
                // Like a photo.
                .clipShape(.rect(cornerRadius: 10))
                // The row's title says what it is.
                .accessibilityHidden(true)
            // What to do with it.
            HStack {
                // The clipboard.
                Button {
                    picture.copy()
                } label: {
                    Text("Copy Image", bundle: .module)
                }
                // A file.
                Button {
                    picture.save()
                } label: {
                    Text("Save…", bundle: .module)
                }
                // Any app.
                ShareLink(item: picture, preview: SharePreview(picture.name)) { Text("Share…", bundle: .module) }
            }
        }
        // In the middle of the row.
        .frame(maxWidth: .infinity).padding(.vertical, 6)
    }
}
