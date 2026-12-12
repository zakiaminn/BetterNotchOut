// AppKit provides file icons.
import AppKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// Translate runs the translation.
import Translate

/// The palette's tab: a field, and the rows or a translation under it.
struct PaletteTabView: View {
    /// What to show.
    @Bindable var model: PaletteModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the field has the keyboard.
    @FocusState private var isFocused: Bool

    /// The field over the rows.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 6) {
            // What to find.
            field
            // A translation, or the rows.
            if let translating = model.translating {
                // Its text.
                PaletteTranslationView(translating: translating)
            } else {
                // The rows.
                list
            }
        }
        // Away from the edges.
        .padding(.horizontal, 12)
        // A little less above and below.
        .padding(.vertical, 8)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Runs the translation.
        .translating(model.translating?.request) { result in
            // Still wanted.
            guard let request = model.translating?.request else { return }
            // Done or not.
            switch result {
            // The translation.
            case .success(let text): model.translating = .done(request, text)
            // Why not.
            case .failure(let problem): model.translating = .failed(request, problem.message)
            }
        }
        // On screen.
        .onAppear {
            // Ready to type.
            isFocused = true
            // Load.
            model.visibilityChanged(true)
        }
        // Gone.
        .onDisappear { model.visibilityChanged(false) }
    }

    /// The search field, which also takes the arrows, Return and Escape.
    private var field: some View {
        // A glass and the text.
        HStack(spacing: 8) {
            // What the field is for.
            Image(systemName: "magnifyingglass")
                // Quiet.
                .foregroundStyle(theme.secondary)
                // The field says it.
                .accessibilityHidden(true)
            // The text.
            TextField(
                text: $model.query, prompt: Text("Search, calculate, convert, translate…", bundle: .module)
            ) { Text("Search", bundle: .module) }
            // No box of its own.
            .textFieldStyle(.plain)
            // Readable.
            .font(theme.font(.header))
            // Bright.
            .foregroundStyle(theme.primary)
            // The keyboard.
            .focused($isFocused)
            // Along the rows.
            .onKeyPress(keys: [.downArrow, .upArrow, .tab]) { press in
                // Up, or down.
                model.move(by: press.key == .upArrow || press.modifiers.contains(.shift) ? -1 : 1)
                // Not for the text.
                return .handled
            }
            // Runs the chosen row.
            .onKeyPress(.return) {
                // Once its answer is there.
                model.submit()
                // Not for the text.
                return .handled
            }
            // Back a step.
            .onKeyPress(.escape) {
                // Translation, text, then the island.
                model.cancel()
                // Not for the text.
                return .handled
            }
        }
        // Inside the box.
        .padding(.horizontal, 10)
        // A comfortable height.
        .padding(.vertical, 7)
        // The box.
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.subtle))
    }

    /// The rows, following the choice.
    private var list: some View {
        // Scrolls to the chosen row.
        ScrollViewReader { reader in
            // More than fit.
            ScrollView {
                // Only the ones on screen are drawn.
                LazyVStack(spacing: 2) {
                    // Each row.
                    ForEach(model.rows) { row in
                        // Its line.
                        PaletteRowView(row: row, isSelected: row.id == model.selection)
                            // Runs it.
                            .onTapGesture { model.run(row) }
                            // Chooses it.
                            .onHover { if $0 { model.selection = row.id } }
                    }
                }
            }
            // No bar.
            .scrollIndicators(.never)
            // The choice stays in view.
            .onChange(of: model.selection) { _, selection in reader.scrollTo(selection) }
        }
    }
}

