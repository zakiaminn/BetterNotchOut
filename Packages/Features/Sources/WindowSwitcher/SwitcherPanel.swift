// AppKit provides the panel.
import AppKit
// NotchKit provides the settings.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws the tiles.
import SwiftUI

/// Shows the switcher and reports what the user does in it.
@MainActor
protocol SwitcherPresenting: AnyObject {
    /// The usable size of the screen it would open on.
    var screenSize: CGSize { get }
    /// Shows the switcher.
    /// - Parameters:
    ///   - model: What to show.
    ///   - held: The modifiers keeping it open; none means it stays until a choice.
    ///   - input: Receives what the user does.
    func show(_ model: SwitcherModel, held: NSEvent.ModifierFlags, input: @escaping @MainActor (SwitcherInput) -> Void)
    /// Takes it away.
    func hide()
}

/// The switcher in a floating panel in the middle of the screen with the pointer.
///
/// The panel takes the keyboard without activating the app, like Spotlight, so it sees the arrow
/// keys and the modifiers being let go without any permission.
@MainActor
final class SwitcherPanelPresenter: SwitcherPresenting {
    /// The panel, while shown.
    private var panel: SwitcherPanel?

    /// Creates a hidden switcher.
    init() {}

    /// The screen with the pointer.
    private var screen: NSScreen? {
        // Where the user is looking.
        NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
    }

    /// The usable size of that screen.
    var screenSize: CGSize {
        // A laptop's, when there's no screen at all.
        screen?.visibleFrame.size ?? CGSize(width: 1440, height: 800)
    }

    /// Shows the switcher.
    /// - Parameters:
    ///   - model: What to show.
    ///   - held: The modifiers keeping it open.
    ///   - input: Receives what the user does.
    func show(
        _ model: SwitcherModel, held: NSEvent.ModifierFlags, input: @escaping @MainActor (SwitcherInput) -> Void
    ) {
        // Replace one that's still up.
        hide()
        // The panel.
        let panel = SwitcherPanel(held: held, input: input)
        // Its content.
        panel.contentView = NSHostingView(rootView: SwitcherView(model: model) { input(.choose($0)) })
        // In the middle of the screen.
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 800)
        // Its size.
        let size = model.layout.size
        // Centered.
        panel.setFrame(
            NSRect(
                x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width,
                height: size.height),
            display: true)
        // Kept.
        self.panel = panel
        // Shown with the keyboard, without activating the app.
        panel.makeKeyAndOrderFront(nil)
        // The keys may have been let go before it got the keyboard.
        if !held.isEmpty, NSEvent.modifierFlags.isDisjoint(with: held) { input(.released) }
    }

    /// Takes it away.
    func hide() {
        // No more input from it.
        panel?.silence()
        // Off screen.
        panel?.orderOut(nil)
        // Released.
        panel = nil
    }
}

/// The switcher's panel: takes keys without activating the app.
private final class SwitcherPanel: NSPanel {
    /// The modifiers keeping it open.
    private let held: NSEvent.ModifierFlags
    /// Receives what the user does.
    private var input: (@MainActor (SwitcherInput) -> Void)?

    /// Creates the panel.
    /// - Parameters:
    ///   - held: The modifiers keeping it open.
    ///   - input: Receives what the user does.
    init(held: NSEvent.ModifierFlags, input: @escaping @MainActor (SwitcherInput) -> Void) {
        // Kept.
        self.held = held
        // The receiver.
        self.input = input
        // A bare panel.
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Above other windows.
        level = .popUpMenu
        // On every Space, also over full-screen apps.
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        // The content draws its own background.
        backgroundColor = .clear
        // Rounded.
        isOpaque = false
        // Lifted off the desktop.
        hasShadow = true
        // Never hidden when another app is active.
        hidesOnDeactivate = false
        // Kept by the presenter, not by AppKit.
        isReleasedWhenClosed = false
        // It shows other apps' windows, so it stays out of captures.
        sharingType = .none
    }

    /// Takes the keyboard.
    override var canBecomeKey: Bool { true }
    /// Never the main window.
    override var canBecomeMain: Bool { false }

    /// Stops reporting, so closing it doesn't count as clicking away.
    func silence() {
        // Nobody's listening.
        input = nil
    }

    /// Clicking elsewhere closes it.
    override func resignKey() {
        // As usual.
        super.resignKey()
        // Away.
        input?(.cancel)
    }

    /// Letting go of the keys switches.
    /// - Parameter event: The modifier change.
    override func flagsChanged(with event: NSEvent) {
        // All of them up.
        if !held.isEmpty, event.modifierFlags.isDisjoint(with: held) { input?(.released) }
    }

    /// Arrows, Tab, Return and Esc; everything else is ignored without a beep.
    /// - Parameter event: The key press.
    override func keyDown(with event: NSEvent) {
        // What it means.
        if let action = SwitcherKeys.input(keyCode: event.keyCode, shift: event.modifierFlags.contains(.shift)) {
            // Reported.
            input?(action)
        }
    }

