import AppKit
import NotchKit
import SwiftUI

/// The Capture tab: one button per kind of capture, then the recent screenshots.
struct ScreenshotsView: View {
    /// What to show.
    let model: ScreenshotsModel
    /// Starts a capture.
    let onCapture: @MainActor (CaptureKind) -> Void
    /// Stops a scrolling capture.
    let onStopScrolling: @MainActor () -> Void
    /// Opens the editor.
    let onEdit: @MainActor (URL) -> Void
    /// Copies a file.
    let onCopy: @MainActor (URL) -> Void
    /// Shows a file in Finder.
    let onReveal: @MainActor (URL) -> Void
    /// Moves a file to the Trash.
    let onDelete: @MainActor (URL) -> Void
    /// Asks for Screen Recording.
    let onAllow: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tab.
    var body: some View {
        // Buttons, then the strip.
        VStack(alignment: .leading, spacing: 8) {
            // A scrolling capture under way.
            if let height = model.scrollingHeight {
                // Progress and Stop.
                HStack {
                    // What's happening.
                    Label(
                        String(localized: "Scrolling: \(height) px", bundle: .module),
                        systemImage: "arrow.down.to.line.compact")
                    // Push Stop right.
                    Spacer()
                    // Keeps what's stitched so far.
                    Button(String(localized: "Stop", bundle: .module), action: onStopScrolling)
                }
            } else {
                // The four captures.
                HStack(spacing: 8) {
                    // An area.
                    captureButton(.area, title: String(localized: "Area", bundle: .module), symbol: "rectangle.dashed")
                    // A window.
                    captureButton(.window, title: String(localized: "Window", bundle: .module), symbol: "macwindow")
                    // The screen.
                    captureButton(.screen, title: String(localized: "Screen", bundle: .module), symbol: "display")
                    // A scrolling capture.
                    captureButton(
                        .scrolling, title: String(localized: "Scrolling", bundle: .module),
                        symbol: "arrow.down.to.line.compact")
                }
            }
            // Screen Recording missing.
            if !model.allowed {
                // A note and a button.
                HStack {
                    // Why nothing works.
                    Text("Screen Recording is off for BetterNotchOut.", bundle: .module)
                        // Small and dim.
                        .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                    // Push the button right.
                    Spacer()
                    // Ask.
                    Button(String(localized: "Allow", bundle: .module), action: onAllow)
                }
            } else if let problem = model.problem {
                // The last problem.
                Text(problem)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(2)
            }
            // The recent screenshots.
            if model.recent.isEmpty {
                // Nothing yet.
                Text("Screenshots you take appear here.", bundle: .module)
                    // Small and dim.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else {
                // A row of thumbnails.
                ScrollView(.horizontal, showsIndicators: false) {
                    // Side by side.
                    HStack(spacing: 6) {
                        // Newest first.
                        ForEach(model.recent) { capture in
                            // One thumbnail.
                            thumbnail(capture)
                        }
                    }
                }
            }
        }
        // The island's text style.
        .font(theme.font(.body))
        // The island's text color.
        .foregroundStyle(theme.primary)
        // Inset from the island's edges.
        .padding(.horizontal, 12)
    }

    /// A capture button.
    /// - Parameters:
    ///   - kind: What it captures.
    ///   - title: Its label.
    ///   - symbol: Its icon.
    private func captureButton(_ kind: CaptureKind, title: String, symbol: String) -> some View {
        // Starts the capture.
        Button {
            // Go.
            onCapture(kind)
        } label: {
            // Icon over label.
            VStack(spacing: 4) {
                // The icon.
                Image(systemName: symbol).font(.system(size: 16))
                // The label.
                Text(title).font(theme.font(.caption))
            }
            // Equal widths.
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            // The whole tile is clickable.
            .contentShape(Rectangle())
            // A faint tile.
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.primary.opacity(0.08)))
        }
        // No system chrome.
        .buttonStyle(.plain)
        // Not while another capture runs.
        .disabled(model.isBusy)
    }

    /// One recent screenshot: click to edit, drag out, or use its menu.
    /// - Parameter capture: The screenshot.
    private func thumbnail(_ capture: RecentCapture) -> some View {
        // Edits on click.
        Button {
            // Open the editor.
            onEdit(capture.url)
        } label: {
            // The picture.
            CaptureThumbnail(url: capture.url, revision: model.revision)
                // A fixed tile.
                .frame(width: 72, height: 46)
                // Rounded.
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        // No system chrome.
        .buttonStyle(.plain)
        // Drag the file into other apps.
        .onDrag { NSItemProvider(contentsOf: capture.url) ?? NSItemProvider() }
        // More actions.
        .contextMenu {
            // Edit.
            Button(String(localized: "Edit", bundle: .module)) { onEdit(capture.url) }
            // Copy.
            Button(String(localized: "Copy", bundle: .module)) { onCopy(capture.url) }
            // Finder.
            Button(String(localized: "Show in Finder", bundle: .module)) { onReveal(capture.url) }
            // Trash.
            Button(String(localized: "Move to Trash", bundle: .module), role: .destructive) { onDelete(capture.url) }
        }
        // Read out with its date.
        .accessibilityLabel(
            Text("Screenshot from \(capture.date.formatted(date: .omitted, time: .shortened))", bundle: .module))
    }
}

/// A screenshot's thumbnail, loaded off the main thread.
struct CaptureThumbnail: View {
    /// The file.
    let url: URL
    /// Changes when the file is edited.
    let revision: Int
    /// The loaded thumbnail.
    @State private var image: NSImage?

    /// The view.
    var body: some View {
        // The picture, or a placeholder.
        ZStack {
            // A gray placeholder.
            Rectangle().fill(Color.gray.opacity(0.25))
            // The thumbnail once loaded.
            if let image {
                // Filled into the tile.
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            }
        }
        // Loads again when the file or revision changes.
        .task(id: "\(url.path)#\(revision)") {
            // Decoded off the main thread.
            let cgImage = await Task.detached(priority: .utility) { [url] in ImageFiles.thumbnail(url, maxPixels: 200) }
                .value
            // Shown.
            image = cgImage.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }
}
