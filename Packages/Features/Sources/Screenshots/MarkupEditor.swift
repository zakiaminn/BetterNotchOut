import AppKit
// NotchKit brings the window to the front.
import NotchKit
// NotchUI keeps the picture from being mirrored.
import NotchUI
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The markup tools.
enum MarkupTool: String, CaseIterable, Identifiable {
    /// Arrows.
    case arrow
    /// Rectangle outlines.
    case box
    /// The highlighter.
    case highlight
    /// Text.
    case text
    /// Redaction: removes the pixels underneath.
    case redaction

    /// Its identity.
    var id: String {
        // The raw value.
        rawValue
    }

    /// Its icon.
    var symbol: String {
        // Each tool's icon.
        switch self {
        // An arrow.
        case .arrow: "arrow.up.right"
        // A rectangle.
        case .box: "rectangle"
        // A highlighter.
        case .highlight: "highlighter"
        // Text.
        case .text: "textformat"
        // A filled block.
        case .redaction: "rectangle.fill"
        }
    }

    /// Its name.
    var title: String {
        // Each tool's name.
        switch self {
        // Arrow.
        case .arrow: String(localized: "Arrow", bundle: .texts)
        // Box.
        case .box: String(localized: "Box", bundle: .texts)
        // Highlighter.
        case .highlight: String(localized: "Highlighter", bundle: .texts)
        // Text.
        case .text: String(localized: "Text", bundle: .texts)
        // Redact.
        case .redaction: String(localized: "Redact", bundle: .texts)
        }
    }
}

/// The editor's state: the document, the tool settings, undo and the rendered picture.
@MainActor
@Observable
final class MarkupEditorState {
    /// The document being edited.
    var document: MarkupDocument {
        // Draw again after any change.
        didSet { render() }
    }
    /// The chosen tool.
    var tool: MarkupTool = .arrow
    /// The chosen color.
    var color: MarkupColor = .red
    /// Line width in pixels.
    var lineWidth: CGFloat = 6
    /// Text size in pixels.
    var textSize: CGFloat = 36
    /// The text the text tool places.
    var text = String(localized: "Text", bundle: .texts)
    /// The watermark's loaded image, for an image watermark.
    var watermarkImage: CGImage? {
        // Draw again.
        didSet { render() }
    }
    /// What's shown: the document as it will be saved, plus the mark being drawn.
    private(set) var rendered: CGImage?
    /// A short note after saving or copying.
    var note: String?
    /// The file.
    let url: URL
    /// Called after saving.
    private let onSave: @MainActor () -> Void
    /// The mark being drawn, not yet added.
    private var pending: MarkupItem?
    /// Where the current drag began, in picture pixels.
    private var dragStart: CGPoint?
    /// Earlier mark lists, for undo.
    private var undoStack: [[MarkupItem]] = []
    /// Undone mark lists, for redo.
    private var redoStack: [[MarkupItem]] = []

    /// Creates the state.
    /// - Parameters:
    ///   - image: The picture.
    ///   - url: Its file.
    ///   - onSave: Called after saving.
    init(image: CGImage, url: URL, onSave: @escaping @MainActor () -> Void) {
        // The document.
        document = MarkupDocument(image: image)
        // The file.
        self.url = url
        // The callback.
        self.onSave = onSave
        // First drawing.
        render()
    }

    /// Whether there's something to undo.
    var canUndo: Bool {
        // Any earlier list.
        !undoStack.isEmpty
    }

    /// Whether there's something to redo.
    var canRedo: Bool {
        // Any undone list.
        !redoStack.isEmpty
    }

    /// Draws the document with the pending mark.
    func render() {
        // A copy with the pending mark on top.
        var shown = document
        // Add it.
        if let pending { shown.items.append(pending) }
        // Draw.
        rendered = MarkupRenderer.render(shown, watermarkImage: watermarkImage)
    }

