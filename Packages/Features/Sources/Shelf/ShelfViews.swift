// AppKit provides the dragging session and menus.
import AppKit
// NotchUI provides the island's theme.
import NotchUI
// QuickLookThumbnailing makes file previews.
import QuickLookThumbnailing
// SwiftUI provides the views.
import SwiftUI

/// The shelf tab (FILE-01): files dropped on the island, ready to drag out again.
struct ShelfTabView: View {
    /// What to show.
    let model: ShelfModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tab.
    var body: some View {
        // Request, files, toolbar.
        VStack(alignment: .leading, spacing: 6) {
            // A LocalSend request.
            if let offer = model.offer {
                // Accept or decline.
                OfferBanner(model: model, offer: offer)
            }
            // The files, or how to add some.
            if model.items.isEmpty {
                // Empty state.
                EmptyShelf(model: model)
            } else {
                // The grid.
                ScrollView {
                    // Tiles.
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 6)], spacing: 6) {
                        // Each item.
                        ForEach(model.items) { item in
                            // One tile.
                            ShelfTile(model: model, item: item)
                        }
                    }
                }
                // No scroll bars.
                .scrollIndicators(.never)
                // The toolbar.
                ShelfToolbar(model: model)
            }
        }
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Island text.
        .foregroundStyle(theme.primary)
        // Load the shelf the first time it's shown.
        .onAppear { model.delegate?.appeared() }
    }
}

/// The empty shelf: a drop hint and a button to choose files.
struct EmptyShelf: View {
    /// The model.
    let model: ShelfModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The hint.
    var body: some View {
        // Centered.
        VStack(spacing: 8) {
            // Icon.
            Image(systemName: "tray.and.arrow.down")
                // Large.
                .font(.system(size: 26))
                // Dim.
                .foregroundStyle(theme.secondary)
            // Text.
            Text("Drop files here to keep them handy.", bundle: .module)
                // Body.
                .font(theme.font(.body))
                // Dim.
                .foregroundStyle(theme.secondary)
            // Browse.
            Button(String(localized: "Choose Files…", bundle: .module)) { model.delegate?.browse() }
                // Small.
                .controlSize(.small)
        }
        // Fill and center.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Clicking anywhere browses.
        .contentShape(Rectangle())
        // Click-to-browse.
        .onTapGesture { model.delegate?.browse() }
    }
}

