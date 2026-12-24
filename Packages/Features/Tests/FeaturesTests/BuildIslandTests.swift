// Foundation runs the shell.
import Foundation
// NotchKit provides the services.
import NotchKit
// The test framework.
import Testing

// The code under test.
@testable import LongCommands
// The code under test.
@testable import XcodeBuilds

/// Commands from a real zsh, with a home folder of their own.
@Suite("Long commands", .serialized)
@MainActor
struct LongCommandsTests {
    /// A running feature with a home folder.
    @MainActor
    final class Stage {
        /// The services.
        let harness = FeatureHarness(LongCommandsFeature.id)
        /// The home folder; short, since a socket's path must be.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("l-\(UUID().uuidString.prefix(8))")
        /// What Settings shows.
        let status = LongCommandsStatus()
        /// The feature.
        let feature: LongCommandsFeature
        /// The user's file.
        var file: URL { home.appendingPathComponent(".zshrc") }

        /// Makes the home folder and the feature.
        /// - Parameter content: What's in the `.zshrc`; nil for none.
        init(_ content: String? = "PS1='> '\n") throws {
            // Of its own.
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            // The user's file.
            if let content { try Data(content.utf8).write(to: home.appendingPathComponent(".zshrc")) }
            // What "cat go" reads: a pipe with a name, so that it runs until the test has seen enough.
            #expect(mkfifo(home.appendingPathComponent("go").path, 0o600) == 0)
            // Shows commands after a fifth of a second.
            feature = LongCommandsFeature(
                context: harness.context, home: home, folder: home.appendingPathComponent("app/long"), status: status,
                shortest: 0.2, frontmost: { nil })
            // As a setting.
            harness.settings[LongCommandsSettings.threshold] = 0.2
        }

        /// Deletes the home folder.
        deinit {
            // All of it.
            try? FileManager.default.removeItem(at: home)
        }

        /// Waits for the clock of a command that runs "cat go".
        /// - Returns: Whether it came.
        func showsClock() async -> Bool {
            // However busy the main thread is.
            await harness.eventually { harness.context.isActivityPosted(id: LongCommandsFeature.activityID) }
        }

        /// Ends the "cat go" that's running.
        func endCommand() {
            // Opened for writing, without waiting for a reader that isn't there.
            let end = open(home.appendingPathComponent("go").path, O_WRONLY | O_NONBLOCK)
            // It was waiting.
            #expect(end >= 0)
            // Nothing more to read.
            close(end)
        }

