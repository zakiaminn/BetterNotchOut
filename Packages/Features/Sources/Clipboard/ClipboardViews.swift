// AppKit provides NSImage, NSEvent and NSWorkspace.
import AppKit
// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The clipboard tab (CLIP-01, CLIP-09): history with search and a kind filter, or saved lists.
struct ClipboardTabView: View {
    /// What to show.
    let model: ClipboardModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the search field has focus.
    @FocusState private var searchFocused: Bool

    /// The tab.
    var body: some View {
        // Header, notes, then the list.
        VStack(alignment: .leading, spacing: 6) {
            // Pane switch, search and filter.
            header
            // Why picks only copy, or why nothing is captured.
            notes
            // The pane.
            switch model.pane {
            // History.
            case .history: ClipHistoryList(model: model)
            // Saved lists.
            case .saved: SavedPaneView(model: model)
            }
        }
        // Fill the tab.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Tell the feature when it's on screen (immediate check, digit shortcuts).
        .onAppear { model.delegate?.visibilityChanged(true) }
        // And when it isn't.
        .onDisappear { model.delegate?.visibilityChanged(false) }
        // Digit shortcuts pause while typing in the search field.
        .onChange(of: searchFocused) { _, focused in model.delegate?.searchFocusChanged(focused) }
        // ⌘1–⌘9 while the island has keyboard focus (the search field was clicked).
        .background { CommandDigitButtons(model: model) }
    }

    /// Pane switch, search and kind filter.
    private var header: some View {
        // One row.
        HStack(spacing: 8) {
            // History or saved.
            Picker("", selection: Bindable(model).pane) {
                // Each pane.
                ForEach(ClipboardPane.allCases) { pane in
                    // Its label.
                    Text(pane.title).tag(pane)
                }
            }
            // Two segments.
            .pickerStyle(.segmented)
            // Compact.
            .labelsHidden()
            // Fixed width.
            .frame(width: 150)
            // The search field.
            HStack(spacing: 4) {
                // Magnifier.
                Image(systemName: "magnifyingglass")
                    // Dim.
                    .foregroundStyle(theme.secondary)
                // The field.
                TextField(String(localized: "Search", bundle: .module), text: Bindable(model).query)
                    // No box; the capsule is the box.
                    .textFieldStyle(.plain)
                    // Track focus.
                    .focused($searchFocused)
                    // Escape clears.
                    .onExitCommand { model.query = "" }
            }
            // Padding inside the capsule.
            .padding(.horizontal, 8)
            // Height.
            .padding(.vertical, 4)
            // Capsule background.
            .background(.white.opacity(0.08), in: Capsule())
            // The kind filter, history only.
            if model.pane == .history {
                // A menu of kinds.
                KindFilterMenu(model: model)
            }
        }
        // Body text.
        .font(theme.font(.body))
        // Island text color.
        .foregroundStyle(theme.primary)
    }

    /// Notes about permissions and macOS clipboard privacy.
    @ViewBuilder private var notes: some View {
        // macOS blocks reading.
        if let note = model.pasteboardAccessNote {
            // Explain.
            NoteRow(systemImage: "hand.raised", text: note, button: nil, action: {})
        }
        // Paused.
        if model.isPaused {
            // Explain.
            NoteRow(
                systemImage: "pause.circle", text: String(localized: "History is paused.", bundle: .module),
                button: nil, action: {})
        }
        // Picks paste, but Accessibility is missing.
        if model.pasteOnPick && !model.canPaste {
            // Explain, with a way to fix it.
            NoteRow(
                systemImage: "lock",
                text: String(localized: "Picks are copied. Allow Accessibility to paste them.", bundle: .module),
                button: String(localized: "Allow…", bundle: .module)
            ) {
                // Open System Settings.
                model.delegate?.openAccessibilitySettings()
            }
        }
        // A passing message.
        if let message = model.message {
            // Show it.
            NoteRow(systemImage: "info.circle", text: message, button: nil, action: {})
        }
    }
}