    /// The same for keys pressed with ⌘, which arrive here instead.
    /// - Parameter event: The key press.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Handled like any other.
        keyDown(with: event)
        // Nobody else needs it.
        return true
    }
}

/// What each key does in the switcher. Pure, so it's unit-tested.
enum SwitcherKeys {
    /// The action for a key, or nil.
    /// - Parameters:
    ///   - keyCode: The virtual key code.
    ///   - shift: Whether Shift is held.
    static func input(keyCode: UInt16, shift: Bool) -> SwitcherInput? {
        // By key.
        switch keyCode {
        // Tab, or ` for the current app's windows.
        case 48, 50: shift ? .previous : .next
        // →.
        case 124: .next
        // ←.
        case 123: .previous
        // ↓.
        case 125: .row(1)
        // ↑.
        case 126: .row(-1)
        // Return, Enter and Space.
        case 36, 76, 49: .commit
        // Esc.
        case 53: .cancel
        // Anything else.
        default: nil
        }
    }
}

/// The grid of windows.
struct SwitcherView: View {
    /// What to show.
    let model: SwitcherModel
    /// Switches to a window.
    let choose: (Int) -> Void

    /// The tiles on a dark panel.
    var body: some View {
        // Follows the selection when the list scrolls.
        ScrollViewReader { proxy in
            // Scrolls only when there are too many windows.
            ScrollView(.vertical) {
                // Fixed columns.
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.fixed(model.layout.tile.width), spacing: SwitcherLayout.spacing),
                        count: model.layout.columns), spacing: SwitcherLayout.spacing
                ) {
                    // Each window.
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        // Its tile.
                        SwitcherTile(
                            item: item, picture: item.window.windowNumber.flatMap { model.pictures[$0] },
                            isSelected: index == model.selection, size: model.layout.tile
                        )
                        // Clicking switches.
                        .onTapGesture { choose(item.id) }
                        // Found by the reader.
                        .id(item.id)
                    }
                }
                // Around the tiles.
                .padding(SwitcherLayout.spacing)
            }
            // Only as tall as it needs.
            .scrollBounceBehavior(.basedOnSize)
            // Keep the selection in view.
            .onChange(of: model.selection) { if let id = model.selected?.id { proxy.scrollTo(id) } }
        }
        // Dark glass.
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.black.opacity(0.82))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.12)))
        )
        // Rounded.
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // White text whatever the system's look.
        .environment(\.colorScheme, .dark)
    }
}

/// One window: its picture or icon, its app and its title.
struct SwitcherTile: View {
    /// The window.
    let item: SwitcherItem
    /// Its picture, with Screen Recording.
    let picture: CGImage?
    /// Whether it's selected.
    let isSelected: Bool
    /// The tile's size.
    let size: CGSize

    /// Picture over title.
    var body: some View {
        // Stacked.
        VStack(spacing: 6) {
            // Picture or icon.
            preview
                // The rest of the tile.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // App icon and title.
            HStack(spacing: 5) {
                // Which app.
                appIcon
                    // As tall as the text.
                    .frame(width: 16, height: 16)
                // Which window.
                Text(verbatim: item.title)
                    // Small.
                    .font(.system(size: 11, weight: .medium))
                    // Dimmed when it's in the Dock.
                    .foregroundStyle(item.window.isMinimized ? .secondary : .primary)
                    // One line.
                    .lineLimit(1)
                    // Both ends of a path matter.
                    .truncationMode(.middle)
                // In the Dock.
                if item.window.isMinimized {
                    // An arrow down.
                    Image(systemName: "arrow.down.to.line")
                        // Small.
                        .font(.system(size: 9))
                        // Quiet.
                        .foregroundStyle(.secondary)
                        // Said in the label.
                        .accessibilityHidden(true)
                }
            }
        }
        // Inside the highlight.
        .padding(8)
        // Every tile the same.
        .frame(width: size.width, height: size.height)
        // The selection.
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.45) : .white.opacity(0.06))
        )
        // All of it is clickable.
        .contentShape(Rectangle())
        // One thing for VoiceOver.
        .accessibilityElement(children: .ignore)
        // Title and app.
        .accessibilityLabel(Text(verbatim: "\(item.title), \(item.app.name)"))
        // Pressable and maybe selected.
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    /// The window's picture, or its app's icon.
    @ViewBuilder private var preview: some View {
        // With Screen Recording.
        if let picture {
            // As captured.
            Image(decorative: picture, scale: 1)
                // Fits the tile.
                .resizable()
                // Its own shape.
                .aspectRatio(contentMode: .fit)
                // Like a window.
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            // A big icon.
            appIcon
                // In the middle.
                .frame(width: size.height * 0.4, height: size.height * 0.4)
        }
    }

    /// The app's icon.
    @ViewBuilder private var appIcon: some View {
        // From Finder's cache.
        if let path = item.app.path {
            // As Finder shows it.
            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable()
        } else {
            // A plain window.
            Image(systemName: "macwindow").resizable().scaledToFit()
        }
    }
}