        /// Starts a shell like a terminal does, reading commands from a pipe.
        /// - Parameter commands: What the user types.
        /// - Returns: The shell, its input and its output.
        func shell(_ commands: String) throws -> (process: Process, input: Pipe, output: Pipe) {
            // zsh.
            let process = Process()
            // The system's.
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            // As if someone sat in front of it, without the settings for the whole Mac.
            process.arguments = ["-i", "-d"]
            // Its home.
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "TERM": "dumb"]
            // Where it starts.
            process.currentDirectoryURL = home
            // Both ways.
            let (input, output) = (Pipe(), Pipe())
            // The commands.
            process.standardInput = input
            // What it says.
            process.standardOutput = output
            // Errors as well.
            process.standardError = output
            // Runs.
            try process.run()
            // If the shell is gone, typing is an error and not a signal that would end the whole test run.
            _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
            // Typed.
            try input.fileHandleForWriting.write(contentsOf: Data(commands.utf8))
            // To go on with.
            return (process, input, output)
        }
    }

    /// From the command to the result.
    @Test("A long command gets a clock and a result, a short one nothing")
    func followsCommands() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Added.
        #expect(stage.status.isInstalled)
        // Two short ones, one in secret, one that works and one that fails.
        let shell = try stage.shell("true\nfalse\n sleep 0.31\nTOKEN=abc cat go\n")
        // The long one is shown.
        #expect(await stage.showsClock())
        // Without what's set in front of it.
        let command = try #require(stage.feature.running[shell.process.processIdentifier])
        // Just the command, in its folder.
        #expect(command.title == "cat go" && command.folder.hasSuffix(stage.home.lastPathComponent))
        // Done.
        stage.endCommand()
        // Then its result.
        #expect(await stage.harness.eventually { stage.harness.said.count == 1 })
        // Nothing about the others.
        #expect(stage.harness.said.first?.hasPrefix("cat go · ") == true)
        // The clock is gone.
        #expect(!stage.harness.context.isActivityPosted(id: LongCommandsFeature.activityID))
        // One that fails with a code.
        try shell.input.fileHandleForWriting.write(contentsOf: Data("(cat go; exit 7)\n".utf8))
        // Shown.
        #expect(await stage.showsClock())
        // Done.
        stage.endCommand()
        // Said.
        #expect(await stage.harness.eventually { stage.harness.said.count == 2 })
        // With the code.
        #expect(stage.harness.said.last?.contains("failed (7)") == true)
        // The code is still the user's to use, and the shell isn't disturbed.
        try shell.input.fileHandleForWriting.write(contentsOf: Data("(exit 9)\necho code=$?\nexit 0\n".utf8))
        // No more.
        try shell.input.fileHandleForWriting.close()
        // All it said.
        let output = try await Self.read(shell.output)
        // Its code, and no complaint.
        #expect(output.contains("code=9") && !output.contains("_bno") && !output.contains("error"))
        // Off.
        await stage.feature.stop()
    }

    /// An option that makes lists begin at zero.
    @Test("The whole command arrives, whatever options the shell has")
    func keepsTheFirstLetter() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // The option, then something long.
        let shell = try stage.shell("setopt ksh_arrays\ncat go\n")
        // Shown.
        #expect(await stage.showsClock())
        // Done.
        stage.endCommand()
        // Its result.
        #expect(await stage.harness.eventually { stage.harness.said.count == 1 })
        // From its first letter.
        #expect(stage.harness.said.first?.hasPrefix("cat go · ") == true)
        // The shell ends only now. A busy app could notice that before it reads the last message.
        try shell.input.fileHandleForWriting.write(contentsOf: Data("exit\n".utf8))
        // All it said, to the end.
        _ = try await Self.read(shell.output)
        // Off.
        await stage.feature.stop()
    }

    /// Everything a pipe holds, away from the main thread.
    /// - Parameter pipe: The pipe.
    nonisolated private static func read(_ pipe: Pipe) async throws -> String {
        // To the end.
        String(decoding: try pipe.fileHandleForReading.readToEnd() ?? Data(), as: UTF8.self)
    }

    /// A window that's closed in the middle.
    @Test("A command whose shell is gone leaves the island")
    func noticesClosedShells() async throws {
        // Everything.
        let stage = try Stage()
        // On.
        try await stage.feature.start()
        // Long.
        let shell = try stage.shell("sleep 5\n")
        // Shown.
        #expect(
            await stage.harness.eventually {
                stage.harness.context.isActivityPosted(id: LongCommandsFeature.activityID)
            })
        // Closed.
        kill(shell.process.processIdentifier, SIGKILL)
        // Gone, without a result.
        #expect(
            await stage.harness.eventually {
                !stage.harness.context.isActivityPosted(id: LongCommandsFeature.activityID)
            })
        // Nothing said.
        #expect(stage.harness.said.isEmpty && stage.feature.running.isEmpty)
        // Off.
        await stage.feature.stop()
    }

    /// The user's file.
    @Test(
        "The .zshrc comes back byte for byte",
        arguments: [nil, "", "PS1='> '", "PS1='> '\n", "a\r\n", "# über\n\n\n", "\u{0}\u{1}x\n"])
    func restoresTheFile(_ content: String?) async throws {
        // Everything.
        let stage = try Stage(content)
        // What's in the file, if it's there.
        func now() -> Data? { try? Data(contentsOf: stage.file) }
        // On.
        try await stage.feature.start()
        // All that was there comes first.
        #expect(now()?.starts(with: Data((content ?? "").utf8)) == true && stage.status.isInstalled)
        // The app only quits.
        stage.harness.context.isQuitting = true
        // Off.
        await stage.feature.stop()
        // The lines stay.
        #expect(now()?.range(of: Data(ShellBlock.begin.utf8)) != nil)
        // The next launch.
        stage.harness.context.isQuitting = false
        // On.
        try await stage.feature.start()
        // Off for good.
        await stage.feature.stop()
        // As it was, or gone.
        #expect(now() == content.map { Data($0.utf8) } && !stage.status.isInstalled)
        // Without the script.
        #expect(!FileManager.default.fileExists(atPath: stage.home.appendingPathComponent("app/long/hook.zsh").path))
    }

    /// Changes in the meantime, and files we don't touch.
    @Test("Lines added later stay, and half a block stops us")
    func keepsLaterChanges() throws {
        // Our lines, in a folder with an odd name.
        let block = ShellBlock(script: URL(fileURLWithPath: "/x y/$a\"/hook.zsh"))
        // At the end of a file without a last line break.
        let added = try block.adding(to: Data("one".utf8))
        // Twice is once.
        #expect(try block.adding(to: added) == added)
        // Someone adds a line below.
        let edited = added + Data("two\n".utf8)
        // Only ours go.
        #expect(try block.removing(from: edited, original: Data("one".utf8)) == Data("one\ntwo\n".utf8))
        // The odd name can't do anything.
        #expect(block.text.contains(#""/x y/\$a\"/hook.zsh""#))
        // Half a block.
        #expect(throws: ConfigFileEditor.Problem.malformed) {
            // Its end is missing.
            try block.adding(to: Data("\(ShellBlock.begin)\nsource x\n".utf8))
        }
    }

    /// Which commands are shown.
    @Test("Programs you use until you leave them aren't shown")
    func choosesCommands() {
        // Shown.
        for command in [
            "make", "npm run build", "sudo -n make install", "A=1 B=2 ./build.sh", "/usr/bin/time make", "sleep 3; vim",
        ] {
            // As it is.
            #expect(CommandLine.isShown(command, ignored: ""), "\(command)")
        }
        // Not shown.
        for command in [
            "vim a.txt", "/usr/bin/vim", "sudo vim", "ssh host", " make", "", "A=1", "EDITOR=vi claude --resume",
        ] {
            // Left out.
            #expect(!CommandLine.isShown(command, ignored: ""), "\(command)")
        }
        // The user's own list.
        #expect(
            !CommandLine.isShown("npm start", ignored: "tail, npm") && CommandLine.isShown("make", ignored: "tail, npm")
        )
        // Without passwords in front, on one line.
        #expect(CommandLine.title(of: "KEY=abc make \\\n  all") == "make \\ all")
        // As much as anyone reads.
        #expect(CommandLine.title(of: String(repeating: "x", count: 500)).count == 121)
        // ⌃C and ⌃Z aren't failures.
        #expect(CommandLine.wasInterrupted(130) && CommandLine.wasInterrupted(146) && !CommandLine.wasInterrupted(1))
    }

    /// Messages from anyone else.
    @Test("Odd messages are ignored")
    func messages() {
        // One that's right.
        #expect(
            ShellMessage(Data("start\t12\tcom.x\t0\n/a\nmake\nall".utf8))?.event
                == .start(folder: "/a", command: "make\nall"))
        // Another one.
        #expect(ShellMessage(Data("end\t12\t\t3\n".utf8))?.event == .end(code: 3))
        // And some that aren't.
        for text in ["", "start", "start\t12\t\t0", "end\t12\t\tx\n", "start\t-1\t\t0\na\nb", "stop\t12\t\t0\n"] {
            // Nothing.
            #expect(ShellMessage(Data(text.utf8)) == nil, "\(text)")
        }
    }
}