/// One line of explanation with an optional button.
struct NoteRow: View {
    /// The symbol.
    let systemImage: String
    /// The text.
    let text: String
    /// The button title, or nil for none.
    let button: String?
    /// What the button does.
    let action: () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The row.
    var body: some View {
        // Icon, text, button.
        HStack(spacing: 6) {
            // Icon.
            Image(systemName: systemImage)
            // Text.
            Text(text)
                // One line.
                .lineLimit(1)
            // Push the button right.
            Spacer(minLength: 4)
            // Optional button.
            if let button {
                // The button.
                Button(button, action: action)
                    // Small.
                    .controlSize(.small)
            }
        }
        // Caption size.
        .font(theme.font(.caption))
        // Dim.
        .foregroundStyle(theme.secondary)
    }
}

/// The kind filter menu.
struct KindFilterMenu: View {
    /// The model.
    let model: ClipboardModel

    /// The menu.
    var body: some View {
        // A menu of kinds.
        Menu {
            // All kinds.
            Button(String(localized: "All", bundle: .module)) { model.kindFilter = nil }
            // Divider.
            Divider()
            // Each kind.
            ForEach(ClipKind.allCases, id: \.self) { kind in
                // Its button.
                Button {
                    // Filter.
                    model.kindFilter = kind
                } label: {
                    // Icon and name.
                    Label(kind.title, systemImage: kind.systemImage)
                }
            }
        } label: {
            // The current filter's icon.
            Image(systemName: model.kindFilter?.systemImage ?? "line.3.horizontal.decrease.circle")
        }
        // Plain look.
        .menuStyle(.borderlessButton)
        // No arrow.
        .menuIndicator(.hidden)
        // Narrow.
        .fixedSize()
        // Spoken name.
        .accessibilityLabel(Text("Filter", bundle: .module))
    }
}

/// The history list.
struct ClipHistoryList: View {
    /// The model.
    let model: ClipboardModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The list.
    var body: some View {
        // Empty state.
        if model.clips.isEmpty {
            // Centered hint.
            Text(
                model.query.isEmpty
                    ? String(localized: "Things you copy show up here.", bundle: .module)
                    : String(localized: "No matches.", bundle: .module)
            )
            // Caption.
            .font(theme.font(.caption))
            // Dim.
            .foregroundStyle(theme.secondary)
            // Centered in the space.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // A scrolling list; rows are built lazily.
            ScrollView {
                // Rows.
                LazyVStack(spacing: 2) {
                    // Each clip with its position.
                    ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                        // One row.
                        ClipRow(model: model, clip: clip, index: index)
                    }
                }
            }
            // No scroll bars over the island's edge.
            .scrollIndicators(.never)
        }
    }
}

/// One clip in the history list.
struct ClipRow: View {
    /// The model.
    let model: ClipboardModel
    /// The clip.
    let clip: ClipSummary
    /// Its position (0 is the newest), for the 1–9 shortcuts.
    let index: Int
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over the row.
    @State private var hovering = false