/// A LocalSend request with Accept and Decline (FILE-03).
struct OfferBanner: View {
    /// The model.
    let model: ShelfModel
    /// The request.
    let offer: LocalSendOffer
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The banner.
    var body: some View {
        // Text and buttons.
        HStack(spacing: 8) {
            // Icon.
            Image(systemName: "antenna.radiowaves.left.and.right")
            // What's offered.
            Text(OfferBanner.summary(of: offer))
                // Two lines.
                .lineLimit(2)
            // Push the buttons right.
            Spacer(minLength: 4)
            // Decline.
            Button(String(localized: "Decline", bundle: .module)) { model.delegate?.answerOffer(false) }
            // Accept.
            Button(String(localized: "Accept", bundle: .module)) { model.delegate?.answerOffer(true) }
                // The default.
                .keyboardShortcut(.defaultAction)
        }
        // Small controls.
        .controlSize(.small)
        // Body text.
        .font(theme.font(.body))
        // Padding.
        .padding(6)
        // A light card.
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    /// "Pixel wants to send 3 files (12 MB)".
    /// - Parameter offer: The request.
    static func summary(of offer: LocalSendOffer) -> String {
        // The size.
        let size = ByteCountFormatter.string(fromByteCount: offer.totalBytes, countStyle: .file)
        // One file: its name.
        if offer.fileNames.count == 1, let name = offer.fileNames.first {
            // "Pixel wants to send photo.jpg (2 MB)".
            return String(localized: "\(offer.alias) wants to send \(name) (\(size))", bundle: .module)
        }
        // Several.
        return String(
            localized: "\(offer.alias) wants to send \(offer.fileNames.count) files (\(size))", bundle: .module)
    }
}

/// One file on the shelf.
struct ShelfTile: View {
    /// The model.
    let model: ShelfModel
    /// The item.
    let item: ShelfItem
    /// The preview.
    @State private var thumbnail: NSImage?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The tile.
    var body: some View {
        // Whether it's selected.
        let selected = model.selection.contains(item.id)
        // Preview over name.
        VStack(spacing: 4) {
            // The preview or the file's icon.
            Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: url.path))
                // Scale.
                .resizable()
                // Keep the aspect.
                .aspectRatio(contentMode: .fit)
                // Size.
                .frame(width: 44, height: 44)
            // The name.
            Text(item.name)
                // Two lines.
                .lineLimit(2)
                // Centered.
                .multilineTextAlignment(.center)
                // Caption.
                .font(theme.font(.caption))
        }
        // Padding.
        .padding(4)
        // Width.
        .frame(width: 76, height: 84)
        // Selection highlight.
        .background(selected ? theme.accent.opacity(0.35) : .clear, in: RoundedRectangle(cornerRadius: 8))
        // Clicks, double-clicks, drags and the menu come from AppKit (multi-file drags need it).
        .overlay {
            // The drag source.
            ShelfDragSource(model: model, item: item)
        }
        // The preview, made off the main thread.
        .task(id: item.id) { thumbnail = await ShelfTile.preview(for: url) }
        // Spoken as the file name.
        .accessibilityElement(children: .ignore)
        // The name.
        .accessibilityLabel(Text(item.name))
        // A button.
        .accessibilityAddTraits(.isButton)
    }

    /// The copy's location.
    private var url: URL {
        // From the store.
        model.delegate?.url(for: item) ?? URL(fileURLWithPath: "/")
    }

    /// A Quick Look thumbnail.
    /// - Parameter url: The file.
    static func preview(for url: URL) async -> NSImage? {
        // A 44-point thumbnail at 2×.
        let request = QLThumbnailGenerator.Request(
            fileAt: url, size: CGSize(width: 44, height: 44), scale: 2, representationTypes: .thumbnail)
        // Generate.
        guard let representation = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
        else { return nil }
        // The image.
        return representation.nsImage
    }
}

/// The shelf's toolbar: browse, AirDrop, tools, clear.
struct ShelfToolbar: View {
    /// The model.
    let model: ShelfModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The toolbar.
    var body: some View {
        // One row.
        HStack(spacing: 10) {
            // Add.
            Button {
                // Browse.
                model.delegate?.browse()
            } label: {
                // Plus.
                Image(systemName: "plus")
            }
            // Spoken.
            .accessibilityLabel(Text("Add Files", bundle: .module))
            // AirDrop the selection.
            Button {
                // Send.
                model.delegate?.airDrop(model.selection.isEmpty ? Set(model.items.map(\.id)) : model.selection)
            } label: {
                // AirDrop's symbol.
                Image(systemName: "airplayaudio")
            }
            // Spoken.
            .accessibilityLabel(Text("AirDrop", bundle: .module))
            // What a running tool is doing.
            if let busy = model.busy {
                // Spinner.
                ProgressView().controlSize(.small)
                // Text.
                Text(busy).font(theme.font(.caption)).foregroundStyle(theme.secondary)
            } else if let message = model.message {
                // A passing message.
                Text(message).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(1)
            }
            // Push right.
            Spacer()
            // The count.
            Text("\(model.items.count) items", bundle: .module)
                // Caption.
                .font(theme.font(.caption))
                // Dim.
                .foregroundStyle(theme.secondary)
            // Clear.
            Button {
                // Remove copies.
                model.delegate?.clear()
            } label: {
                // Trash.
                Image(systemName: "trash")
            }
            // Spoken.
            .accessibilityLabel(Text("Clear Shelf", bundle: .module))
        }
        // Plain buttons.
        .buttonStyle(.borderless)
        // Island text.
        .foregroundStyle(theme.primary)
    }
}

/// An AppKit view over a tile that handles clicks, double-clicks, the context menu and drags of
/// every selected file at once (FILE-01).
struct ShelfDragSource: NSViewRepresentable {
    /// The model.
    let model: ShelfModel
    /// The tile's item.
    let item: ShelfItem

    /// Makes the view.
    /// - Parameter context: Unused.
    func makeNSView(context: Context) -> ShelfDragView {
        // A fresh view.
        let view = ShelfDragView()
        // Wire it.
        view.model = model
        // Its item.
        view.item = item
        // Done.
        return view
    }