/// Builds in a folder of their own, with the files Xcode writes.
@Suite("Xcode builds", .serialized)
@MainActor
struct XcodeBuildsTests {
    /// Xcode's list of results.
    /// - Parameter logs: The ID, when it ended before now, how long it took, the status, errors and warnings.
    static func manifest(
        _ logs: [(id: String, ago: Double, seconds: Double, status: String, errors: Int, warnings: Int)]
    ) throws -> Data {
        // Now.
        let now = Date().timeIntervalSinceReferenceDate
        // As Xcode writes it.
        let entries = logs.map { log in
            // By ID.
            (
                log.id,
                [
                    "timeStartedRecording": now - log.ago - log.seconds, "timeStoppedRecording": now - log.ago,
                    "signature": log.id.hasPrefix("clean") ? "Clean Tiny" : "Build Tiny",
                    "schemeIdentifier-schemeName": "Tiny",
                    "primaryObservable": [
                        "highLevelStatus": log.status, "totalNumberOfErrors": log.errors,
                        "totalNumberOfWarnings": log.warnings,
                    ],
                ] as [String: Any]
            )
        }
        // As a property list.
        return try PropertyListSerialization.data(
            fromPropertyList: ["logFormatVersion": 12, "logs": Dictionary(uniqueKeysWithValues: entries)], format: .xml,
            options: 0)
    }