    /// The row.
    var body: some View {
        // Icon, text, badges.
        HStack(spacing: 8) {
            // Thumbnail, swatch or symbol.
            ClipIcon(model: model, clip: clip)
            // Text.
            VStack(alignment: .leading, spacing: 1) {
                // The preview (or the page title for previewed links).
                Text(clip.linkTitle ?? clip.preview)
                    // Two lines at most.
                    .lineLimit(2)
                    // Body.
                    .font(theme.font(.body))
                    // Bright.
                    .foregroundStyle(theme.primary)
                // The link under its title, or when it was copied.
                Text(clip.linkTitle != nil ? clip.preview : clip.copiedAt.formatted(.relative(presentation: .named)))
                    // One line.
                    .lineLimit(1)
                    // Caption.
                    .font(theme.font(.caption))
                    // Dim.
                    .foregroundStyle(theme.secondary)
            }
            // Push badges right.
            Spacer(minLength: 4)
            // A spinner while rewriting.
            if model.rewritingID == clip.id {
                // Small spinner.
                ProgressView().controlSize(.small)
            }
            // Pinned.
            if clip.isPinned {
                // Pin.
                Image(systemName: "pin.fill")
                    // Dim.
                    .foregroundStyle(theme.secondary)
            }
            // The 1–9 shortcut.
            if index < 9 {
                // The digit.
                Text("\(index + 1)")
                    // Monospaced.
                    .font(theme.font(.caption).monospacedDigit())
                    // Dim.
                    .foregroundStyle(theme.subtle)
            }
        }
        // Padding.
        .padding(.horizontal, 6)
        // Height.
        .padding(.vertical, 4)
        // Hover highlight.
        .background(hovering ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
        // The whole row is clickable.
        .contentShape(Rectangle())
        // Track hover.
        .onHover { hovering = $0 }
        // Click pastes; ⌥-click pastes as plain text.
        .onTapGesture {
            // ⌥ held.
            let plain = NSEvent.modifierFlags.contains(.option)
            // Paste.
            model.delegate?.pick(clip.id, plainText: plain)
        }
        // Everything else.
        .contextMenu { ClipMenu(model: model, clip: clip) }
        // Spoken as its preview.
        .accessibilityElement(children: .combine)
        // A button for VoiceOver.
        .accessibilityAddTraits(.isButton)
    }
}

/// A clip's thumbnail, color swatch or kind symbol.
struct ClipIcon: View {
    /// The model, for loading thumbnails.
    let model: ClipboardModel
    /// The clip.
    let clip: ClipSummary
    /// The loaded thumbnail.
    @State private var image: NSImage?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The icon.
    var body: some View {
        // Pick what to draw.
        Group {
            // A loaded thumbnail or site icon.
            if let image {
                // The image.
                Image(nsImage: image)
                    // Scale.
                    .resizable()
                    // Keep the aspect.
                    .aspectRatio(contentMode: clip.kind == .image ? .fill : .fit)
            } else if clip.kind == .color, let text = clip.text, let color = ColorLiteral.parse(text) {
                // A swatch.
                RoundedRectangle(cornerRadius: 5)
                    // The color.
                    .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
            } else {
                // The kind's symbol.
                Image(systemName: clip.kind.systemImage)
                    // Dim.
                    .foregroundStyle(theme.secondary)
            }
        }
        // Fixed size.
        .frame(width: 28, height: 28)
        // Rounded.
        .clipShape(RoundedRectangle(cornerRadius: 5))
        // Load images and link icons.
        .task(id: clip.id) {
            // Only kinds that have one.
            guard clip.kind == .image || clip.kind == .link else { return }
            // Ask the store.
            guard let data = await model.delegate?.thumbnail(for: clip.id) else { return }
            // Decode (small PNGs).
            image = NSImage(data: data)
        }
    }
}

/// A clip's context menu: paste options, smart actions, rewrite, save, pin and delete.
struct ClipMenu: View {
    /// The model.
    let model: ClipboardModel
    /// The clip.
    let clip: ClipSummary

    /// The menu items.
    var body: some View {
        // Paste.
        Button(String(localized: "Paste", bundle: .module)) { model.delegate?.pick(clip.id, plainText: false) }
        // Plain text, for clips that have text.
        if clip.text != nil {
            // CLIP-04.
            Button(String(localized: "Paste as Plain Text", bundle: .module)) {
                // Plain.
                model.delegate?.pick(clip.id, plainText: true)
            }
        }
        // Copy only.
        Button(String(localized: "Copy", bundle: .module)) { model.delegate?.copy(clip.id) }
        // Smart actions for text.
        if let text = clip.text {
            // Divider.
            Divider()
            // Each action's menu items (colors offer three formats).
            ForEach(Array(actions(for: text).flatMap(\.menuItems).enumerated()), id: \.offset) { _, item in
                // Its button.
                Button(item.title) { run(item) }
            }
            // Rewrite on-device.
            if model.rewriteAvailable {
                // A submenu of styles.
                Menu(String(localized: "Rewrite", bundle: .module)) {
                    // Each style.
                    ForEach(RewriteStyle.allCases) { style in
                        // Its button.
                        Button(style.title) { model.delegate?.rewrite(clip, style: style) }
                    }
                }
            }
        }
        // Divider.
        Divider()
        // Save into a list.
        Menu(String(localized: "Save to", bundle: .module)) {
            // Each list.
            ForEach(model.lists) { list in
                // Its button.
                Button(list.name) { model.delegate?.save(clip.id, toList: list.id) }
            }
        }
        // Pin.
        Button(
            clip.isPinned
                ? String(localized: "Unpin", bundle: .module) : String(localized: "Pin", bundle: .module)
        ) {
            // Toggle.
            model.delegate?.togglePin(clip)
        }
        // Delete.
        Button(String(localized: "Delete", bundle: .module), role: .destructive) { model.delegate?.delete(clip.id) }
    }