    /// Updates the item.
    /// - Parameters:
    ///   - nsView: The view.
    ///   - context: Unused.
    func updateNSView(_ nsView: ShelfDragView, context: Context) {
        // The model.
        nsView.model = model
        // The item.
        nsView.item = item
    }
}

/// The AppKit side of `ShelfDragSource`.
final class ShelfDragView: NSView, NSDraggingSource {
    /// The model.
    var model: ShelfModel?
    /// The tile's item.
    var item: ShelfItem?
    /// Where the mouse went down.
    private var downPoint: NSPoint?
    /// The items being dragged.
    private var draggedIDs: Set<UUID> = []
    /// How far the mouse moves before a click becomes a drag.
    private static let dragThreshold: CGFloat = 3

    /// Takes the first click even when the island isn't key.
    /// - Parameter event: The click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Always.
        true
    }

    /// Remembers where the mouse went down.
    /// - Parameter event: The event.
    override func mouseDown(with event: NSEvent) {
        // The point.
        downPoint = convert(event.locationInWindow, from: nil)
        // Double-click opens.
        if event.clickCount == 2, let model, let item {
            // Open.
            model.delegate?.open(item)
            // Not a drag.
            downPoint = nil
        }
    }

    /// Starts a drag once the mouse has moved far enough.
    /// - Parameter event: The event.
    override func mouseDragged(with event: NSEvent) {
        // Needs a press.
        guard let downPoint, let model, let item else { return }
        // Where it is now.
        let point = convert(event.locationInWindow, from: nil)
        // Not far enough yet.
        guard hypot(point.x - downPoint.x, point.y - downPoint.y) >= Self.dragThreshold else { return }
        // One drag per press.
        self.downPoint = nil
        // The selection, or this item.
        let targets = model.targets(for: item)
        // Remember them for the end.
        draggedIDs = Set(targets.map(\.id))
        // One dragging item per file, stacked a little.
        let draggingItems = targets.enumerated().compactMap { index, target -> NSDraggingItem? in
            // The copy.
            guard let url = model.delegate?.url(for: target) else { return nil }
            // The file URL is the pasteboard content.
            let draggingItem = NSDraggingItem(pasteboardWriter: url as NSURL)
            // The file's icon.
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            // Offset each by a few points.
            let offset = CGFloat(index) * 4
            // Where it's drawn.
            draggingItem.setDraggingFrame(
                NSRect(x: bounds.midX - 22 + offset, y: bounds.midY - 22 - offset, width: 44, height: 44),
                contents: icon)
            // Done.
            return draggingItem
        }
        // Nothing to drag.
        guard !draggingItems.isEmpty else { return }
        // Start the session; it continues across Spaces and over full-screen apps.
        let session = beginDraggingSession(with: draggingItems, event: event, source: self)
        // Files spread out when dropped.
        session.draggingFormation = .pile
    }

    /// A click without a drag selects.
    /// - Parameter event: The event.
    override func mouseUp(with event: NSEvent) {
        // Only clicks (a drag cleared the point).
        guard downPoint != nil, let model, let item else { return }
        // Forget the press.
        downPoint = nil
        // Select per modifiers.
        model.click(
            item, command: event.modifierFlags.contains(.command), shift: event.modifierFlags.contains(.shift))
    }

    /// The context menu: open, show, AirDrop, tools, remove.
    /// - Parameter event: The right-click.
    override func menu(for event: NSEvent) -> NSMenu? {
        // Needs an item.
        guard let model, let item else { return nil }
        // Right-clicking an unselected item selects it.
        if !model.selection.contains(item.id) { model.selection = [item.id] }
        // Build.
        return ShelfMenu.make(model: model, item: item)
    }

    /// Allows copying anywhere; the shelf keeps or removes its copy afterwards.
    /// - Parameters:
    ///   - session: The session.
    ///   - context: Inside or outside the app.
    func draggingSession(
        _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        // Copy only: the shelf decides about its own copy.
        .copy
    }

    /// Tells the model how the drag ended.
    /// - Parameters:
    ///   - session: The session.
    ///   - screenPoint: Where it ended.
    ///   - operation: What the destination did.
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        // Report.
        model?.delegate?.dragEnded(draggedIDs, dropped: operation != [])
        // Forget them.
        draggedIDs = []
    }
}

