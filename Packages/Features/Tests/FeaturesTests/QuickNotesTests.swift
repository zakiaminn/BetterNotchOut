// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the settings store and context.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import QuickNotes

/// Records the scripts it's given instead of running them, so tests never touch Notes.
actor NotesScriptRecorder: AppleScriptRunning {
    /// Every script received.
    private(set) var scripts: [String] = []
    /// An error to throw instead of succeeding, if any.
    private var failure: AppleScriptError?

    /// Creates a recorder.
    /// - Parameter failure: An error to throw, or nil to succeed.
    init(failure: AppleScriptError? = nil) {
        // Keep it.
        self.failure = failure
    }

    /// Records the script and never runs it.
    /// - Parameter source: The script.
    func run(_ source: String) throws {
        // Record it.
        scripts.append(source)
        // Fail when asked to.
        if let failure { throw failure }
    }
}

/// Reads an AppleScript string literal back, the way AppleScript would, to prove escaping keeps
/// any text inside one string.
enum AppleScriptLiteral {
    /// The literal's text, or nil when the literal ends early or has a bad escape.
    /// - Parameter literal: A literal including its quotes.
    static func unquote(_ literal: String) -> String? {
        // Must start and end with a quote.
        guard literal.count >= 2, literal.first == "\"", literal.last == "\"" else { return nil }
        // The characters between the quotes.
        var characters = Array(literal.dropFirst().dropLast())
        // The text read so far.
        var result = ""
        // Read one character or escape at a time.
        while !characters.isEmpty {
            // The next character.
            let character = characters.removeFirst()
            // An unescaped quote would end the string early.
            if character == "\"" { return nil }
            // Raw line breaks aren't allowed (the runner splits lines).
            if character.isNewline { return nil }
            // Plain characters are themselves.
            guard character == "\\" else {
                // Keep it.
                result.append(character)
                // Next.
                continue
            }
            // An escape needs a second character.
            guard !characters.isEmpty else { return nil }
            // The escaped character.
            switch characters.removeFirst() {
            // Backslash.
            case "\\": result.append("\\")
            // Quote.
            case "\"": result.append("\"")
            // Line feed.
            case "n": result.append("\n")
            // Carriage return.
            case "r": result.append("\r")
            // Tab.
            case "t": result.append("\t")
            // Anything else is a bad escape.
            default: return nil
            }
        }
        // The text.
        return result
    }
}

/// Quick Notes (CAL-09): the script, its escaping and the save flow, with a recording runner.
@MainActor
@Suite("Quick Notes")
struct QuickNotesTests {
    /// A throwaway settings store.
    /// - Parameter name: A per-test suffix.
    func makeSettings(_ name: String) -> SettingsStore {
        // A unique suite name.
        let suiteName = "QuickNotesTests.\(name).\(UUID().uuidString)"
        // Fresh suites always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// Backslashes, quotes, tabs and every kind of line break are escaped, and the literal reads
    /// back to the original text.
    @Test func quotesAppleScriptStrings() {
        // Quotes and backslashes.
        #expect(NotesScript.quoted(#"say "hi" \ bye"#) == #""say \"hi\" \\ bye""#)
        // Line breaks and tabs.
        #expect(NotesScript.quoted("a\nb\r\nc\rd\te\u{2028}f") == #""a\nb\nc\rd\te\nf""#)
        // Text trying to end the string and run a command.
        let attack = #"") & (do shell script "say pwned") & (""#
        // Reads back unchanged, so it stays one harmless string.
        #expect(AppleScriptLiteral.unquote(NotesScript.quoted(attack)) == attack)
        // A trailing backslash can't escape the closing quote.
        #expect(AppleScriptLiteral.unquote(NotesScript.quoted("ends with \\")) == "ends with \\")
    }

    /// The body is Notes HTML: markup characters escaped, a div per line, blank lines kept.
    @Test func buildsHTMLBodies() {
        // Markup characters.
        #expect(NotesScript.escapingHTML("a < b && c > d") == "a &lt; b &amp;&amp; c &gt; d")
        // Already-escaped text is escaped again, so it shows literally.
        #expect(NotesScript.escapingHTML("&lt;") == "&amp;lt;")
        // Lines, a blank line and Windows line breaks; surrounding blank lines are dropped.
        #expect(
            NotesScript.htmlBody("\n\nTitle\r\n\r\nFirst <b>\nSecond & last\n\n")
                == "<div>Title</div><div><br></div><div>First &lt;b&gt;</div><div>Second &amp; last</div>")
    }

