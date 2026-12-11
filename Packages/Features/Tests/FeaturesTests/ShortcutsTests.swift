// Foundation provides UserDefaults and URL.
import Foundation
// NotchKit provides the context and registries.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Shortcuts

/// A stand-in for the `shortcuts` command that records every call and never touches the user's
/// real shortcuts.
actor FakeShortcutsRunner: ShortcutsRunning {
    /// What `list` returns.
    var listed: [ShortcutInfo]
    /// The error `list` throws instead, if any.
    var listError: ShortcutsError?
    /// The error `run` throws, if any.
    var runError: ShortcutsError?
    /// The folder of every `list` call, in order.
    private(set) var listCalls: [String?] = []
    /// The shortcut of every `run` call, in order.
    private(set) var runCalls: [ShortcutInfo] = []

    /// Creates a fake.
    /// - Parameter listed: What `list` returns.
    init(listed: [ShortcutInfo] = []) {
        // Store the answer.
        self.listed = listed
    }

    /// Records the call and returns the canned list or error.
    /// - Parameter folder: The folder asked for.
    func list(folder: String?) async throws -> [ShortcutInfo] {
        // Record it.
        listCalls.append(folder)
        // Fail when told to.
        if let listError { throw listError }
        // The canned list.
        return listed
    }

    /// Records the call and fails when told to.
    /// - Parameter shortcut: The shortcut asked for.
    func run(_ shortcut: ShortcutInfo) async throws {
        // Record it.
        runCalls.append(shortcut)
        // Fail when told to.
        if let runError { throw runError }
    }

    /// Makes later list calls fail.
    /// - Parameter error: The error to throw.
    func failLists(with error: ShortcutsError?) {
        // Store it.
        listError = error
    }

    /// Makes later runs fail.
    /// - Parameter error: The error to throw.
    func failRuns(with error: ShortcutsError?) {
        // Store it.
        runError = error
    }
}

/// Collects background work instead of starting it, so tests decide when it runs.
@MainActor
final class ShortcutsTaskCollector {
    /// Work waiting to run, oldest first.
    private(set) var operations: [@MainActor () async -> Void] = []

    /// A starter that queues the work here.
    var starter: TaskStarter {
        // Append each operation.
        { [weak self] operation in self?.operations.append(operation) }
    }

    /// Runs every queued operation, including ones queued while running, in order.
    func runAll() async {
        // Until nothing is left.
        while !operations.isEmpty {
            // The oldest.
            let operation = operations.removeFirst()
            // Run it to the end.
            await operation()
        }
    }
}

/// The Shortcuts tab and Home controls: list parsing, search, caching, runs and teardown
/// (HOME-03, HOME-04).
@MainActor
@Suite("Shortcuts")
struct ShortcutsTests {
    /// Recorded `shortcuts list --show-identifiers` output (names made up), with the quirks the
    /// parser must handle: parentheses in a name, a line without an identifier, a repeat, a blank
    /// line, trailing spaces and a lowercase identifier.
    static let listFixture = """
        Morning Routine (5341B81A-2086-4AB6-9315-870C52E1ABCD)
        Lights & Music (AB21C755-536D-42E4-A10F-A5E16F12E3CD)
        Movie (Night) (c3ee7638-eee0-4359-9a00-21e4127f6206)
        Plain Name

        Plain Name
        Résumé Helper\u{20}\u{20}
        """

    /// A throwaway settings store.
    func makeSettings() -> SettingsStore {
        // A unique suite name.
        let suiteName = "ShortcutsTests.\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// Names and identifiers come apart; repeats and blank lines are dropped.
    @Test func parsesListOutput() {
        // Parse the fixture.
        let shortcuts = ShortcutsListParser.parse(Self.listFixture)
        // Five distinct shortcuts.
        #expect(
            shortcuts.map(\.name) == [
                "Morning Routine", "Lights & Music", "Movie (Night)", "Plain Name", "Résumé Helper",
            ])
        // The identifier is split off.
        #expect(shortcuts[0].identifier == "5341B81A-2086-4AB6-9315-870C52E1ABCD")
        // Only the last parentheses are the identifier, uppercased.
        #expect(shortcuts[2].identifier == "C3EE7638-EEE0-4359-9A00-21E4127F6206")
        // A plain line has none.
        #expect(shortcuts[3].identifier == nil)
        // Runs go by identifier when there is one…
        #expect(shortcuts[0].runArgument == "5341B81A-2086-4AB6-9315-870C52E1ABCD")
        // …and by name otherwise.
        #expect(shortcuts[3].runArgument == "Plain Name")
        // Nothing at all parses to nothing.
        #expect(ShortcutsListParser.parse("\n\n").isEmpty)
    }