    /// The smart actions offered for a text, per the settings.
    /// - Parameter text: The clip's text.
    private func actions(for text: String) -> [SmartAction] {
        // Everything detected.
        let all = model.smartActionsOn ? SmartActions.actions(for: text) : []
        // Links still get Open and Clean when smart actions are off.
        let links = model.smartActionsOn ? [] : SmartActions.actions(for: text).filter(\.isLinkAction)
        // Drop Clean when link cleaning is off.
        return (all + links).filter { model.offersCleanLinks || !$0.isCleanLink }
    }

    /// Runs a smart action's menu item: opens its URL or copies its text.
    /// - Parameter item: The item.
    private func run(_ item: SmartMenuItem) {
        // Open links, calls and mail.
        if let url = item.url {
            // Open.
            model.delegate?.open(url)
        } else if let text = item.text {
            // Copy the result.
            model.delegate?.copyText(text)
        }
    }
}

/// Hidden ⌘1–⌘9 buttons; they work while the island has keyboard focus.
struct CommandDigitButtons: View {
    /// The model.
    let model: ClipboardModel

    /// Nine invisible buttons.
    var body: some View {
        // Stacked, invisible.
        ZStack {
            // Each digit.
            ForEach(0..<9, id: \.self) { index in
                // A button with the shortcut.
                Button("") {
                    // The clip at that position.
                    guard index < model.clips.count, model.pane == .history else { return }
                    // Paste it.
                    model.delegate?.pick(model.clips[index].id, plainText: false)
                }
                // ⌘ + digit.
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
            }
        }
        // Invisible.
        .opacity(0)
        // Not clickable.
        .allowsHitTesting(false)
        // Hidden from VoiceOver.
        .accessibilityHidden(true)
    }
}

/// The saved pane: a list picker, the list's items and a small form for new snippets.
struct SavedPaneView: View {
    /// The model.
    let model: ClipboardModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the new-snippet form is open.
    @State private var adding = false
    /// The new snippet's text.
    @State private var newText = ""
    /// The new snippet's title.
    @State private var newTitle = ""
    /// The new snippet's abbreviation.
    @State private var newAbbreviation = ""
    /// The new list's name.
    @State private var newListName = ""

    /// The pane.
    var body: some View {
        // Picker row, form, list.
        VStack(alignment: .leading, spacing: 6) {
            // List picker and buttons.
            HStack(spacing: 8) {
                // Which list.
                Picker("", selection: Bindable(model).selectedListID) {
                    // Each list.
                    ForEach(model.lists) { list in
                        // Its name.
                        Text(list.name).tag(Optional(list.id))
                    }
                }
                // Compact.
                .labelsHidden()
                // Fixed width.
                .frame(width: 160)
                // New list.
                TextField(String(localized: "New list", bundle: .module), text: $newListName)
                    // Plain.
                    .textFieldStyle(.roundedBorder)
                    // Narrow.
                    .frame(width: 110)
                    // Return creates it.
                    .onSubmit {
                        // Trimmed name.
                        let name = newListName.trimmingCharacters(in: .whitespaces)
                        // Ignore empty names.
                        guard !name.isEmpty else { return }
                        // Create.
                        model.delegate?.createList(named: name)
                        // Reset.
                        newListName = ""
                    }
                // Push right.
                Spacer()
                // Toggle the form.
                Button {
                    // Open or close.
                    adding.toggle()
                } label: {
                    // Plus.
                    Image(systemName: adding ? "xmark" : "plus")
                }
                // Plain.
                .buttonStyle(.borderless)
                // Spoken name.
                .accessibilityLabel(Text("New snippet", bundle: .module))
            }
            // The form.
            if adding {
                // New snippet.
                snippetForm
            }
            // The items.
            if model.savedItems.isEmpty {
                // Hint.
                Text("Save clips here from their menu, or add a snippet with +.", bundle: .module)
                    // Caption.
                    .font(theme.font(.caption))
                    // Dim.
                    .foregroundStyle(theme.secondary)
                    // Centered.
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // A scrolling list.
                ScrollView {
                    // Rows.
                    LazyVStack(spacing: 2) {
                        // Each item.
                        ForEach(model.savedItems) { item in
                            // One row.
                            SavedItemRow(model: model, item: item)
                        }
                    }
                }
                // No scroll bars.
                .scrollIndicators(.never)
            }
        }
        // Body font.
        .font(theme.font(.body))
        // Island text.
        .foregroundStyle(theme.primary)
    }

