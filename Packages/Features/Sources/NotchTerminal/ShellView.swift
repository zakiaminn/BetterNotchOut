// AppKit provides views and the clipboard.
import AppKit
// SwiftTerm draws the terminal and talks to the shell.
@preconcurrency import SwiftTerm

/// What the terminal tells its session.
@MainActor
protocol ShellViewDelegate: AnyObject {
    /// The user pressed a key that isn't for the shell.
    /// - Parameter command: What it does.
    func shellView(does command: TerminalCommand)
    /// The shell has ended.
    func shellViewDidEnd()
}

/// The terminal's view, with a shell behind it.
///
/// It's built from SwiftTerm's view and its connection to a process, rather than from the class that has
/// both, because that one lets any program in the terminal read the clipboard and open files.
final class ShellView: TerminalView {
    /// The connection to the shell.
    private var shell: LocalProcess?
    /// What SwiftTerm calls; it keeps no strong reference.
    private var bridge: ShellBridge?
    /// Hears about keys and the end.
    weak var session: (any ShellViewDelegate)?
    /// Whether the history is emptied again once the shell has answered.
    private var clearsAfterOutput = false

    /// The most lines that are kept.
    static let history = 5000

    /// Creates a terminal without a shell.
    /// - Parameter font: Its font.
    convenience init(font: NSFont) {
        // Pictures may come as data, not as the name of a file; that's the default, said again here.
        var options = TerminalOptions(scrollback: Self.history)
        // None of them.
        options.kittyGraphics.localMediaPolicy = []
        // A size to start with; the island sets the real one.
        self.init(frame: NSRect(x: 0, y: 0, width: 560, height: 200), font: font, options: options)
        // ⌥ types characters such as @ and [ on many keyboards.
        optionAsMetaKey = false
        // No sound for every mistake in a shell; the view flashes.
        bellStyle = .visual
        // The answers to SwiftTerm.
        let bridge = ShellBridge(view: self)
        // Kept.
        self.bridge = bridge
        // Told about keys.
        terminalDelegate = bridge
        // Says something to VoiceOver.
        setAccessibilityLabel(String(localized: "Terminal", bundle: .module))
    }

    // MARK: The shell

    /// The shell's process, while it runs.
    var process: pid_t? {
        // None before the start and after the end.
        shell.flatMap { $0.running ? $0.shellPid : nil }
    }

    /// Whether the shell itself waits for input, rather than a program it runs.
    var isAtPrompt: Bool {
        // The group in front is the shell's own.
        guard let shell, shell.running else { return false }
        // Asked from the terminal's device.
        return tcgetpgrp(shell.childfd) == shell.shellPid
    }

    /// Starts a shell.
    /// - Parameter launch: Which one.
    func start(_ launch: ShellLaunch) {
        // Never two.
        guard process == nil, let bridge else { return }
        // A new connection.
        let shell = LocalProcess(delegate: bridge)
        // Kept.
        self.shell = shell
        // Runs.
        shell.startProcess(
            executable: launch.executable, args: [], environment: launch.environment, execName: launch.name,
            currentDirectory: launch.folder)
    }

    /// Ends the shell and what it runs, as closing a terminal's window does.
    func end() {
        // Nothing to end.
        guard let shell else { return }
        // Its process.
        let process = shell.running ? shell.shellPid : 0
        // Nobody wants to hear about it.
        self.shell = nil
        // Hangs up: the kernel tells everything in this terminal.
        shell.terminate()
        // The shell as well, in case it was only told to end, which shells ignore.
        guard process > 0 else { return }
        // Hung up.
        kill(process, SIGHUP)
        // Its result is taken in the background, so that it doesn't stay behind as a dead entry.
        DispatchQueue.global(qos: .utility).async {
            // Not needed.
            var status: Int32 = 0
            // A second is plenty.
            for _ in 0..<20 where waitpid(process, &status, WNOHANG) == 0 { usleep(50_000) }
            // It didn't listen.
            if waitpid(process, &status, WNOHANG) == 0 {
                // Now it does.
                kill(process, SIGKILL)
                // Taken.
                waitpid(process, &status, 0)
            }
        }
    }

    /// Sends something to the shell.
    /// - Parameter data: The bytes.
    fileprivate func toShell(_ data: ArraySlice<UInt8>) {
        // If there is one.
        shell?.send(data: data)
    }