    /// Search matches every word, ignoring case and accents.
    @Test func searchFoldsCaseAndAccents() {
        // The fixture's shortcuts.
        let shortcuts = ShortcutsListParser.parse(Self.listFixture)
        // Lowercase finds a capitalized name.
        #expect(ShortcutsSearch.filter(shortcuts, query: "movie").map(\.name) == ["Movie (Night)"])
        // No accents find an accented name.
        #expect(ShortcutsSearch.filter(shortcuts, query: "resume").map(\.name) == ["Résumé Helper"])
        // Every word must match, in any order.
        #expect(ShortcutsSearch.filter(shortcuts, query: "music lights").map(\.name) == ["Lights & Music"])
        // An empty query keeps everything.
        #expect(ShortcutsSearch.filter(shortcuts, query: "  ").count == shortcuts.count)
        // Nothing matches nonsense.
        #expect(ShortcutsSearch.filter(shortcuts, query: "zzz").isEmpty)
    }

    /// The list loads once, stays cached, and loads again only on refresh.
    @Test func libraryCachesUntilRefresh() async {
        // A fake with two shortcuts.
        let runner = FakeShortcutsRunner(listed: ShortcutsListParser.parse(Self.listFixture))
        // Collects the background work.
        let tasks = ShortcutsTaskCollector()
        // The library under test.
        let library = ShortcutsLibrary(runner: runner, startTask: tasks.starter)
        // First show.
        library.loadIfNeeded(folder: "")
        // A second show while loading adds nothing.
        library.loadIfNeeded(folder: "")
        // Loading.
        #expect(library.isLoading)
        // Let it finish.
        await tasks.runAll()
        // Loaded.
        #expect(library.hasLoaded && !library.isLoading && library.shortcuts.count == 5)
        // Showing again uses the cache.
        library.loadIfNeeded(folder: "")
        // Nothing queued.
        await tasks.runAll()
        // One list so far, for every folder.
        #expect(await runner.listCalls == [nil])
        // Refresh with a folder.
        library.refresh(folder: "Home")
        // Let it finish.
        await tasks.runAll()
        // A second list, for that folder.
        #expect(await runner.listCalls == [nil, "Home"])
    }

    /// A failed first list shows the error; a failed refresh keeps the old list.
    @Test func libraryReportsFailures() async {
        // A fake that fails.
        let runner = FakeShortcutsRunner(listed: ShortcutsListParser.parse(Self.listFixture))
        // Fail the first list.
        await runner.failLists(with: .timedOut)
        // Collects the background work.
        let tasks = ShortcutsTaskCollector()
        // The library under test.
        let library = ShortcutsLibrary(runner: runner, startTask: tasks.starter)
        // First show.
        library.loadIfNeeded(folder: "")
        // Let it finish.
        await tasks.runAll()
        // Not loaded, with a reason.
        #expect(!library.hasLoaded && library.errorMessage == ShortcutsError.timedOut.localizedDescription)
        // Work again.
        await runner.failLists(with: nil)
        // Retry.
        library.refresh(folder: "")
        // Let it finish.
        await tasks.runAll()
        // Loaded, error gone.
        #expect(library.hasLoaded && library.errorMessage == nil && library.shortcuts.count == 5)
        // Fail the next refresh.
        await runner.failLists(with: .failed(status: 1, message: "nope"))
        // Refresh.
        library.refresh(folder: "")
        // Let it finish.
        await tasks.runAll()
        // The old list stays, with the error beside it.
        #expect(library.shortcuts.count == 5 && library.errorMessage == "nope")
    }

    /// A reset while a list is on its way drops the late answer.
    @Test func resetDropsLateAnswers() async {
        // A fake with shortcuts.
        let runner = FakeShortcutsRunner(listed: ShortcutsListParser.parse(Self.listFixture))
        // Collects the background work.
        let tasks = ShortcutsTaskCollector()
        // The library under test.
        let library = ShortcutsLibrary(runner: runner, startTask: tasks.starter)
        // Start a list.
        library.loadIfNeeded(folder: "")
        // The folder changes before it answers.
        library.reset()
        // The old list answers now.
        await tasks.runAll()
        // Ignored.
        #expect(!library.hasLoaded && library.shortcuts.isEmpty)
    }

