// AppKit hosts the terminal.
import AppKit
// NotchKit shortens paths.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws.
import SwiftUI

/// The tab: a thin bar over the terminal.
struct TerminalTab: View {
    /// The terminal.
    @Bindable var session: TerminalSession
    /// Opens the folder in the user's terminal app.
    let openFolder: @MainActor () -> Void
    /// The shell's folder.
    @State private var folder: URL?
    /// Whether typing goes to the search field.
    @FocusState private var isFieldFocused: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The bar and the terminal.
    var body: some View {
        // Close together.
        VStack(spacing: 6) {
            // The bar.
            HStack(spacing: 10) {
                // The search, or where the shell is.
                if session.isSearching { search } else { place }
            }
            .frame(height: 22)
            // The terminal.
            TerminalHost(session: session)
                // A word when the shell has ended.
                .overlay(alignment: .bottom) { if session.hasEnded { ended } }
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .foregroundStyle(theme.primary)
        .islandTabLayout()
        // The folder changes with every "cd"; it's looked up while someone can see it.
        .whileVisible(every: .seconds(1)) {
            // Asked from the system.
            let current = session.folder
            // Only a new one.
            if current != folder { folder = current }
        }
    }

    /// The folder and the buttons.
    @ViewBuilder private var place: some View {
        // The name is enough; the whole path is in the tip.
        Label(folder.map { UserHome.abbreviated($0.path) } ?? "~", systemImage: "folder")
            .font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(1).truncationMode(.head)
        // Apart.
        Spacer(minLength: 0)
        // The search.
        button("magnifyingglass", String(localized: "Find (⌘F)", bundle: .module)) { session.isSearching = true }
        // Somewhere with more room.
        button(
            "macwindow.badge.plus", String(localized: "Open this folder in your terminal app", bundle: .module),
            action: openFolder)
    }

    /// The field, the hits and the arrows.
    @ViewBuilder private var search: some View {
        // Return goes to the next one up.
        TextField(text: $session.query) { Text("Find", bundle: .module) }
            .textFieldStyle(.plain).font(theme.font(.caption)).focused($isFieldFocused)
            .onSubmit { session.find(forward: false) }
            .onExitCommand { session.endSearch() }
            .onAppear { isFieldFocused = true }
            .onChange(of: session.query) { session.find(forward: false) }
        // How many.
        if let hits = session.hits {
            // Which one.
            Text(verbatim: hits.total == 0 ? "0" : "\(hits.index)/\(hits.total)")
                .font(theme.font(.caption)).monospacedDigit().foregroundStyle(theme.secondary)
        }
        // Up.
        button("chevron.up", String(localized: "Previous (⇧⌘G)", bundle: .module)) { session.find(forward: false) }
        // Down.
        button("chevron.down", String(localized: "Next (⌘G)", bundle: .module)) { session.find(forward: true) }
        // Away.
        button("xmark", String(localized: "Done", bundle: .module)) { session.endSearch() }
    }

    /// What's shown after "exit".
    private var ended: some View {
        // On one line.
        HStack(spacing: 10) {
            // What happened.
            Text("The shell has ended.", bundle: .module).font(theme.font(.caption))
            // Another one.
            Button(String(localized: "Start Again", bundle: .module)) {
                // Below the old text.
                session.startAgain()
                // Ready to type.
                session.focus()
            }
            .buttonStyle(IslandPillButtonStyle(isProminent: true))
        }
        .padding(8)
        .background(Capsule().fill(.black.opacity(0.7)))
        .padding(.bottom, 8)
    }

    /// A small button with an icon.
    /// - Parameters:
    ///   - image: The icon.
    ///   - help: What it does.
    ///   - action: Does it.
    private func button(_ image: String, _ help: String, action: @escaping @MainActor () -> Void) -> some View {
        // Without a frame.
        Button(action: action) { Image(systemName: image).font(theme.font(.caption)).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(theme.secondary).help(help).accessibilityLabel(help)
    }
}

/// The place of the terminal in the tab.
private struct TerminalHost: NSViewRepresentable {
    /// The terminal.
    let session: TerminalSession

    /// Creates the place.
    func makeNSView(context: Context) -> TerminalHostView { TerminalHostView(session: session) }

    /// Nothing changes.
    func updateNSView(_ view: TerminalHostView, context: Context) {}
}

/// Takes the terminal in when it comes on screen and tells it how much room there is.
private final class TerminalHostView: NSView {
    /// The terminal.
    private let session: TerminalSession

    /// Creates an empty place.
    /// - Parameter session: The terminal.
    init(session: TerminalSession) {
        // Kept.
        self.session = session
        // Sized by SwiftUI.
        super.init(frame: .zero)
        // Nothing sticks out while the island opens.
        clipsToBounds = true
    }

    /// Not from a file.
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        // Never called.
        nil
    }

    /// Top to bottom, so that the terminal stays at the top while the island opens.
    override var isFlipped: Bool {
        // As in SwiftUI.
        true
    }

    /// Takes the terminal in.
    override func viewDidMoveToWindow() {
        // As usual.
        super.viewDidMoveToWindow()
        // On screen.
        if window != nil { session.show(in: self) }
    }

    /// Tells the terminal about a new size.
    /// - Parameter newSize: The size.
    override func setFrameSize(_ newSize: NSSize) {
        // As usual.
        super.setFrameSize(newSize)
        // Only if it's here.
        if window != nil, session.view?.superview === self { session.fit(to: newSize) }
    }
}
