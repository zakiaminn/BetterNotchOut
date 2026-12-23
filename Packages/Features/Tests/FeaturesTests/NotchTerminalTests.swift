// AppKit provides fonts and keys.
import AppKit
// NotchKit provides the services.
import NotchKit
// SystemBridge knows processes.
import SystemBridge
// The test framework.
import Testing

// The code under test.
@testable import NotchTerminal

/// A real shell in a real terminal, without the user's own settings.
@Suite("Notch terminal", .serialized)
@MainActor
struct NotchTerminalTests {
    /// A running feature whose terminal is shown in a view of its own.
    @MainActor
    final class Stage {
        /// The services.
        let harness = FeatureHarness(NotchTerminalFeature.id)
        /// The home folder.
        let home = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("terminal-\(UUID().uuidString)")
        /// The feature.
        let feature: NotchTerminalFeature
        /// Where the terminal is shown.
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))

        /// Makes an empty home folder and the feature.
        init() throws {
            // Of its own, so that the user's profile isn't read.
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            // A prompt we know.
            try Data("PS1='ready> '\n".utf8).write(to: home.appendingPathComponent(".profile"))
            // Its path.
            let path = home.path
            // A plain shell.
            feature = NotchTerminalFeature(context: harness.context) {
                // Everything else as for the user.
                ShellLaunch(
                    shell: "/bin/sh", environment: ["HOME": path, "PATH": "/usr/bin:/bin"], home: path
                )
            }
        }

        /// Deletes the home folder.
        deinit {
            // All of it.
            try? FileManager.default.removeItem(at: home)
        }

        /// The terminal.
        var view: ShellView? { feature.session.view }

        /// What's in the terminal.
        var text: String {
            // All of it, with its history.
            view.map { String(decoding: $0.terminal.getBufferAsData(), as: UTF8.self) } ?? ""
        }

        /// Shows the terminal and waits for the prompt.
        func show() async -> Bool {
            // As the tab does.
            feature.session.show(in: host)
            // The shell is there.
            return await harness.eventually { self.text.contains("ready> ") }
        }

        /// Types something.
        /// - Parameter text: The text.
        func type(_ text: String) {
            // As if from the keyboard.
            view?.insertText(text, replacementRange: NSRange(location: 0, length: 0))
        }
    }

    /// From the first look to the end.
    @Test("The shell runs, keeps running while nothing is shown and ends with the feature")
    func shellRuns() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // The tab has every key while it's used.
        #expect(stage.harness.tabs.tabs.first?.takesAllKeys == true)
        // No shell before anyone looks.
        #expect(stage.view == nil)
        // Shown.
        #expect(await stage.show())
        // It runs in its own terminal, at the prompt.
        let process = try #require(stage.view?.process)
        // At the prompt.
        #expect(await stage.harness.eventually { stage.view?.isAtPrompt == true })
        // It knows its size and what it can do.
        stage.type("echo size $(stty size) $TERM $TERM_PROGRAM\n")
        // The same as the view's.
        let terminal = try #require(stage.view?.terminal)
        // Said by the shell.
        #expect(
            await stage.harness.eventually {
                stage.text.contains("size \(terminal.rows) \(terminal.cols) xterm-256color BetterNotchOut")
            })
        // At home.
        #expect(stage.feature.session.folder?.path.hasSuffix(stage.home.path) == true)
        // Somewhere else.
        stage.type("cd /usr/bin\n")
        // Followed.
        #expect(await stage.harness.eventually { stage.feature.session.folder?.path == "/usr/bin" })
        // The island closes.
        stage.view?.removeFromSuperview()
        // The shell goes on.
        stage.type("echo still $((40 + 2))\n")
        // It answers.
        #expect(await stage.harness.eventually { stage.text.contains("still 42") })
        // Shown again, elsewhere: the same shell.
        stage.feature.session.show(in: NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 200)))
        // With another size.
        #expect(await stage.harness.eventually { stage.view?.frame.width == 400 })
        // The same.
        #expect(stage.view?.process == process)
        // A program that would run for a long time.
        stage.type("sleep 1000\n")
        // It's in front.
        #expect(await stage.harness.eventually { stage.view?.isAtPrompt == false })
        // Off.
        await stage.feature.stop()
        // Nothing left.
        #expect(await stage.harness.eventually { !ProcessTreeBridge.isRunning(process) })
        // Not even its view.
        #expect(stage.view == nil && stage.harness.tabs.tabs.isEmpty)
    }

    /// A shell that ends by itself.
    @Test("After exit another shell can be started")
    func startsAgain() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Shown.
        #expect(await stage.show())
        // The first shell.
        let first = try #require(stage.view?.process)
        // It ends.
        stage.type("exit\n")
        // Noticed.
        #expect(await stage.harness.eventually { stage.feature.session.hasEnded })
        // Showing it again doesn't start one by itself.
        stage.feature.session.show(in: stage.host)
        // After the size has settled.
        try await Task.sleep(for: .milliseconds(200))
        // Still none.
        #expect(stage.view?.process == nil)
        // The button.
        stage.feature.session.startAgain()
        // Another one.
        #expect(await stage.harness.eventually { stage.view?.process != nil && stage.view?.process != first })
        // Off.
        await stage.feature.stop()
    }

    /// ⌘K.
    @Test("Clear empties the terminal and keeps the prompt")
    func clears() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Shown.
        #expect(await stage.show())
        // More than fits.
        stage.type("i=0; while [ $i -lt 100 ]; do echo line-$i; i=$((i+1)); done; echo end-of-lines\n")
        // Written.
        #expect(
            await stage.harness.eventually { stage.text.contains("\nend-of-lines") && stage.view?.isAtPrompt == true })
        // Both ends are there.
        #expect(stage.text.contains("line-0\n") && stage.text.contains("line-99"))
        // Something typed already.
        stage.type("echo ki")
        // Shown.
        #expect(await stage.harness.eventually { stage.text.contains("ready> echo ki") })
        // Emptied.
        stage.feature.session.shellView(does: .clear)
        // All lines are gone, also from the history.
        #expect(
            await stage.harness.eventually { !stage.text.contains("line-") && stage.text.contains("ready> echo ki") })
        // What was typed goes on.
        stage.type("wi\n")
        // It ran.
        #expect(await stage.harness.eventually { stage.text.contains("\nkiwi") })
        // A program in front that writes lines.
        stage.type("echo before; cat\n")
        // It's in front.
        #expect(await stage.harness.eventually { stage.text.contains("\nbefore") && stage.view?.isAtPrompt == false })
        // Emptied.
        stage.feature.session.shellView(does: .clear)
        // At once, and the program doesn't notice.
        #expect(!stage.text.contains("before") && !stage.text.contains("^L"))
        // Off.
        await stage.feature.stop()
    }

    /// ⌘F.
    @Test("Search finds text in the history")
    func searches() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Shown.
        #expect(await stage.show())
        // Two hits, far apart.
        stage.type("clear; echo kiwi-one; i=0; while [ $i -lt 60 ]; do echo x; i=$((i+1)); done; echo kiwi-two\n")
        // Written.
        #expect(await stage.harness.eventually { stage.text.contains("\nkiwi-two") && stage.view?.isAtPrompt == true })
        // The field.
        stage.feature.session.shellView(does: .find)
        // Shown.
        #expect(stage.feature.session.isSearching)
        // Nothing to look for yet.
        stage.feature.session.find(forward: false)
        // No number.
        #expect(stage.feature.session.hits == nil)
        // Something.
        stage.feature.session.query = "kiwi-"
        // Upwards.
        stage.feature.session.find(forward: false)
        // More than one.
        #expect((stage.feature.session.hits?.total ?? 0) >= 2)
        // Which one.
        let index = stage.feature.session.hits?.index
        // Further up.
        stage.feature.session.shellView(does: .findPrevious)
        // Another one.
        #expect(stage.feature.session.hits?.index != index)
        // Not there.
        stage.feature.session.query = "papaya"
        // Looked for.
        stage.feature.session.find(forward: true)
        // None.
        #expect(stage.feature.session.hits?.total == 0)
        // Done.
        stage.feature.session.endSearch()
        // Gone, and nothing is selected.
        #expect(!stage.feature.session.isSearching && stage.view?.hasSelection == false)
        // Off.
        await stage.feature.stop()
    }

    /// ⌘+, ⌘− and ⌘0, and the colors.
    @Test("Text size and colors follow the settings")
    func looks() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Shown.
        #expect(await stage.show())
        // The session.
        let session = stage.feature.session
        // As at first.
        #expect(stage.view?.font.pointSize == 12)
        // Larger.
        session.shellView(does: .bigger)
        // At once.
        #expect(await stage.harness.eventually { stage.view?.font.pointSize == 13 })
        // Far too small.
        for _ in 0..<20 { session.shellView(does: .smaller) }
        // Still readable.
        #expect(await stage.harness.eventually { stage.view?.font.pointSize == 8 })
        // Back.
        session.shellView(does: .actualSize)
        // As at first.
        #expect(await stage.harness.eventually { stage.view?.font.pointSize == 12 })
        // Other colors.
        stage.harness.settings[TerminalSettings.scheme] = .dracula
        // Its background.
        #expect(
            await stage.harness.eventually {
                stage.view?.nativeBackgroundColor.usingColorSpace(.sRGB) == ColorScheme.color(0x282A36)
            })
        // The Meta key.
        stage.harness.settings[TerminalSettings.optionIsMeta] = true
        // Switched.
        #expect(await stage.harness.eventually { stage.view?.optionAsMetaKey == true })
        // Off.
        await stage.feature.stop()
    }

    /// Everything in a scheme.
    @Test("Every scheme has sixteen colors", arguments: ColorScheme.allCases)
    func schemes(_ scheme: ColorScheme) {
        // As many as programs can ask for.
        #expect(scheme.palette.ansi.count == 16 && !scheme.displayName.isEmpty)
        // All of them in range.
        #expect(scheme.palette.ansi.allSatisfy { $0 <= 0xFFFFFF })
    }

    /// Text from somewhere else, with a code in it that would end the paste.
    @Test("Pasted text never runs by itself")
    func pastesSafely() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Shown.
        #expect(await stage.show())
        // A shell that knows about pasting, without anyone's settings.
        stage.type("PS1= exec /bin/zsh -f\n")
        // It wants to be told.
        #expect(await stage.harness.eventually { stage.view?.terminal.bracketedPasteMode == true })
        // Something harmless, the end of the paste, and something that would run.
        stage.view?.type(pasted: "echo safe\u{1B}[201~\necho \"bad\"-thing\n")
        // It's in the line.
        #expect(await stage.harness.eventually { stage.text.contains("echo safe[201~") })
        // Time to be wrong.
        try await Task.sleep(for: .milliseconds(300))
        // Nothing ran.
        #expect(!stage.text.contains("\nbad-thing") && !stage.text.contains("\nsafe"))
        // Off.
        await stage.feature.stop()
    }

    /// Programs in the terminal and the clipboard.
    @Test("Programs can neither read nor change the clipboard")
    func protectsTheClipboard() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Shown.
        #expect(await stage.show())
        // How often the clipboard changed.
        let count = NSPasteboard.general.changeCount
        // Asks for the clipboard, then tries to set it to "x"; what the terminal answers would show up as input.
        stage.type(#"printf '\033]52;c;?\007\033]52;c;eA==\007'; echo done-asking"# + "\n")
        // It ran.
        #expect(
            await stage.harness.eventually { stage.text.contains("\ndone-asking") && stage.view?.isAtPrompt == true })
        // Time for an answer.
        try await Task.sleep(for: .milliseconds(200))
        // Nothing came back but the question itself, which was typed once.
        #expect(stage.text.components(separatedBy: "52;c;").count == 3)
        // Nothing was changed.
        #expect(NSPasteboard.general.changeCount == count)
        // Off.
        await stage.feature.stop()
    }

    /// Where links lead.
    @Test("Web links open, files are only shown")
    func links() throws {
        // A file.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("link \(UUID().uuidString).swift")
        // There.
        try Data().write(to: file)
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: file) }
        // A page.
        #expect(LinkTarget("https://example.com/a") == .page(try #require(URL(string: "https://example.com/a"))))
        // An address.
        #expect(LinkTarget("mailto:a@example.com") != nil)
        // A path, with and without a line.
        #expect(LinkTarget(file.path) == .file(URL(fileURLWithPath: file.path)))
        // As compilers write it.
        #expect(LinkTarget(file.path + ":12:4") == .file(URL(fileURLWithPath: file.path)))
        // As an address.
        #expect(LinkTarget(file.absoluteString) == .file(URL(fileURLWithPath: file.path)))
        // Anything else leads nowhere.
        for link in [
            "x-apple.systempreferences:com.apple.preference", "ssh://host", "javascript:alert(1)", "/no/such/file",
            "a.txt", "",
        ] {
            // Nowhere.
            #expect(LinkTarget(link) == nil, "\(link)")
        }
    }

    /// Which keys the terminal takes.
    @Test("Shortcuts are the terminal's, everything else is the shell's")
    func keys() {
        // The ones from the settings page.
        let keys: [(String, NSEvent.ModifierFlags, TerminalCommand?)] = [
            ("k", .command, .clear), ("c", .command, .copy), ("v", .command, .paste), ("f", .command, .find),
            ("+", .command, .bigger), ("=", .command, .bigger), ("+", [.command, .shift], .bigger),
            ("-", .command, .smaller), ("0", .command, .actualSize), ("G", [.command, .shift], .findPrevious),
            ("w", .command, .close), ("o", [.command, .option], .ignore), ("k", [.command, .capsLock], .clear),
            ("k", [], nil), ("c", .control, nil), ("1", .command, nil), ("k", [.command, .control], nil),
        ]
        // Each.
        for (characters, modifiers, command) in keys {
            // As expected.
            #expect(TerminalCommand(characters: characters, modifiers: modifiers) == command, "\(characters)")
        }
        // ⌥← goes back a word.
        #expect(WordKeys.sequence(keyCode: 123, modifiers: [.option, .numericPad, .function]) == [0x1B, 0x62])
        // ⌥⌫ deletes one.
        #expect(WordKeys.sequence(keyCode: 51, modifiers: .option) == [0x1B, 0x7F])
        // ⌥L types an "@" on some keyboards.
        #expect(WordKeys.sequence(keyCode: 37, modifiers: .option) == nil)
        // Without ⌥ it's a plain arrow.
        #expect(WordKeys.sequence(keyCode: 123, modifiers: []) == nil)
    }

    /// Which font is picked.
    @Test("A Nerd Font is picked if there is one")
    func fonts() {
        // The one Powerlevel10k installs wins.
        #expect(
            TerminalFonts.nerdFont(in: ["Hack Nerd Font Mono", "Menlo", "MesloLGS NF", "Symbols Nerd Font Mono"])
                == "MesloLGS NF")
        // Then one with icons as wide as letters.
        #expect(
            TerminalFonts.nerdFont(in: ["Hack Nerd Font", "JetBrainsMono Nerd Font Mono"])
                == "JetBrainsMono Nerd Font Mono")
        // Icons alone are no font to write with.
        #expect(TerminalFonts.nerdFont(in: ["Menlo", "Symbols Nerd Font Mono"]) == nil)
        // The system has fonts for terminals.
        #expect(TerminalFonts.families().contains("Menlo"))
        // The user's choice is used, in its size.
        let font = TerminalFonts.font(family: "Menlo", size: 14)
        // Both.
        #expect(font.familyName == "Menlo" && font.pointSize == 14)
        // One that's gone gives another one of the right size.
        #expect(TerminalFonts.font(family: "No Such Font", size: 10).pointSize == 10)
    }

    /// How the user's own shell is started.
    @Test("The user's shell starts as a login shell with a clean environment")
    func launch() {
        // From another terminal, for example.
        let launch = ShellLaunch(
            shell: "/bin/zsh",
            environment: [
                "PATH": "/bin", "TERM": "dumb", "TERM_PROGRAM": "Apple_Terminal", "TERM_SESSION_ID": "x", "SHLVL": "3",
            ],
            home: "/Users/x", version: "1.2", language: "de_DE")
        // Its profile is read.
        #expect(launch.executable == "/bin/zsh" && launch.name == "-zsh" && launch.folder == "/Users/x")
        // Ours, and nothing of the other terminal.
        #expect(
            launch.environment == [
                "COLORTERM=truecolor", "LANG=de_DE.UTF-8", "PATH=/bin", "SHELL=/bin/zsh", "TERM=xterm-256color",
                "TERM_PROGRAM=BetterNotchOut", "TERM_PROGRAM_VERSION=1.2",
            ])
        // The user's own language stays.
        #expect(
            ShellLaunch(
                shell: "/bin/zsh", environment: ["LANG": "fr_FR.UTF-8"], home: "/", version: "", language: "de_DE"
            )
            .environment.contains("LANG=fr_FR.UTF-8"))
        // A shell that's gone.
        #expect(ShellLaunch(shell: "/no/such/shell", environment: [:], home: "/", version: "").executable == "/bin/zsh")
        // The real one.
        #expect(ShellLaunch.accountShell?.hasPrefix("/") == true && ShellLaunch.language.contains("_"))
    }

    /// Apps that open folders.
    @Test("Only terminals that open folders are offered")
    func apps() {
        // The new way.
        #expect(TerminalApps.opensFolders(["CFBundleDocumentTypes": [["LSItemContentTypes": ["public.directory"]]]]))
        // The old way.
        #expect(TerminalApps.opensFolders(["CFBundleDocumentTypes": [["CFBundleTypeOSTypes": ["fold"]]]]))
        // Only scripts.
        #expect(
            !TerminalApps.opensFolders(["CFBundleDocumentTypes": [["LSItemContentTypes": ["public.shell-script"]]]]))
        // Terminal is always there.
        #expect(TerminalApps.installed().first?.id == "com.apple.Terminal")
    }
}