    /// A run records "running", then "done" or "failed", and calls the runner once per click.
    @Test func runsReportState() async {
        // A fake runner.
        let runner = FakeShortcutsRunner()
        // Collects the background work.
        let tasks = ShortcutsTaskCollector()
        // The tracker under test, with no wait before clearing.
        let runs = ShortcutRuns(runner: runner, startTask: tasks.starter, feedbackDuration: .zero)
        // A shortcut.
        let shortcut = ShortcutInfo(name: "Lights On", identifier: "AB21C755-536D-42E4-A10F-A5E16F12E3CD")
        // Click.
        runs.run(shortcut)
        // A second click while it runs.
        runs.run(shortcut)
        // "Running…" at once.
        #expect(runs.state(of: shortcut.id) == .running)
        // Only one run was queued.
        #expect(tasks.operations.count == 1)
        // Let it finish and clear.
        await tasks.runAll()
        // Cleared after the feedback.
        #expect(runs.state(of: shortcut.id) == nil)
        // The runner was asked once, with the identifier.
        #expect(await runner.runCalls == [shortcut])
        // Run directly to see the result before it clears.
        await runs.perform(shortcut)
        // Done.
        #expect(runs.state(of: shortcut.id) == .succeeded)
        // Make runs fail.
        await runner.failRuns(with: .failed(status: 1, message: "Couldn't find shortcut"))
        // Run again.
        await runs.perform(shortcut)
        // Failed, with the reason.
        #expect(runs.state(of: shortcut.id) == .failed("Couldn't find shortcut"))
    }

    /// The tab shows without listing anything; the list waits for the tab to appear, and stop()
    /// leaves nothing behind.
    @Test func featureStartsWithoutListing() async throws {
        // A fake runner.
        let runner = FakeShortcutsRunner(listed: ShortcutsListParser.parse(Self.listFixture))
        // The tab bar.
        let tabs = TabRegistry()
        // The context.
        let context = FeatureContext(
            featureID: ShortcutsFeature.id, settings: makeSettings(), permissions: PermissionsCenter(), tabs: tabs)
        // The feature under test.
        let feature = ShortcutsFeature(context: context, runner: runner)
        // Start it.
        try await feature.start()
        // The tab is there.
        #expect(tabs.tabs.map(\.id) == [ShortcutsFeature.tabID])
        // Nothing was listed.
        #expect(await runner.listCalls.isEmpty)
        // The tab appearing lists them.
        feature.library?.loadIfNeeded(folder: "")
        // Changing the folder forgets the list at once.
        context.settings[ShortcutsSettings.folder] = "Home"
        // Forgotten.
        #expect(feature.library?.hasLoaded == false && feature.library?.isLoading == false)
        // Stop it.
        await feature.stop()
        // Nothing left in the ledger.
        #expect(context.resources.isEmpty)
        // No tab.
        #expect(tabs.tabs.isEmpty)
    }

    /// Home controls save as JSON, keep their order, and survive damaged text.
    @Test func homeControlsRoundTrip() {
        // Two controls.
        let lights = HomeControl(
            shortcut: ShortcutInfo(name: "Lights On", identifier: "AB21C755-536D-42E4-A10F-A5E16F12E3CD"),
            systemImage: "lightbulb")
        // The second.
        let night = HomeControl(shortcut: ShortcutInfo(name: "Good Night", identifier: nil), title: "Night")
        // Saved and read back.
        let decoded = HomeControlsStore.decode(HomeControlsStore.encode([lights, night]))
        // Identical, in order.
        #expect(decoded == [lights, night])
        // An empty label falls back to the shortcut's name.
        #expect(lights.title == "Lights On" && night.displayTitle == "Night")
        // A cleared label shows the name too.
        var cleared = night
        // Clear it.
        cleared.title = " "
        // The name shows.
        #expect(cleared.displayTitle == "Good Night")
        // Moving the second up swaps them.
        #expect([lights, night].moving(night.id, by: -1) == [night, lights])
        // Moving past the end stays put.
        #expect([lights, night].moving(night.id, by: 5) == [lights, night])
        // Damaged text reads as no controls.
        #expect(HomeControlsStore.decode("{not json").isEmpty)
        // So does nothing.
        #expect(HomeControlsStore.decode("").isEmpty)
        // No controls save as nothing.
        #expect(HomeControlsStore.encode([]).isEmpty)
    }