    /// Shows what the shell writes.
    /// - Parameter data: The bytes.
    fileprivate func fromShell(_ data: ArraySlice<UInt8>) {
        // Drawn.
        feed(byteArray: data)
        // The prompt is there again after ⌘K.
        guard clearsAfterOutput else { return }
        // Once.
        clearsAfterOutput = false
        // What it pushed up.
        clearScrollback()
    }

    /// Tells the shell how large the terminal is.
    fileprivate func sizeDidChange() {
        // Only a running one.
        guard let shell, shell.running else { return }
        // In characters.
        var size = windowSize
        // Told; programs redraw themselves.
        _ = PseudoTerminalHelpers.setWinSize(masterPtyDescriptor: shell.childfd, windowSize: &size)
    }

    /// The terminal's size in characters.
    fileprivate var windowSize: winsize {
        // Both, without the size in pixels, which hardly anything needs.
        winsize(
            ws_row: UInt16(clamping: terminal.rows), ws_col: UInt16(clamping: terminal.cols), ws_xpixel: 0, ws_ypixel: 0
        )
    }

    /// The shell has ended.
    /// - Parameter process: Its connection.
    fileprivate func shellEnded(_ process: LocalProcess) {
        // An old one.
        guard process === shell else { return }
        // Gone.
        shell = nil
        // Told.
        session?.shellViewDidEnd()
    }

    // MARK: What the keys do

    /// Empties the terminal and its history, and keeps the prompt.
    func clear() {
        // At the prompt the shell does it best: it draws its prompt again at the top, however many lines it has.
        if isAtPrompt {
            // The history now, and what goes there next once the shell has answered.
            clearScrollback()
            // Asked for.
            clearsAfterOutput = true
            // ⌃L, which every shell knows.
            toShell([0x0C])
        } else if !terminal.isCurrentBufferAlternate {
            // A program that writes line after line: everything it wrote goes. Editors keep their screen.
            feed(text: "\u{1B}[H\u{1B}[2J")
            // The history, too.
            clearScrollback()
        }
    }

    /// Pastes the clipboard.
    /// - Parameter sender: Who asks; not needed.
    override func paste(_ sender: Any) {
        // Only text.
        if let text = NSPasteboard.general.string(forType: .string) { type(pasted: text) }
    }

    /// Types text that comes from somewhere else. SwiftTerm would send it as it is, and a code hidden in it could
    /// end the paste early, so that a shell runs the rest at once.
    /// - Parameter text: The text.
    func type(pasted text: String) {
        // Without codes: what's left can be seen, apart from line breaks and tabs.
        let clean = String(
            String.UnicodeScalarView(
                text.unicodeScalars.filter {
                    $0.properties.generalCategory != .control || "\n\r\t".contains(Character($0))
                }
            ))
        // Whether the program wants to know that it's a paste; shells wait for Return then.
        let marks = terminal.bracketedPasteMode
        // Begins.
        if marks { send(txt: "\u{1B}[200~") }
        // The text.
        send(txt: clean)
        // Ends.
        if marks { send(txt: "\u{1B}[201~") }
    }

    /// Whether some text is selected.
    var hasSelection: Bool {
        // Asked from the view.
        selectionActive
    }

    // MARK: Events

    /// A click makes the island take the keyboard.
    override var needsPanelToBecomeKey: Bool {
        // Always.
        true
    }

    /// The first click already selects text.
    /// - Parameter event: The click.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        // Always.
        true
    }

    /// Takes the keys that aren't for the shell.
    /// - Parameter event: The key.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        // Only while typing goes here.
        guard event.type == .keyDown, window?.firstResponder === self,
            let command = TerminalCommand(
                characters: event.charactersIgnoringModifiers ?? "", modifiers: event.modifierFlags)
        else { return super.performKeyEquivalent(with: event) }
        // Done.
        session?.shellView(does: command)
        // Handled.
        return true
    }

    /// Moves by words with ⌥, unless ⌥ is the Meta key; then SwiftTerm does.
    /// - Parameter events: The keys.
    override func interpretKeyEvents(_ events: [NSEvent]) {
        // One of the three.
        if let event = events.first, events.count == 1, !hasMarkedText(),
            let bytes = WordKeys.sequence(keyCode: event.keyCode, modifiers: event.modifierFlags)
        {
            // For the shell.
            return send(bytes)
        }
        // Everything else types.
        super.interpretKeyEvents(events)
    }
}