    /// The new-snippet form.
    private var snippetForm: some View {
        // Fields and a button.
        HStack(spacing: 6) {
            // Title.
            TextField(String(localized: "Title", bundle: .module), text: $newTitle)
                // Narrow.
                .frame(width: 90)
            // Text.
            TextField(String(localized: "Text", bundle: .module), text: $newText)
            // Abbreviation.
            TextField(String(localized: "Abbreviation", bundle: .module), text: $newAbbreviation)
                // Narrow.
                .frame(width: 90)
            // Add.
            Button(String(localized: "Add", bundle: .module)) {
                // Needs text.
                guard !newText.isEmpty else { return }
                // Add it.
                model.delegate?.addSnippet(
                    text: newText, title: newTitle.nilIfBlank, abbreviation: newAbbreviation.nilIfBlank)
                // Reset.
                newText = ""
                // Reset.
                newTitle = ""
                // Reset.
                newAbbreviation = ""
                // Close.
                adding = false
            }
            // Disabled without text.
            .disabled(newText.isEmpty)
        }
        // Boxed fields.
        .textFieldStyle(.roundedBorder)
        // Small.
        .controlSize(.small)
    }
}

/// One saved item.
struct SavedItemRow: View {
    /// The model.
    let model: ClipboardModel
    /// The item.
    let item: SavedItem
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over the row.
    @State private var hovering = false

    /// The row.
    var body: some View {
        // Title and abbreviation.
        HStack(spacing: 8) {
            // Icon.
            Image(systemName: item.abbreviation == nil ? "doc.text" : "text.badge.plus")
                // Dim.
                .foregroundStyle(theme.secondary)
                // Fixed width.
                .frame(width: 28)
            // Title.
            Text(item.displayTitle)
                // Two lines.
                .lineLimit(2)
            // Push right.
            Spacer(minLength: 4)
            // The abbreviation.
            if let abbreviation = item.abbreviation {
                // Shown in a chip.
                Text(abbreviation)
                    // Monospaced.
                    .font(theme.font(.caption).monospaced())
                    // Padding.
                    .padding(.horizontal, 5)
                    // Chip.
                    .background(.white.opacity(0.1), in: Capsule())
            }
        }
        // Padding.
        .padding(.horizontal, 6)
        // Height.
        .padding(.vertical, 4)
        // Hover highlight.
        .background(hovering ? Color.white.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
        // Clickable.
        .contentShape(Rectangle())
        // Hover.
        .onHover { hovering = $0 }
        // Click pastes.
        .onTapGesture { model.delegate?.pickSaved(item) }
        // Delete.
        .contextMenu {
            // Paste.
            Button(String(localized: "Paste", bundle: .module)) { model.delegate?.pickSaved(item) }
            // Delete.
            Button(String(localized: "Delete", bundle: .module), role: .destructive) {
                // Remove.
                model.delegate?.deleteSaved(item.id)
            }
        }
    }
}

/// The bottom-strip style (CLIP-01): the newest clips as cards along the bottom of the screen.
struct ClipboardStripView: View {
    /// The model.
    let model: ClipboardModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The strip.
    var body: some View {
        // A horizontal scroller of cards.
        ScrollView(.horizontal) {
            // Cards.
            LazyHStack(spacing: 10) {
                // Each clip with its position.
                ForEach(Array(model.clips.enumerated()), id: \.element.id) { index, clip in
                    // One card.
                    ClipCard(model: model, clip: clip, index: index)
                }
            }
            // Inset.
            .padding(12)
        }
        // No scroll bars.
        .scrollIndicators(.never)
        // A close button in the corner.
        .overlay(alignment: .topTrailing) {
            // Close.
            Button {
                // Hide the strip.
                model.delegate?.closeStrip()
            } label: {
                // A small cross.
                Image(systemName: "xmark.circle.fill")
                    // Dim.
                    .foregroundStyle(theme.secondary)
            }
            // Plain.
            .buttonStyle(.plain)
            // Off the corner.
            .padding(6)
            // Spoken name.
            .accessibilityLabel(Text("Close", bundle: .module))
        }
        // Dark glass.
        .background(.black.opacity(0.85), in: RoundedRectangle(cornerRadius: 18))
        // Tell the feature it's on screen.
        .onAppear { model.delegate?.visibilityChanged(true) }
        // And when it's gone.
        .onDisappear { model.delegate?.visibilityChanged(false) }
    }
}

/// One clip as a card in the strip.
struct ClipCard: View {
    /// The model.
    let model: ClipboardModel
    /// The clip.
    let clip: ClipSummary
    /// Its position.
    let index: Int
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The card.
    var body: some View {
        // Icon, text, digit.
        VStack(alignment: .leading, spacing: 6) {
            // Top row.
            HStack {
                // Icon.
                ClipIcon(model: model, clip: clip)
                // Push the digit right.
                Spacer()
                // The 1–9 shortcut.
                if index < 9 {
                    // Digit.
                    Text("\(index + 1)")
                        // Caption.
                        .font(theme.font(.caption))
                        // Dim.
                        .foregroundStyle(theme.subtle)
                }
            }
            // The preview.
            Text(clip.linkTitle ?? clip.preview)
                // Up to four lines.
                .lineLimit(4)
                // Body.
                .font(theme.font(.body))
                // Bright.
                .foregroundStyle(theme.primary)
            // Push up.
            Spacer(minLength: 0)
        }
        // Padding.
        .padding(10)
        // Card size.
        .frame(width: 150, height: 120, alignment: .topLeading)
        // Card background.
        .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        // Clickable.
        .contentShape(Rectangle())
        // Click pastes.
        .onTapGesture { model.delegate?.pick(clip.id, plainText: NSEvent.modifierFlags.contains(.option)) }
        // Same menu as the list.
        .contextMenu { ClipMenu(model: model, clip: clip) }
    }
}

/// Display helpers for clip kinds.
extension ClipKind {
    /// The menu name.
    var title: String {
        // Per kind.
        switch self {
        // Text.
        case .text: return String(localized: "Text", bundle: .module)
        // Links.
        case .link: return String(localized: "Links", bundle: .module)
        // Colors.
        case .color: return String(localized: "Colors", bundle: .module)
        // Images.
        case .image: return String(localized: "Images", bundle: .module)
        // Files.
        case .file: return String(localized: "Files", bundle: .module)
        }
    }