    /// From the first change to the result.
    @Test("A build gets a clock, then its errors and warnings")
    func followsBuilds() async throws {
        // The services.
        let harness = FeatureHarness(XcodeBuildsFeature.id)
        // The folder Xcode builds in, which isn't there yet.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("x-\(UUID().uuidString)/DerivedData")
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }
        // Its parent is.
        try FileManager.default.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
        // The feature, quicker than usual.
        let feature = XcodeBuildsFeature(
            context: harness.context, timing: .init(shortest: .milliseconds(200), latency: 0.05)
        ) { root }
        // On.
        try await feature.start()
        // The project.
        let project = "Tiny-abcdefghijklmnopqrstuvwxyzab"
        // Its state and its logs.
        let state = root.appendingPathComponent(project + "/Build/Intermediates.noindex/XCBuildData")
        // The logs.
        let logs = root.appendingPathComponent(project + "/Logs/Build")
        // Another state, for the index, which nobody waits for.
        let index = root.appendingPathComponent(project + "/Index.noindex/Build/Intermediates.noindex/XCBuildData")
        // All of them.
        for folder in [state, logs, index] {
            // Made.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        // The index is being built.
        try Data().write(to: index.appendingPathComponent("build.db-journal"))
        // Time to notice.
        try await Task.sleep(for: .milliseconds(600))
        // Nobody did.
        #expect(feature.running.isEmpty)
        // The journal.
        let journal = state.appendingPathComponent("build.db-journal")
        // A build begins.
        try Data().write(to: journal)
        // Its clock.
        #expect(await harness.eventually { harness.context.isActivityPosted(id: XcodeBuildsFeature.activityID) })
        // It ends.
        try FileManager.default.removeItem(at: journal)
        // Xcode notes the result, beside an old one and a cleaning.
        try Self.manifest([
            ("old", 900, 5, "S", 0, 0), ("clean", 0, 1, "S", 0, 0), ("new", 0, 4, "E", 2, 1),
        ]).write(to: logs.appendingPathComponent("LogStoreManifest.plist"))
        // Said.
        #expect(await harness.eventually { !harness.said.isEmpty })
        // Only the new one.
        #expect(harness.said == ["Tiny · 2 errors · 1 warning"])
        // The clock is gone.
        #expect(await harness.eventually { !harness.context.isActivityPosted(id: XcodeBuildsFeature.activityID) })
        // The next one works.
        try Self.manifest([("new", 1, 4, "E", 2, 1), ("newer", 0, 4, "S", 0, 0)])
            .write(to: logs.appendingPathComponent("LogStoreManifest.plist"))
        // Said as well.
        #expect(await harness.eventually { harness.said.count == 2 })
        // With its time.
        #expect(harness.said.last == "Tiny · 4s")
        // Good news isn't wanted.
        harness.settings[XcodeBuildsSettings.announcesSuccess] = false
        // Another good one.
        try Self.manifest([("newest", 0, 4, "S", 0, 0)]).write(
            to: logs.appendingPathComponent("LogStoreManifest.plist"))
        // Time to notice.
        try await Task.sleep(for: .milliseconds(600))
        // Nothing said.
        #expect(harness.said.count == 2)
        // Off.
        await feature.stop()
    }

    /// Paths, names and folders.
    @Test("Only a project's own builds count")
    func places() {
        // The state.
        let state = BuildLogs.place(of: "/d/A-x/Build/Intermediates.noindex/XCBuildData", in: "/d")
        // Of this project.
        #expect(state?.project == "A-x" && state?.place == .state)
        // The logs.
        #expect(BuildLogs.place(of: "/d/A-x/Logs/Build", in: "/d")?.place == .logs)
        // Something else.
        for path in [
            "/d", "/e/A-x/Logs/Build", "/d/A-x/Logs/Test",
            "/d/A-x/Index.noindex/Build/Intermediates.noindex/XCBuildData",
        ] {
            // Not ours.
            #expect(BuildLogs.place(of: path, in: "/d") == nil, "\(path)")
        }
        // Without Xcode's letters.
        #expect(BuildLogs.projectName("My-App-abcdefghijklmnopqrstuvwxyzab") == "My-App")
        // The usual folder, and the user's own.
        let home = URL(fileURLWithPath: "/Users/x")
        // The usual one.
        #expect(BuildLogs.derivedData(home: home, custom: nil).path == "/Users/x/Library/Developer/Xcode/DerivedData")
        // Another one.
        #expect(BuildLogs.derivedData(home: home, custom: "/Volumes/a/DD").path == "/Volumes/a/DD")
        // A folder that isn't there yet has the name the system will use for it.
        #expect(
            FolderWatcher.realPath(URL(fileURLWithPath: "/tmp/no-such-folder/DD")) == "/private/tmp/no-such-folder/DD")
        // One beside each project can't be watched.
        #expect(BuildLogs.derivedData(home: home, custom: "DD").path.hasPrefix("/Users/x/Library"))
    }

    /// Lists that aren't.
    @Test("A list in another format gives nothing")
    func otherFormats() throws {
        // Not a property list.
        #expect(BuildLogs.results(in: Data("x".utf8)).isEmpty)
        // Without times.
        let data = try PropertyListSerialization.data(
            fromPropertyList: ["logs": ["a": ["title": "b"]]], format: .binary, options: 0)
        // Nothing.
        #expect(BuildLogs.results(in: data).isEmpty)
    }
}