    /// Starts or continues a drag.
    /// - Parameter point: The pointer in picture pixels.
    func drag(to point: CGPoint) {
        // The start, the first time.
        let start = dragStart ?? point
        // Remember it.
        dragStart = start
        // The rectangle between them.
        let rect = CGRect(
            x: min(start.x, point.x), y: min(start.y, point.y), width: abs(point.x - start.x),
            height: abs(point.y - start.y))
        // The mark for the tool.
        switch tool {
        // An arrow from start to here.
        case .arrow: pending = .arrow(from: start, to: point, color: color, width: lineWidth)
        // A box.
        case .box: pending = .box(rect, color: color, width: lineWidth)
        // A highlight.
        case .highlight: pending = .highlight(rect, color: color)
        // Text follows the pointer.
        case .text: pending = .text(text, at: point, color: color, size: textSize)
        // A redaction.
        case .redaction: pending = .redaction(rect)
        }
        // Show it.
        render()
    }

    /// Ends a drag: the pending mark is added if it's big enough to mean it.
    func endDrag() {
        // Forget the start.
        dragStart = nil
        // The mark.
        guard let mark = pending else { return }
        // Not pending anymore.
        pending = nil
        // Tiny boxes and arrows are slips.
        if Self.isTooSmall(mark) {
            // Redraw without it.
            render()
            // Done.
            return
        }
        // Undo can bring back the list before it.
        undoStack.append(document.items)
        // A new change clears redo.
        redoStack.removeAll()
        // Added (redraws).
        document.items.append(mark)
    }

    /// Whether a mark is too small to keep.
    /// - Parameter mark: The mark.
    static func isTooSmall(_ mark: MarkupItem) -> Bool {
        // Each kind.
        switch mark {
        // Shorter than 6 pixels.
        case .arrow(let from, let to, _, _): hypot(to.x - from.x, to.y - from.y) < 6
        // Smaller than 4 by 4.
        case .box(let rect, _, _), .highlight(let rect, _), .redaction(let rect): rect.width < 4 || rect.height < 4
        // Empty text.
        case .text(let string, _, _, _): string.isEmpty
        }
    }

    /// Undoes the last mark.
    func undo() {
        // The list before it.
        guard let previous = undoStack.popLast() else { return }
        // Redo can bring this back.
        redoStack.append(document.items)
        // Back (redraws).
        document.items = previous
    }

    /// Redoes an undone mark.
    func redo() {
        // The undone list.
        guard let next = redoStack.popLast() else { return }
        // Undo can go back again.
        undoStack.append(document.items)
        // Forward (redraws).
        document.items = next
    }

    /// Writes the finished picture over the file.
    func save() {
        // The finished picture.
        guard let image = MarkupRenderer.render(document, watermarkImage: watermarkImage) else { return }
        // Encoded like the file.
        guard let data = ImageFiles.encode(image, type: ImageFiles.type(forExtension: url.pathExtension)) else {
            return
        }
        // Written in place.
        do {
            // Atomically.
            try data.write(to: url, options: .atomic)
            // Say so.
            note = String(localized: "Saved", bundle: .texts)
            // Let the tab reload its thumbnail.
            onSave()
        } catch {
            // Say why.
            note = error.localizedDescription
        }
    }

    /// Copies the finished picture.
    func copy() {
        // The finished picture.
        guard let image = MarkupRenderer.render(document, watermarkImage: watermarkImage),
            let data = ImageFiles.encode(image, type: "public.png")
        else { return }
        // The general clipboard.
        let pasteboard = NSPasteboard.general
        // Replace what's there.
        pasteboard.clearContents()
        // As PNG.
        pasteboard.setData(data, forType: .png)
        // Say so.
        note = String(localized: "Copied", bundle: .texts)
    }