    /// The symbol.
    var systemImage: String {
        // Per kind.
        switch self {
        // Text.
        case .text: return "text.alignleft"
        // Links.
        case .link: return "link"
        // Colors.
        case .color: return "paintpalette"
        // Images.
        case .image: return "photo"
        // Files.
        case .file: return "doc"
        }
    }
}

/// One smart-action entry in a clip's menu.
struct SmartMenuItem {
    /// The menu title.
    var title: String
    /// A URL to open, or nil.
    var url: URL?
    /// Text to copy, or nil.
    var text: String?
}

/// Display helpers for smart actions.
extension SmartAction {
    /// The menu entries for the action (colors get one per format).
    var menuItems: [SmartMenuItem] {
        // Per action.
        switch self {
        // Call.
        case .call(let number):
            return [SmartMenuItem(title: String(localized: "Call \(number)", bundle: .module), url: url)]
        // Mail.
        case .email(let address):
            return [SmartMenuItem(title: String(localized: "Write to \(address)", bundle: .module), url: url)]
        // JSON.
        case .formatJSON:
            return [SmartMenuItem(title: String(localized: "Copy Formatted JSON", bundle: .module), text: copiedText)]
        // Math.
        case .calculate(let result):
            return [SmartMenuItem(title: String(localized: "Copy Result: \(result)", bundle: .module), text: result)]
        // Colors: each format.
        case .convertColor(let hex, let rgb, let hsl):
            // One entry per format.
            return [hex, rgb, hsl].map { (format: String) in
                // Copy that format.
                SmartMenuItem(title: String(localized: "Copy as \(format)", bundle: .module), text: format)
            }
        // Clean link.
        case .cleanLink:
            return [SmartMenuItem(title: String(localized: "Copy Clean Link", bundle: .module), text: copiedText)]
        // Open link.
        case .openLink:
            return [SmartMenuItem(title: String(localized: "Open Link", bundle: .module), url: url)]
        }
    }

    /// Whether it's a link action (offered even with smart actions off).
    var isLinkAction: Bool {
        // Open and clean.
        switch self {
        // Link actions.
        case .openLink, .cleanLink: return true
        // Others.
        default: return false
        }
    }

    /// Whether it's the clean-link action.
    var isCleanLink: Bool {
        // Only clean.
        if case .cleanLink = self { return true }
        // Others.
        return false
    }
}
