// AppKit hosts the view.
import AppKit
// NotchKit provides settings.
import NotchKit
// Observation updates the tab.
import Observation
// SwiftTerm searches the text.
import SwiftTerm
// SystemBridge knows the shell's folder.
import SystemBridge

/// The one terminal of the app: a shell that starts when its tab is first shown and goes on running while
/// the island is closed.
@MainActor
@Observable
final class TerminalSession: ShellViewDelegate {
    /// Whether the shell has ended; the tab offers to start another.
    private(set) var hasEnded = false
    /// Whether the search field is shown.
    var isSearching = false
    /// The text that's searched for.
    var query = ""
    /// The current hit and how many there are, once something was searched for.
    private(set) var hits: (index: Int, total: Int)?

    /// The terminal, from the first time its tab is shown.
    @ObservationIgnored private(set) var view: ShellView?
    /// The settings.
    @ObservationIgnored private let settings: SettingsStore
    /// How the shell is started.
    @ObservationIgnored private let launch: @MainActor () -> ShellLaunch
    /// Closes the island.
    @ObservationIgnored var onClose: @MainActor () -> Void = {}
    /// Waits until the island has its final size.
    @ObservationIgnored private var settling: Task<Void, Never>?

    /// Creates a session without a shell.
    /// - Parameters:
    ///   - settings: The settings.
    ///   - launch: How the shell is started.
    init(settings: SettingsStore, launch: @escaping @MainActor () -> ShellLaunch) {
        // Kept.
        self.settings = settings
        // Kept.
        self.launch = launch
    }

    // MARK: Showing it

    /// Puts the terminal into the island and starts the shell if there's none.
    /// - Parameter host: The view it goes into. If the tab is open on two displays, the last one has it.
    func show(in host: NSView) {
        // The one there is, or a new one.
        let view = self.view ?? makeView()
        // Moved here.
        if view.superview !== host { host.addSubview(view) }
        // The size, and then the shell.
        fit(to: host.bounds.size)
        // Typing goes there as soon as the island has the keyboard.
        host.window?.makeFirstResponder(view)
    }

    /// Makes the terminal as large as its place, once that has stopped changing.
    ///
    /// Each new size makes the shell draw its prompt again, so the steps of an animation must not reach it.
    /// - Parameter size: The size of its place.
    func fit(to size: NSSize) {
        // The last size counts.
        settling?.cancel()
        // Nothing to see.
        guard let view, size.width > 40, size.height > 20 else { return }
        // In a moment.
        settling = Task { [weak self] in
            // Longer than a frame, shorter than anyone notices.
            try? await Task.sleep(for: .milliseconds(120))
            // Another size came.
            guard !Task.isCancelled, let self else { return }
            // Now.
            if view.frame.size != size { view.frame = NSRect(origin: .zero, size: size) }
            // The shell starts with the right size.
            self.startIfNeeded()
        }
    }

    /// Creates the terminal.
    private func makeView() -> ShellView {
        // With the user's font.
        let view = ShellView(font: font)
        // Keys come here.
        view.session = self
        // Kept.
        self.view = view
        // With the user's colors.
        applySettings()
        // Without a shell so far.
        return view
    }

    // MARK: The shell

    /// Starts a shell unless one runs or has just ended.
    private func startIfNeeded() {
        // One after the other.
        guard let view, view.process == nil, !hasEnded else { return }
        // The user's.
        view.start(launch())
    }

    /// Starts another shell after the last one has ended.
    func startAgain() {
        // A new one.
        hasEnded = false
        // Below what the last one wrote.
        startIfNeeded()
    }

    /// Ends the shell and forgets the terminal.
    func stop() {
        // No size any more.
        settling?.cancel()
        // The shell and what it runs.
        view?.end()
        // Out of the island.
        view?.removeFromSuperview()
        // With everything in it.
        view = nil
        // As new.
        (hasEnded, isSearching, query, hits) = (false, false, "", nil)
    }

    /// The shell has ended, usually because the user typed "exit".
    func shellViewDidEnd() {
        // Offered again.
        hasEnded = true
    }

    /// The folder the shell is in.
    var folder: URL? {
        // The system knows it, whatever the shell is.
        view?.process.flatMap(ProcessTreeBridge.workingDirectory(of:)).map { URL(fileURLWithPath: $0) }
    }

    // MARK: Looks

    /// The user's font.
    private var font: NSFont {
        // In the user's size.
        TerminalFonts.font(
            family: settings[TerminalSettings.font],
            size: CGFloat(TerminalSettings.size(settings[TerminalSettings.fontSize])))
    }

    /// Uses the font and colors from the settings.
    func applySettings() {
        // Nothing to change yet.
        guard let view else { return }
        // Only another font: a new one draws the shell's prompt again.
        if view.font != font { view.font = font }
        // The colors.
        settings[TerminalSettings.scheme].apply(to: view)
        // What ⌥ does.
        view.optionAsMetaKey = settings[TerminalSettings.optionIsMeta]
        // Drawn again.
        view.needsDisplay = true
    }

    /// Changes the size of the text.
    /// - Parameter change: In points.
    private func resizeText(by change: Double) {
        // Within limits; the settings tell us back.
        settings[TerminalSettings.fontSize] = TerminalSettings.size(settings[TerminalSettings.fontSize] + change)
    }

    // MARK: Keys

    /// Does what a key asks for.
    /// - Parameter command: The key's meaning.
    func shellView(does command: TerminalCommand) {
        // Only with a terminal.
        guard let view else { return }
        // By meaning.
        switch command {
        // Empty.
        case .clear: view.clear()
        // Without a selection the clipboard stays as it is.
        case .copy: if view.hasSelection { view.copy(self) }
        // Typed in.
        case .paste: view.paste(self)
        // Everything.
        case .selectAll: view.selectAll(self)
        // The field.
        case .find: isSearching = true
        // Forward.
        case .findNext: find(forward: true)
        // Back.
        case .findPrevious: find(forward: false)
        // Larger.
        case .bigger: resizeText(by: 1)
        // Smaller.
        case .smaller: resizeText(by: -1)
        // As at first.
        case .actualSize: settings[TerminalSettings.fontSize] = TerminalSettings.fontSize.defaultValue
        // Away.
        case .close: onClose()
        // Swallowed.
        case .ignore: break
        }
    }

    // MARK: Search

    /// Goes to the next or the previous hit. The newest text is at the bottom, so a search begins there and
    /// goes up.
    /// - Parameter forward: Whether to go down.
    func find(forward: Bool) {
        // Something to look for.
        guard let view, !query.isEmpty else {
            // Nothing.
            hits = nil
            // Done.
            return
        }
        // Selected and shown.
        _ = forward ? view.findNext(query) : view.findPrevious(query)
        // Which one of how many.
        hits = view.searchMatchSummary(query)
    }

    /// Ends the search and gives typing back to the shell.
    func endSearch() {
        // The field goes.
        (isSearching, hits) = (false, nil)
        // The hit isn't selected any more.
        view?.clearSearch()
        // Back to the shell.
        focus()
    }

    /// Lets typing go to the shell.
    func focus() {
        // If it's on screen.
        view?.window?.makeFirstResponder(view)
    }
}