    /// Lets the person choose a watermark image.
    func chooseWatermarkImage() {
        // A file picker.
        let panel = NSOpenPanel()
        // Pictures only.
        panel.allowedContentTypes = [.image]
        // One.
        panel.allowsMultipleSelection = false
        // Chosen and readable.
        guard panel.runModal() == .OK, let chosen = panel.url, let image = ImageFiles.load(chosen) else { return }
        // Its picture.
        watermarkImage = image
        // Used as the watermark.
        document.watermark.content = .image(chosen)
    }
}

/// Opens markup editor windows, one per file.
@MainActor
enum MarkupEditor {
    /// Open editors by file path.
    private static var windows: [String: NSWindow] = [:]
    /// Close observers by file path.
    private static var observers: [String: NSObjectProtocol] = [:]

    /// Opens the editor for a file, or brings its window forward.
    /// - Parameters:
    ///   - url: The picture file.
    ///   - onSave: Called after each save.
    static func open(_ url: URL, onSave: @escaping @MainActor () -> Void) {
        // Already open.
        if let window = windows[url.path] {
            // In front.
            WindowFront.shared.bring(window, as: "Markup")
            // Done.
            return
        }
        // The picture.
        guard let image = ImageFiles.load(url) else { return }
        // The state.
        let state = MarkupEditorState(image: image, url: url, onSave: onSave)
        // A normal window.
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1000, height: 680),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        // The file's name.
        window.title = url.lastPathComponent
        // The editor.
        window.contentView = NSHostingView(rootView: MarkupEditorView(state: state))
        // Kept here until closed.
        window.isReleasedWhenClosed = false
        // No smaller than the controls need.
        window.minSize = CGSize(width: 720, height: 480)
        // Centered.
        window.center()
        // Forgotten when closed.
        observers[url.path] = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: window, queue: .main
        ) { _ in
            // On the main thread.
            MainActor.assumeIsolated {
                // Drop the window.
                windows[url.path] = nil
                // And the observer.
                if let observer = observers.removeValue(forKey: url.path) {
                    // Unregistered.
                    NotificationCenter.default.removeObserver(observer)
                }
            }
        }
        // Kept.
        windows[url.path] = window
        // Shown, in front of the app that was captured.
        WindowFront.shared.bring(window, as: "Markup")
    }
}

/// The editor: the canvas on the left, the controls on the right.
struct MarkupEditorView: View {
    /// The state.
    @Bindable var state: MarkupEditorState

    /// The view.
    var body: some View {
        // Canvas and sidebar.
        HStack(spacing: 0) {
            // The picture.
            canvas
            // A line between.
            Divider()
            // The controls.
            ScrollView { sidebar.padding(14) }
                // A fixed width.
                .frame(width: 260)
        }
    }

    /// The picture, drawn on as the pointer drags.
    private var canvas: some View {
        // Sized to the space.
        GeometryReader { geometry in
            // The finished size in pixels.
            let output = state.document.outputSize
            // Fit inside the space with a margin.
            let scale = min(
                (geometry.size.width - 32) / max(output.width, 1), (geometry.size.height - 32) / max(output.height, 1))
            // The shown size.
            let shown = CGSize(width: output.width * scale, height: output.height * scale)
            // Its top left.
            let origin = CGPoint(
                x: (geometry.size.width - shown.width) / 2, y: (geometry.size.height - shown.height) / 2)
            // The padding in pixels when framed.
            let padding = state.document.frame.isFramed ? state.document.frame.padding : 0
            // The picture.
            ZStack(alignment: .topLeading) {
                // A neutral backdrop.
                Color(nsColor: .underPageBackgroundColor)
                // The rendered document.
                if let rendered = state.rendered {
                    // At the fitted size.
                    Image(decorative: rendered, scale: 1).resizable().frame(width: shown.width, height: shown.height)
                        // In place.
                        .offset(x: origin.x, y: origin.y)
                }
            }
            // Drags anywhere draw.
            .contentShape(Rectangle())
            // The drawing gesture.
            .gesture(
                DragGesture(minimumDistance: 0).onChanged { value in
                    // From view points to picture pixels.
                    let point = CGPoint(
                        x: (value.location.x - origin.x) / scale - padding,
                        y: (value.location.y - origin.y) / scale - padding)
                    // Draw.
                    state.drag(to: point)
                }.onEnded { _ in
                    // Keep it.
                    state.endDrag()
                })
        }
        // A picture isn't mirrored.
        .keepsLeftOnLeft()
    }