/// One line of the palette: an icon, a title, more about it and what Return does.
struct PaletteRowView: View {
    /// The row.
    let row: PaletteRow
    /// Whether it's the chosen one.
    let isSelected: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The line.
    var body: some View {
        // Side by side.
        HStack(spacing: 8) {
            // Its icon.
            PaletteIcon(systemImage: row.systemImage, path: row.iconPath)
            // What it is.
            Text(verbatim: row.title)
                // Readable.
                .font(theme.font(.body))
                // Bright.
                .foregroundStyle(theme.primary)
                // One line.
                .lineLimit(1)
                // Kept over the subtitle.
                .layoutPriority(1)
            // More about it.
            if let subtitle = row.subtitle {
                // Its text.
                Text(verbatim: subtitle)
                    // Small.
                    .font(theme.font(.caption))
                    // Quiet.
                    .foregroundStyle(theme.secondary)
                    // One line.
                    .lineLimit(1)
                    // Paths end in the folder's name.
                    .truncationMode(.middle)
            }
            // Pushed apart.
            Spacer(minLength: 0)
            // What Return does.
            if isSelected, let hint = row.hint {
                // Its text.
                Text(verbatim: hint)
                    // Small.
                    .font(theme.font(.caption))
                    // Quiet.
                    .foregroundStyle(theme.secondary)
            }
        }
        // Inside the line.
        .padding(.horizontal, 8)
        // Every line the same.
        .frame(height: 28)
        // Lit when chosen.
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(isSelected ? theme.subtle : .clear))
        // All of it is clickable.
        .contentShape(Rectangle())
        // One thing for VoiceOver.
        .accessibilityElement(children: .combine)
        // Pressable, and maybe the chosen one.
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A symbol, or a file's own icon, loaded off the main thread because icons come from disk.
struct PaletteIcon: View {
    /// The symbol.
    let systemImage: String
    /// The file, or nil.
    let path: String?
    /// The file's icon once loaded.
    @State private var icon: NSImage?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The icon, or the symbol until it's there.
    var body: some View {
        // In one place.
        Group {
            // The file's.
            if let icon {
                // As it is.
                Image(nsImage: icon).resizable()
            } else {
                // The symbol.
                Image(systemName: systemImage)
                    // Small.
                    .font(theme.font(.body))
                    // Quiet.
                    .foregroundStyle(theme.secondary)
            }
        }
        // Every icon the same size.
        .frame(width: 18, height: 18)
        // The title says it.
        .accessibilityHidden(true)
        // Again for another file.
        .task(id: path) {
            // Nothing to load.
            guard let path else {
                icon = nil
                return
            }
            // From disk.
            icon = await Self.load(path)
        }
    }

    /// Loads a file's icon.
    /// - Parameter path: The file's path.
    private nonisolated static func load(_ path: String) async -> NSImage? {
        // Made for this size only.
        let image = NSWorkspace.shared.icon(forFile: path)
        // Small.
        image.size = NSSize(width: 18, height: 18)
        // Loaded.
        return image
    }
}

/// A translation in place of the rows.
struct PaletteTranslationView: View {
    /// What's happening.
    let translating: PaletteModel.Translating
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The original over the translation.
    var body: some View {
        // Stacked.
        VStack(alignment: .leading, spacing: 8) {
            // The original.
            Text(verbatim: translating.request.text)
                // Small.
                .font(theme.font(.caption))
                // Quiet.
                .foregroundStyle(theme.secondary)
                // Not all of a long one.
                .lineLimit(2)
            // What became of it.
            switch translating {
            // Waiting.
            case .running:
                // A spinner.
                ProgressView().controlSize(.small)
            // Done.
            case .done(_, let text):
                // Long ones scroll.
                ScrollView {
                    // The translation.
                    Text(verbatim: text)
                        // Readable.
                        .font(theme.font(.header))
                        // Bright.
                        .foregroundStyle(theme.primary)
                        // For copying a part.
                        .textSelection(.enabled)
                        // From the left.
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                // No bar.
                .scrollIndicators(.never)
                // What the keys do.
                Text("Return copies it. Escape goes back.", bundle: .module)
                    // Small.
                    .font(theme.font(.caption))
                    // Quiet.
                    .foregroundStyle(theme.secondary)
            // It failed.
            case .failed(_, let message):
                // Why.
                Text(verbatim: message)
                    // Small.
                    .font(theme.font(.caption))
                    // Noticeable.
                    .foregroundStyle(.orange)
            }
        }
        // Like the rows.
        .padding(.horizontal, 8)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