/// Builds the shelf's context menu.
@MainActor
enum ShelfMenu {
    /// The menu for an item (and the selection it belongs to).
    /// - Parameters:
    ///   - model: The model.
    ///   - item: The right-clicked item.
    static func make(model: ShelfModel, item: ShelfItem) -> NSMenu {
        // The menu.
        let menu = NSMenu()
        // The targets.
        let targets = model.targets(for: item)
        // Their IDs.
        let ids = Set(targets.map(\.id))
        // Their URLs.
        let urls = targets.compactMap { model.delegate?.url(for: $0) }
        // Open.
        menu.addItem(ClosureMenuItem(String(localized: "Open", bundle: .module)) { model.delegate?.open(item) })
        // Show in Finder.
        menu.addItem(
            ClosureMenuItem(String(localized: "Show in Finder", bundle: .module)) { model.delegate?.reveal(item) })
        // AirDrop.
        menu.addItem(ClosureMenuItem(String(localized: "AirDrop…", bundle: .module)) { model.delegate?.airDrop(ids) })
        // Divider.
        menu.addItem(.separator())
        // Images: convert and compress.
        if urls.allSatisfy(ImageTools.isImage) {
            // A submenu of formats.
            let convert = NSMenuItem(
                title: String(localized: "Convert to", bundle: .module), action: nil, keyEquivalent: "")
            // Its menu.
            let formats = NSMenu()
            // Each format.
            for format in ImageFormat.allCases {
                // Its item.
                formats.addItem(ClosureMenuItem(format.title) { model.delegate?.convert(ids, to: format) })
            }
            // Attach.
            convert.submenu = formats
            // Add.
            menu.addItem(convert)
            // Compress.
            menu.addItem(
                ClosureMenuItem(String(localized: "Compress", bundle: .module)) { model.delegate?.compress(ids) })
        }
        // Several PDFs: merge.
        if urls.count > 1, urls.allSatisfy(PDFMerger.isPDF) {
            // Merge.
            menu.addItem(
                ClosureMenuItem(String(localized: "Merge PDFs", bundle: .module)) { model.delegate?.mergePDFs(ids) })
        }
        // One video: GIF.
        if targets.count == 1, let url = urls.first, GIFMaker.isVideo(url) {
            // GIF.
            menu.addItem(
                ClosureMenuItem(String(localized: "Make GIF", bundle: .module)) { model.delegate?.makeGIF(item) })
        }
        // One zip: unzip.
        if targets.count == 1, urls.first?.pathExtension.lowercased() == "zip" {
            // Unzip.
            menu.addItem(ClosureMenuItem(String(localized: "Unzip", bundle: .module)) { model.delegate?.unzip(item) })
        }
        // Zip.
        menu.addItem(ClosureMenuItem(String(localized: "Zip", bundle: .module)) { model.delegate?.zip(ids) })
        // Divider.
        menu.addItem(.separator())
        // Remove.
        menu.addItem(
            ClosureMenuItem(String(localized: "Remove from Shelf", bundle: .module)) { model.delegate?.remove(ids) })
        // Done.
        return menu
    }
}

/// A menu item that runs a closure.
final class ClosureMenuItem: NSMenuItem {
    /// What it does.
    private let handler: @MainActor () -> Void

    /// Creates an item.
    /// - Parameters:
    ///   - title: Its title.
    ///   - handler: What it does.
    init(_ title: String, handler: @escaping @MainActor () -> Void) {
        // Keep the handler.
        self.handler = handler
        // A plain item.
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        // Targets itself.
        target = self
    }

    /// Not used: items are made in code.
    /// - Parameter coder: Unused.
    required init(coder: NSCoder) {
        // A no-op handler.
        handler = {}
        // Decode.
        super.init(coder: coder)
    }

    /// Runs the closure (menu items act on the main thread).
    @MainActor @objc private func run() {
        // Run.
        handler()
    }
}

/// The closed island's wings while a LocalSend request waits.
struct OfferWing: View {
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The icon.
    var body: some View {
        // Nearby sharing.
        Image(systemName: "antenna.radiowaves.left.and.right")
            // Accent.
            .foregroundStyle(theme.accent)
    }
}