    /// The Home controls card is offered on start without running anything, and goes on stop.
    @Test func homeControlsCardComesAndGoes() async throws {
        // A fake runner.
        let runner = FakeShortcutsRunner()
        // The card registry.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: HomeControlsFeature.id, settings: makeSettings(), permissions: PermissionsCenter(),
            tabs: TabRegistry(), homeCards: cards)
        // The feature under test.
        let feature = HomeControlsFeature(context: context, runner: runner)
        // Start it.
        try await feature.start()
        // The card is offered.
        #expect(cards.cards.map(\.id) == [HomeControlsFeature.cardID])
        // Nothing ran.
        #expect(await runner.runCalls.isEmpty)
        // Stop it.
        await feature.stop()
        // The card is gone and nothing is left.
        #expect(cards.cards.isEmpty && context.resources.isEmpty)
    }
}

/// The process plumbing of the real runner, exercised with harmless system commands instead of
/// `shortcuts`, so no shortcut of the user's ever runs.
@Suite("Shortcuts process runner")
struct ShortcutsProcessTests {
    /// A runner that starts some other command.
    /// - Parameter path: The command.
    func runner(_ path: String) -> SystemShortcutsRunner {
        // Same code path, different executable.
        SystemShortcutsRunner(executable: URL(fileURLWithPath: path))
    }

    /// Output, errors and the exit status come back.
    @Test func collectsOutputAndStatus() async throws {
        // echo prints its arguments.
        let echoed = try await runner("/bin/echo").execute(["hello", "notch"], timeout: .seconds(10))
        // Success and the text.
        #expect(echoed.status == 0 && String(decoding: echoed.output, as: UTF8.self) == "hello notch\n")
        // A shell that writes to standard error and fails.
        let failed = try await runner("/bin/sh").execute(["-c", "echo oops >&2; exit 3"], timeout: .seconds(10))
        // The status and the message.
        #expect(failed.status == 3 && failed.errorText == "oops")
    }

    /// The list and run calls pass the arguments the `shortcuts` command expects.
    @Test func buildsShortcutsArguments() async throws {
        // echo prints the arguments back as one "shortcut".
        let listed = try await runner("/bin/echo").list(folder: "Home")
        // Identifiers asked for, folder passed.
        #expect(listed.map(\.name) == ["list --show-identifiers --folder-name Home"])
        // No folder means no folder flag.
        #expect(try await runner("/bin/echo").list(folder: nil).map(\.name) == ["list --show-identifiers"])
        // A run by identifier succeeds when the command does.
        try await runner("/bin/echo").run(ShortcutInfo(name: "X", identifier: "5341B81A-2086-4AB6-9315-870C52E1ABCD"))
        // A failing command reports its status.
        await #expect(throws: ShortcutsError.failed(status: 1, message: "")) {
            // false always exits 1.
            try await runner("/usr/bin/false").run(ShortcutInfo(name: "X", identifier: nil))
        }
    }

    /// A command that runs too long is stopped and reported as a timeout.
    @Test func stopsAfterTimeout() async {
        // When it started.
        let start = ContinuousClock.now
        // sleep 30 with a 300 ms limit.
        await #expect(throws: ShortcutsError.timedOut) {
            // Run it.
            _ = try await runner("/bin/sleep").execute(["30"], timeout: .milliseconds(300))
        }
        // Stopped well before 30 seconds.
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    /// Cancelling the caller stops the command.
    @Test func stopsWhenCancelled() async {
        // The runner.
        let sleeper = runner("/bin/sleep")
        // When it started.
        let start = ContinuousClock.now
        // Run sleep 30 in a task.
        let task = Task { try await sleeper.execute(["30"], timeout: .seconds(60)) }
        // Give it a moment to start.
        try? await Task.sleep(for: .milliseconds(200))
        // Give up.
        task.cancel()
        // It ends with an error.
        let result = await task.result
        // Cancelled, not finished.
        #expect(throws: CancellationError.self) { try result.get() }
        // Well before 30 seconds.
        #expect(ContinuousClock.now - start < .seconds(10))
    }

    /// A missing command is reported clearly.
    @Test func reportsMissingCommand() async {
        // Nothing lives there.
        await #expect(throws: ShortcutsError.notInstalled) {
            // Try it.
            _ = try await runner("/nonexistent/shortcuts").execute([], timeout: .seconds(1))
        }
    }
}