    /// The controls.
    private var sidebar: some View {
        // Sections, top to bottom.
        VStack(alignment: .leading, spacing: 14) {
            // The tools.
            Picker(String(localized: "Tool", bundle: .texts), selection: $state.tool) {
                // One per tool.
                ForEach(MarkupTool.allCases) { tool in
                    // Icon and name.
                    Label(tool.title, systemImage: tool.symbol).tag(tool)
                }
            }
            // A plain list of choices.
            .pickerStyle(.inline)
            // Redaction explained.
            if state.tool == .redaction {
                // What it does.
                Text(
                    "Redaction replaces the pixels with solid black when saved; nothing underneath is kept.",
                    bundle: .texts
                )
                // Small and dim.
                .font(.caption).foregroundStyle(.secondary)
            }
            // The colors.
            HStack(spacing: 6) {
                // One swatch each.
                ForEach(MarkupColor.swatches, id: \.self) { swatch in
                    // Picks it.
                    Button {
                        // Chosen.
                        state.color = swatch
                    } label: {
                        // A dot.
                        Circle().fill(Color(cgColor: swatch.cgColor))
                            // Small.
                            .frame(width: 20, height: 20)
                            // Ringed when chosen.
                            .overlay(Circle().stroke(Color.primary, lineWidth: state.color == swatch ? 2 : 0.5))
                    }
                    // No system chrome.
                    .buttonStyle(.plain)
                }
            }
            // Line width.
            labeledSlider(String(localized: "Line", bundle: .texts), value: $state.lineWidth, range: 2...24)
            // The text tool's settings.
            if state.tool == .text {
                // What to place.
                TextField(String(localized: "Text", bundle: .texts), text: $state.text)
                // How big.
                labeledSlider(String(localized: "Size", bundle: .texts), value: $state.textSize, range: 12...160)
            }
            // The frame.
            Divider()
            // Its heading.
            Text("Frame", bundle: .texts).font(.headline)
            // The background.
            Picker(String(localized: "Background", bundle: .texts), selection: $state.document.frame.background) {
                // No frame.
                Text("None", bundle: .texts).tag(MarkupBackground.none)
                // White.
                Text("White", bundle: .texts).tag(MarkupBackground.white)
                // Blue to purple.
                Text("Dusk", bundle: .texts).tag(MarkupBackground.dusk)
                // Orange to pink.
                Text("Sunset", bundle: .texts).tag(MarkupBackground.sunset)
                // Grays.
                Text("Mist", bundle: .texts).tag(MarkupBackground.mist)
            }
            // Only with a frame.
            if state.document.frame.isFramed {
                // Padding.
                labeledSlider(
                    String(localized: "Padding", bundle: .texts), value: $state.document.frame.padding, range: 0...240)
                // Corners.
                labeledSlider(
                    String(localized: "Corners", bundle: .texts), value: $state.document.frame.cornerRadius,
                    range: 0...60)
                // Shadow.
                Toggle(String(localized: "Shadow", bundle: .texts), isOn: $state.document.frame.shadow)
            }
            // The watermark.
            Divider()
            // Its heading.
            Text("Watermark", bundle: .texts).font(.headline)
            // Its text.
            TextField(String(localized: "Watermark text", bundle: .texts), text: watermarkText)
            // Or an image.
            HStack {
                // Pick one.
                Button(String(localized: "Choose Image…", bundle: .texts)) { state.chooseWatermarkImage() }
                // Or none.
                Button(String(localized: "Remove", bundle: .texts)) {
                    // No content.
                    state.document.watermark.content = .none
                    // No image.
                    state.watermarkImage = nil
                }
            }
            // Only with a watermark.
            if state.document.watermark.content != .none {
                // Where.
                Picker(String(localized: "Position", bundle: .texts), selection: $state.document.watermark.position) {
                    // Each place.
                    ForEach(WatermarkPosition.allCases, id: \.self) { position in
                        // Named.
                        Text(Self.name(of: position)).tag(position)
                    }
                }
                // Size.
                labeledSlider(
                    String(localized: "Size", bundle: .texts), value: $state.document.watermark.size, range: 0.05...0.8
                )
                // Opacity.
                labeledSlider(
                    String(localized: "Opacity", bundle: .texts), value: $state.document.watermark.opacity,
                    range: 0.05...1)
                // Rotation.
                labeledSlider(
                    String(localized: "Rotation", bundle: .texts), value: $state.document.watermark.rotation,
                    range: -90...90)
            }
            // The actions.
            Divider()
            // Undo and redo.
            HStack {
                // Undo.
                Button(String(localized: "Undo", bundle: .texts), action: state.undo)
                    // Only when possible.
                    .disabled(!state.canUndo)
                    // ⌘Z.
                    .keyboardShortcut("z", modifiers: .command)
                // Redo.
                Button(String(localized: "Redo", bundle: .texts), action: state.redo)
                    // Only when possible.
                    .disabled(!state.canRedo)
                    // ⇧⌘Z.
                    .keyboardShortcut("z", modifiers: [.command, .shift])
            }
            // Copy and save.
            HStack {
                // Copy.
                Button(String(localized: "Copy", bundle: .texts), action: state.copy)
                    // ⌘C.
                    .keyboardShortcut("c", modifiers: .command)
                // Save over the file.
                Button(String(localized: "Save", bundle: .texts), action: state.save)
                    // ⌘S.
                    .keyboardShortcut("s", modifiers: .command)
                    // The main action.
                    .buttonStyle(.borderedProminent)
            }
            // The last note.
            if let note = state.note {
                // Small and dim.
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// The watermark text, as a binding that switches the watermark to text.
    private var watermarkText: Binding<String> {
        // Reads and writes the document.
        Binding {
            // The text, if it's a text watermark.
            if case .text(let string) = state.document.watermark.content { return string }
            // Empty otherwise.
            return ""
        } set: { newValue in
            // Empty removes it.
            state.document.watermark.content = newValue.isEmpty ? .none : .text(newValue)
        }
    }

    /// A slider with its label.
    /// - Parameters:
    ///   - title: The label.
    ///   - value: The value.
    ///   - range: Its range.
    private func labeledSlider(_ title: String, value: Binding<CGFloat>, range: ClosedRange<CGFloat>) -> some View {
        // Label over slider.
        VStack(alignment: .leading, spacing: 2) {
            // The label.
            Text(title).font(.caption).foregroundStyle(.secondary)
            // The slider.
            Slider(value: value, in: range)
        }
    }

    /// A watermark position's name.
    /// - Parameter position: The position.
    static func name(of position: WatermarkPosition) -> String {
        // Each place.
        switch position {
        // Top left.
        case .topLeading: String(localized: "Top left", bundle: .texts)
        // Top.
        case .top: String(localized: "Top", bundle: .texts)
        // Top right.
        case .topTrailing: String(localized: "Top right", bundle: .texts)
        // Left.
        case .leading: String(localized: "Left", bundle: .texts)
        // Center.
        case .center: String(localized: "Center", bundle: .texts)
        // Right.
        case .trailing: String(localized: "Right", bundle: .texts)
        // Bottom left.
        case .bottomLeading: String(localized: "Bottom left", bundle: .texts)
        // Bottom.
        case .bottom: String(localized: "Bottom", bundle: .texts)
        // Bottom right.
        case .bottomTrailing: String(localized: "Bottom right", bundle: .texts)
        }
    }
}
