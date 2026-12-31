// NotchUI provides the island's look.
import NotchUI
// SwiftUI provides the views.
import SwiftUI

/// The Desktops tab: every desktop, the current one lit; click to go there, or rename it (WIN-05).
struct SpacesTabView: View {
    /// What to show.
    @Bindable var model: SpacesModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One row per display, or a line saying why there are none.
    var body: some View {
        // Stacked from the top.
        VStack(alignment: .leading, spacing: 8) {
            // Not readable on this macOS.
            if !model.isAvailable {
                // Say so.
                note(Text("Desktops can't be read on this version of macOS.", bundle: .texts))
            } else {
                // Each display.
                ForEach(displays, id: \.self) { display in
                    // Its desktops, scrolling sideways when there are many.
                    ScrollView(.horizontal) {
                        // Side by side, like Mission Control.
                        HStack(spacing: 8) {
                            // Each Space.
                            ForEach(model.entries.filter { $0.display == display }) { entry in
                                // Its tile.
                                DesktopTile(entry: entry, model: model)
                            }
                        }
                    }
                    // No bar under the tiles.
                    .scrollIndicators(.never)
                }
                // Clicking does nothing yet.
                if !model.canSwitch {
                    // Say why.
                    note(Text("Click to allow Accessibility in Settings, to switch from here.", bundle: .texts))
                        // There.
                        .opensSettings(at: SpacesFeature.settingsPlace("permission.accessibility"))
                }
            }
        }
        // Away from the edges.
        .padding(.horizontal, 12)
        // A little less above and below.
        .padding(.vertical, 8)
        // From the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        // Desktops may have been added since.
        .onAppear { model.refresh() }
        // Never left editing.
        .onDisappear { model.editing = nil }
    }

    /// The displays that have Spaces, in order.
    private var displays: [Int] {
        // Each once.
        Array(Set(model.entries.map(\.display))).sorted()
    }

    /// A quiet line of text.
    /// - Parameter text: The text.
    private func note(_ text: Text) -> some View {
        // As given.
        text
            // Small.
            .font(theme.font(.caption))
            // Quiet.
            .foregroundStyle(theme.secondary)
    }
}

/// One desktop: its number, its name, and a pencil to rename it.
struct DesktopTile: View {
    /// The desktop.
    let entry: DesktopEntry
    /// Where to send clicks and names.
    @Bindable var model: SpacesModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the pointer is over it.
    @State private var isHovered = false
    /// The name being typed.
    @State private var draft = ""
    /// Whether the field has the keyboard.
    @FocusState private var isFocused: Bool

    /// The tile, or a field while renaming.
    var body: some View {
        // Number over name.
        VStack(alignment: .leading, spacing: 4) {
            // Number and pencil.
            HStack(spacing: 4) {
                // The number, or a full-screen mark.
                number
                // Pushed apart.
                Spacer(minLength: 0)
                // Only when pointed at, to keep the row calm.
                if isHovered, model.editing != entry.id, entry.number != nil { pencil }
            }
            // Renaming.
            if model.editing == entry.id {
                // The field.
                field
            } else {
                // The name.
                Text(verbatim: entry.title)
                    // Readable.
                    .font(theme.font(.body))
                    // Brighter when on screen.
                    .foregroundStyle(entry.isCurrent ? theme.primary : theme.secondary)
                    // One line.
                    .lineLimit(1)
            }
        }
        // Inside the tile.
        .padding(8)
        // Every tile the same.
        .frame(width: 132, height: 56, alignment: .topLeading)
        // Lit when on screen or pointed at.
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(entry.isCurrent ? theme.accent.opacity(0.35) : theme.subtle.opacity(isHovered ? 1 : 0.7))
        )
        // All of it is clickable.
        .contentShape(Rectangle())
        // Go there.
        .onTapGesture { if model.editing != entry.id { model.go(entry) } }
        // Shows the pencil.
        .onHover { isHovered = $0 }
        // Also without a pointer.
        .contextMenu {
            // The same as the pencil.
            if entry.number != nil { Button(String(localized: "Rename…", bundle: .texts)) { startEditing() } }
        }
        // One thing for VoiceOver.
        .accessibilityElement(children: .combine)
        // Pressable, and maybe the current one.
        .accessibilityAddTraits(entry.isCurrent ? [.isButton, .isSelected] : .isButton)
    }

    /// The desktop's number, or a mark for a full-screen app.
    @ViewBuilder private var number: some View {
        // A desktop.
        if let number = entry.number {
            // Its number.
            Text(number, format: .number)
                // Small.
                .font(theme.font(.caption).weight(.semibold))
                // Quiet.
                .foregroundStyle(theme.secondary)
        } else {
            // A full-screen app.
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                // Small.
                .font(theme.font(.caption))
                // Quiet.
                .foregroundStyle(theme.secondary)
                // The title says it.
                .accessibilityHidden(true)
        }
    }

    /// Starts renaming.
    private var pencil: some View {
        // Small.
        Button(action: startEditing) {
            // A pencil.
            Image(systemName: "pencil")
                // Small.
                .font(theme.font(.caption))
                // Quiet.
                .foregroundStyle(theme.secondary)
        }
        // No button chrome.
        .buttonStyle(.plain)
        // What it does.
        .accessibilityLabel(Text("Rename \(entry.title)", bundle: .texts))
    }

    /// The name field.
    private var field: some View {
        // The number stays as the hint.
        TextField(text: $draft, prompt: Text("Name", bundle: .texts)) { Text("Name", bundle: .texts) }
            // No box; the tile is the box.
            .textFieldStyle(.plain)
            // Like the name.
            .font(theme.font(.body))
            // Bright.
            .foregroundStyle(theme.primary)
            // Takes the keyboard.
            .focused($isFocused)
            // Return saves.
            .onSubmit { model.rename(entry, draft) }
            // Clicking away saves too.
            .onChange(of: isFocused) { _, focused in if !focused { model.rename(entry, draft) } }
            // Ready to type.
            .onAppear { isFocused = true }
    }

    /// Opens the field with the current name.
    private func startEditing() {
        // As it is now.
        draft = entry.name
        // This one.
        model.editing = entry.id
    }
}