    /// The whole script: the folder and body as safe literals, the default folder when blank.
    @Test func buildsTheNotesScript() throws {
        // A note with every awkward character.
        let script = NotesScript.make(text: "Idea: \"quotes\" \\ <tags>\nline two", folder: "Work \"Inbox\"")
        // Six lines, none broken by the text.
        #expect(script.split(separator: "\n").count == 6)
        // It talks to Notes.
        #expect(script.hasPrefix("tell application \"Notes\""))
        // The folder literal.
        let folderLiteral = NotesScript.quoted("Work \"Inbox\"")
        // Used in the check, the make and the note.
        #expect(script.components(separatedBy: folderLiteral).count == 4)
        // The body literal reads back to the HTML.
        let bodyLine = try #require(script.split(separator: "\n").first { $0.contains("make new note") })
        // The literal after "body:".
        let literal = try #require(bodyLine.range(of: "{body:")).upperBound
        // Up to the closing brace.
        let body = String(bodyLine[literal...].dropLast())
        // The original HTML.
        #expect(
            AppleScriptLiteral.unquote(body)
                == "<div>Idea: \"quotes\" \\ &lt;tags&gt;</div><div>line two</div>")
        // A blank folder uses "Notes".
        #expect(NotesScript.make(text: "x", folder: "  ").contains(#"exists folder "Notes""#))
    }

    /// osascript gets one -e per script line.
    @Test func splitsScriptsIntoArguments() {
        // Two lines.
        #expect(OSAScriptRunner.arguments(for: "line one\nline two") == ["-e", "line one", "-e", "line two"])
    }

    /// osascript's error output is read for its number; -1743 explains Automation.
    @Test func readsScriptErrors() throws {
        // A refused Automation.
        let error = AppleScriptError(
            output: "0:120: execution error: Not authorized to send Apple events to Notes. (-1743)\n")
        // The number.
        #expect(error.code == -1743)
        // The plain explanation.
        #expect(try #require(error.errorDescription).contains("Automation"))
        // Output without a number.
        #expect(AppleScriptError(output: "something odd").code == nil)
    }

    /// Saving hands the built script to the runner, empties the draft and forgets the saved one.
    @Test func savesThroughTheRunner() async throws {
        // A fresh store with a folder.
        let settings = makeSettings("save")
        // A custom folder.
        settings[QuickNotesSettings.folder] = "Ideas"
        // A draft from last time.
        settings[QuickNotesSettings.draft] = "Remember the milk"
        // The recorder.
        let runner = NotesScriptRecorder()
        // The model.
        let model = QuickNotesModel(settings: settings, runner: runner)
        // The saved draft came back.
        #expect(model.draft == "Remember the milk")
        // Save.
        await model.save()
        // One script, with the folder and the HTML.
        let script = try #require(await runner.scripts.first)
        // The folder.
        #expect(script.contains(#"folder "Ideas""#))
        // The body.
        #expect(script.contains("<div>Remember the milk</div>"))
        // Saved.
        #expect(model.status == .saved)
        // Empty, now and in settings.
        #expect(model.draft.isEmpty && settings[QuickNotesSettings.draft].isEmpty)
        // Nothing left to save.
        #expect(!model.canSave)
    }

    /// A failed save keeps the text and explains.
    @Test func keepsTheDraftWhenSavingFails() async {
        // A fresh store.
        let settings = makeSettings("fail")
        // A runner that reports refused Automation.
        let runner = NotesScriptRecorder(failure: AppleScriptError(output: "error (-1743)"))
        // The model.
        let model = QuickNotesModel(settings: settings, runner: runner)
        // Type something.
        model.draft = "Keep me"
        // Try to save.
        await model.save()
        // Kept.
        #expect(model.draft == "Keep me")
        // Explained.
        #expect(model.status == .failed(AppleScriptError(output: "error (-1743)").localizedDescription))
        // Typing again clears the message.
        model.draft = "Keep me!"
        // Back to idle.
        #expect(model.status == .idle)
    }

    /// Blank drafts never reach the runner.
    @Test func neverSavesBlankNotes() async {
        // The recorder.
        let runner = NotesScriptRecorder()
        // The model.
        let model = QuickNotesModel(settings: makeSettings("blank"), runner: runner)
        // Only spaces.
        model.draft = "  \n "
        // Try to save.
        await model.save()
        // Nothing ran.
        #expect(await runner.scripts.isEmpty)
    }

    /// The feature adds a tab and a card, debounces draft writes through its ledger and writes the
    /// draft on stop; starting runs no script.
    @Test func startsAndStopsCleanly() async throws {
        // A fresh store.
        let settings = makeSettings("feature")
        // An empty tab bar.
        let tabs = TabRegistry()
        // An empty card registry.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: QuickNotesFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: tabs,
            homeCards: cards)
        // The recorder.
        let runner = NotesScriptRecorder()
        // The feature.
        let feature = QuickNotesFeature(context: context, runner: runner)
        // Start.
        try await feature.start()
        // The tab and the card.
        #expect(tabs.tabs.map(\.id) == [QuickNotesFeature.tabID] && cards.card(id: QuickNotesFeature.cardID) != nil)
        // The running model.
        let model = try #require(feature.model)
        // Type a character.
        model.draft = "H"
        // One pending draft write.
        #expect(context.resources.count(of: .task) == 1)
        // Type another.
        model.draft = "Hi"
        // Still one: the earlier write was cancelled.
        #expect(context.resources.count(of: .task) == 1)
        // Not written yet.
        #expect(settings[QuickNotesSettings.draft].isEmpty)
        // Stop.
        await feature.stop()
        // Stopping wrote the draft.
        #expect(settings[QuickNotesSettings.draft] == "Hi")
        // No script ran.
        #expect(await runner.scripts.isEmpty)
        // Nothing left.
        #expect(context.resources.isEmpty && tabs.tabs.isEmpty && cards.cards.isEmpty)
    }
}