/// Answers SwiftTerm's questions. What a program in the terminal may do is decided here.
///
/// SwiftTerm calls it on the main thread only, which its protocols can't say.
private final class ShellBridge: TerminalViewDelegate, LocalProcessDelegate, @unchecked Sendable {
    /// The view it answers for.
    private weak var view: ShellView?

    /// Creates the answers for a view.
    /// - Parameter view: The view.
    init(view: ShellView) {
        // Kept.
        self.view = view
    }

    /// Runs something on the view. SwiftTerm calls everything here on the main thread.
    /// - Parameter work: What to do.
    private func onView(_ work: @MainActor (ShellView) -> Void) {
        // Always true.
        MainActor.assumeIsolated {
            // Unless it's gone.
            if let view { work(view) }
        }
    }

    /// The user typed something.
    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        // For the shell.
        onView { $0.toShell(data) }
    }

    /// The view has another size.
    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        // For the shell.
        onView { $0.sizeDidChange() }
    }

    /// The shell wrote something.
    func dataReceived(slice: ArraySlice<UInt8>) {
        // Shown.
        onView { $0.fromShell(slice) }
    }

    /// The shell has ended.
    func processTerminated(_ source: LocalProcess, exitCode: Int32?) {
        // Told.
        onView { $0.shellEnded(source) }
    }

    /// How large the terminal is when the shell starts.
    func getWindowSize() -> winsize {
        // The view's own size.
        var size = winsize(ws_row: 24, ws_col: 80, ws_xpixel: 0, ws_ypixel: 0)
        // Asked.
        onView { size = $0.windowSize }
        // In characters.
        return size
    }

    /// The user clicked a link while holding ⌘.
    ///
    /// What a link says and where it leads can differ, and any file could be its target. So web pages open,
    /// files are only shown in the Finder, and nothing else happens.
    func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        // By kind.
        switch LinkTarget(link) {
        // In the browser.
        case .page(let url): NSWorkspace.shared.open(url)
        // In the Finder.
        case .file(let url): NSWorkspace.shared.activateFileViewerSelecting([url])
        // Nowhere.
        case nil: break
        }
    }

    /// A program wants to change the clipboard. It can't: something copied by a page's text could end up in
    /// the next paste.
    func clipboardCopy(source: TerminalView, content: Data) {}

    /// A program wants to read the clipboard. It can't: it may run on another computer.
    func clipboardRead(source: TerminalView) -> Data? {
        // Nothing.
        nil
    }

    /// The bell: the view flashes, there's no sound.
    func bell(source: TerminalView) {}
    /// The title isn't shown.
    func setTerminalTitle(source: TerminalView, title: String) {}
    /// The folder is asked from the system, not from the shell.
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    /// Nothing depends on the scroll position.
    func scrolled(source: TerminalView, position: Double) {}
    /// Nothing depends on what was drawn.
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    /// Commands for iTerm aren't ours.
    func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
}

/// Where a link in the terminal may lead.
enum LinkTarget: Equatable {
    /// A web page, or a new email.
    case page(URL)
    /// A file on this Mac.
    case file(URL)

    /// Reads a link.
    /// - Parameter link: An address, or the path of a file, maybe with a line number.
    init?(_ link: String) {
        // An address.
        if let url = URL(string: link), let scheme = url.scheme?.lowercased() {
            // The web and email.
            if ["http", "https", "mailto"].contains(scheme) {
                // Open it.
                self = .page(url)
                // Done.
                return
            }
            // A file's address; "file.swift:12" looks like one with a scheme, too, and goes on below.
            if scheme == "file" {
                // Only a file that's there.
                guard FileManager.default.fileExists(atPath: url.path) else { return nil }
                // Show it.
                self = .file(URL(fileURLWithPath: url.path))
                // Done.
                return
            }
        }
        // A path.
        var path = (link as NSString).expandingTildeInPath
        // Without the line number that compilers add.
        if !FileManager.default.fileExists(atPath: path),
            let end = path.range(of: #":[0-9]+(:[0-9]+)?:?$"#, options: .regularExpression)
        {
            // Cut off.
            path = String(path[..<end.lowerBound])
        }
        // Only a whole path to something that's there.
        guard path.hasPrefix("/"), FileManager.default.fileExists(atPath: path) else { return nil }
        // Show it.
        self = .file(URL(fileURLWithPath: path))
    }
}
