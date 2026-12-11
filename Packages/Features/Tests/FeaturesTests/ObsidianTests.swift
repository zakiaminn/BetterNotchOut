// Foundation provides FileManager, Data and URL.
import Foundation
// NotchKit provides the settings store, the context and the card registry.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Obsidian

/// Tests for the Obsidian card (HOME-05): finding checkboxes, ticking exactly one byte, refusing
/// stale ticks, staying inside the vault, and following changes with file events. Every file is a
/// made-up note in a temporary folder; no real vault is touched.
@MainActor
@Suite("Obsidian")
struct ObsidianTests {
    /// A note with every kind of line the parser must handle.
    static let fixture = """
        ---
        tags: [daily]
        list:
        - [ ] not a task, front matter
        ---
        # Today
        - [ ] buy milk
        - [x] call the bank
        * [X] star bullet, capital X
        + [ ] plus bullet
            - [ ] nested with spaces
        \t- [ ] nested with a tab
        - [] not a task
        -[ ] not a task either
        - [ ]no space after the box
        - [/] another status, left alone
        - [ ]
        ```markdown
        - [ ] inside a code block
        ```
        ~~~~
        - [ ] inside a tilde fence
        ```
        - [ ] still inside, a shorter backtick fence doesn't close tildes
        ~~~~
        Some text.
        - [ ] after the code
        """

    /// A fresh temporary folder, deleted by the caller.
    func makeFolder() throws -> URL {
        // A unique name under the temporary directory.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(
            "ObsidianTests-\(UUID().uuidString)", isDirectory: true)
        // Make it.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Hand it back.
        return folder
    }

    /// A throwaway defaults domain, so tests never touch real settings.
    /// - Parameter name: A per-test suffix.
    func makeSettings(_ name: String) -> SettingsStore {
        // A unique suite name.
        let suiteName = "ObsidianTests.\(name).\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // A store over it.
        return SettingsStore(defaults: defaults)
    }

    /// Waits until a condition holds, up to a few seconds; file events arrive asynchronously.
    /// - Parameter condition: What to wait for.
    /// - Returns: Whether it held in time.
    func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
        // Give up after three seconds.
        let deadline = ContinuousClock.now + .seconds(3)
        // Check, then sleep briefly so events can be delivered on the main queue.
        while !condition() {
            // Too late.
            if ContinuousClock.now >= deadline { return false }
            // Let the main queue run.
            try? await Task.sleep(for: .milliseconds(10))
        }
        // It held.
        return true
    }

    /// Bullets, marks, indentation and nesting; front matter, code and lookalikes are skipped.
    @Test func findsCheckboxes() {
        // Parse the fixture.
        let tasks = ObsidianNote.tasks(in: Data(Self.fixture.utf8))
        // The words of every task found.
        #expect(
            tasks.map(\.text) == [
                "buy milk", "call the bank", "star bullet, capital X", "plus bullet", "nested with spaces",
                "nested with a tab", "", "after the code",
            ])
        // Which are ticked.
        #expect(tasks.map(\.isDone) == [false, true, true, false, false, false, false, false])
        // Nesting under "plus bullet".
        #expect(tasks.map(\.depth) == [0, 0, 0, 0, 1, 1, 0, 0])
        // Line numbers count from 0, front matter included.
        #expect(tasks.first?.line == 6)
        // The mark of "- [ ] buy milk" is the fourth byte.
        #expect(tasks.first?.markOffset == 3)
    }

    /// Ticking changes one byte and nothing else; unticking puts it back.
    @Test func tickingChangesOneByte() throws {
        // The fixture's bytes.
        let original = Data(Self.fixture.utf8)
        // "buy milk".
        let milk = try #require(ObsidianNote.tasks(in: original).first)
        // Tick it.
        let ticked = try ObsidianNote.toggling(milk, in: original)
        // Same length.
        #expect(ticked.count == original.count)
        // Exactly one byte differs.
        #expect(zip(ticked, original).filter { $0 != $1 }.count == 1)
        // It's ticked now.
        #expect(ObsidianNote.tasks(in: ticked).first?.isDone == true)
        // The ticked task as read from the new contents.
        let tickedMilk = try #require(ObsidianNote.tasks(in: ticked).first)
        // Untick it.
        let back = try ObsidianNote.toggling(tickedMilk, in: ticked)
        // Byte for byte the original.
        #expect(back == original)
        // "call the bank" is ticked; unticking writes a space.
        let bank = ObsidianNote.tasks(in: original)[1]
        // Untick.
        let unticked = try ObsidianNote.toggling(bank, in: original)
        // The line now has an empty box.
        #expect(String(decoding: unticked, as: UTF8.self).contains("- [ ] call the bank"))
        // A capital X unticks too.
        let star = ObsidianNote.tasks(in: original)[2]
        // Untick.
        let starUnticked = try ObsidianNote.toggling(star, in: original)
        // Empty box.
        #expect(String(decoding: starUnticked, as: UTF8.self).contains("* [ ] star bullet"))
    }

    /// Windows line endings, a missing final newline and non-ASCII text survive untouched.
    @Test func keepsLineEndingsAndText() throws {
        // CRLF lines, accents and emoji, no final newline.
        let original = Data("# Liste\r\n- [ ] café ☕️\r\n- [x] naïve\r\nend".utf8)
        // Two tasks.
        let tasks = ObsidianNote.tasks(in: original)
        // The words, without the "\r".
        #expect(tasks.map(\.text) == ["café ☕️", "naïve"])
        // Tick the first.
        let ticked = try ObsidianNote.toggling(tasks[0], in: original)
        // Exactly the expected bytes.
        #expect(ticked == Data("# Liste\r\n- [x] café ☕️\r\n- [x] naïve\r\nend".utf8))
    }

    /// A tick is refused when its line changed, moved or vanished since it was read.
    @Test func refusesStaleTicks() throws {
        // The note as first read.
        let original = Data("- [ ] one\n- [ ] two\n".utf8)
        // "two".
        let two = ObsidianNote.tasks(in: original)[1]
        // Someone edited the line.
        let edited = Data("- [ ] one\n- [ ] two!\n".utf8)
        // Refused.
        #expect(throws: ObsidianError.lineChanged) { try ObsidianNote.toggling(two, in: edited) }
        // Someone added a line above, so line 1 is now different.
        let shifted = Data("- [ ] zero\n- [ ] one\n- [ ] two\n".utf8)
        // Refused rather than ticking the wrong line.
        #expect(throws: ObsidianError.lineChanged) { try ObsidianNote.toggling(two, in: shifted) }
        // Someone ticked it already.
        let ticked = Data("- [ ] one\n- [x] two\n".utf8)
        // Refused: the line changed.
        #expect(throws: ObsidianError.lineChanged) { try ObsidianNote.toggling(two, in: ticked) }
        // The note was emptied.
        #expect(throws: ObsidianError.lineChanged) { try ObsidianNote.toggling(two, in: Data()) }
    }

    /// Notes must be Markdown files strictly inside the vault, even through links.
    @Test func staysInsideTheVault() throws {
        // A vault and a folder beside it.
        let root = try makeFolder()
        // Cleaned up at the end.
        defer { try? FileManager.default.removeItem(at: root) }
        // The vault.
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        // Make it.
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        // A file outside it.
        let outside = root.appendingPathComponent("secret.md")
        // Write it.
        try Data("- [ ] outside".utf8).write(to: outside)
        // A link inside the vault pointing out.
        try FileManager.default.createSymbolicLink(
            at: vault.appendingPathComponent("link.md"), withDestinationURL: outside)
        // A normal path works.
        #expect(
            try ObsidianPaths.noteURL(vaultPath: vault.path, notePath: "Daily/Today.md").lastPathComponent == "Today.md"
        )
        // Nothing chosen.
        #expect(throws: ObsidianError.notConfigured) { try ObsidianPaths.noteURL(vaultPath: vault.path, notePath: "") }
        // Climbing out.
        #expect(throws: ObsidianError.outsideVault) {
            // Up and out to the file beside the vault.
            try ObsidianPaths.noteURL(vaultPath: vault.path, notePath: "../secret.md")
        }
        // Through a link.
        #expect(throws: ObsidianError.outsideVault) {
            // The link resolves to the file outside.
            try ObsidianPaths.noteURL(vaultPath: vault.path, notePath: "link.md")
        }
        // The vault itself.
        #expect(throws: ObsidianError.outsideVault) { try ObsidianPaths.noteURL(vaultPath: vault.path, notePath: ".") }
        // Not Markdown.
        #expect(throws: ObsidianError.notMarkdown) {
            // An image.
            try ObsidianPaths.noteURL(vaultPath: vault.path, notePath: "picture.png")
        }
        // The name without ".md".
        #expect(ObsidianPaths.displayName("Daily/Today.md") == "Today")
    }

    /// The store lists notes, reads them, writes ticks atomically and refuses stale ones.
    @Test func fileStore() async throws {
        // A vault.
        let vault = try makeFolder()
        // Cleaned up at the end.
        defer { try? FileManager.default.removeItem(at: vault) }
        // Shorthand.
        let files = FileManager.default
        // Folders, hidden ones included.
        for folder in ["Daily", ".obsidian", ".trash"] {
            // Make each.
            try files.createDirectory(at: vault.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        // Notes and other files.
        for name in ["Note 10.md", "Note 2.md", "Daily/Today.md", ".obsidian/workspace.md", ".trash/old.md", "a.png"] {
            // Each with a task.
            try Data("- [ ] task\n".utf8).write(to: vault.appendingPathComponent(name))
        }
        // The store.
        let store = ObsidianFileStore()
        // The listed notes.
        let list = await store.markdownFiles(inVault: vault.path)
        // Hidden folders and other files left out, sorted like Finder.
        #expect(list.paths == ["Daily/Today.md", "Note 2.md", "Note 10.md"])
        // Not cut short.
        #expect(!list.isTruncated)
        // No vault, no notes.
        #expect(await store.markdownFiles(inVault: "").paths.isEmpty)
        // The note to tick.
        let url = try ObsidianPaths.noteURL(vaultPath: vault.path, notePath: "Note 2.md")
        // Its creation date before.
        let created = try url.resourceValues(forKeys: [.creationDateKey]).creationDate
        // Read it.
        let data = try await store.read(url)
        // Its task.
        let task = try #require(ObsidianNote.tasks(in: data).first)
        // Tick it.
        let written = try await store.toggle(task, in: url)
        // On disk.
        #expect(try Data(contentsOf: url) == written)
        // Ticked.
        #expect(String(decoding: written, as: UTF8.self) == "- [x] task\n")
        // The atomic swap kept the creation date.
        #expect(try url.resourceValues(forKeys: [.creationDateKey]).creationDate == created)
        // The same stale task again is refused: the line now reads "[x]".
        await #expect(throws: ObsidianError.lineChanged) { try await store.toggle(task, in: url) }
        // And the file is unchanged by the refusal.
        #expect(try Data(contentsOf: url) == written)
        // A missing note.
        await #expect(throws: ObsidianError.missing) {
            // Never written.
            try await store.read(vault.appendingPathComponent("gone.md"))
        }
        // A folder isn't a note.
        await #expect(throws: ObsidianError.unreadable) { try await store.read(vault.appendingPathComponent("Daily")) }
    }

    /// The watcher sees edits in place, atomic replacements, and edits after a replacement.
    @Test func watcherFollowsChanges() async throws {
        // A folder with a note.
        let folder = try makeFolder()
        // Cleaned up at the end.
        defer { try? FileManager.default.removeItem(at: folder) }
        // The note.
        let note = folder.appendingPathComponent("Tasks.md")
        // Its first contents.
        try Data("- [ ] one\n".utf8).write(to: note)
        // Change count.
        var changes = 0
        // The watcher.
        let watcher = ObsidianNoteWatcher(url: note) { changes += 1 }
        // Start.
        watcher.start()
        // Both sources open.
        #expect(watcher.isWatching)
        // An edit in place, the way many editors append.
        let handle = try FileHandle(forWritingTo: note)
        // At the end.
        try handle.seekToEnd()
        // A new line.
        try handle.write(contentsOf: Data("- [ ] two\n".utf8))
        // Done writing.
        try handle.close()
        // Noticed.
        #expect(await eventually { changes >= 1 })
        // The count so far.
        let afterAppend = changes
        // An atomic replacement (a new file swapped in).
        try Data("- [x] one\n- [ ] two\n".utf8).write(to: note, options: .atomic)
        // Noticed.
        #expect(await eventually { changes > afterAppend })
        // Let the replacement's events settle.
        try await Task.sleep(for: .milliseconds(100))
        // The count so far.
        let afterReplace = changes
        // An edit in place to the new file: only seen if the watcher moved to it.
        let second = try FileHandle(forWritingTo: note)
        // At the end.
        try second.seekToEnd()
        // A new line.
        try second.write(contentsOf: Data("- [ ] three\n".utf8))
        // Done writing.
        try second.close()
        // Noticed.
        #expect(await eventually { changes > afterReplace })
        // Stop.
        watcher.cancel()
        // Closed.
        #expect(!watcher.isWatching)
    }

    /// Off with empty settings: the card says to choose a note and nothing is read or watched.
    @Test func startsQuietlyWithoutSettings() async throws {
        // Fresh services.
        let cards = HomeCardRegistry()
        // A context over empty settings.
        let context = FeatureContext(
            featureID: ObsidianFeature.id, settings: makeSettings("quiet"), permissions: PermissionsCenter(),
            tabs: TabRegistry(), homeCards: cards)
        // The feature.
        let feature = ObsidianFeature(context: context)
        // Start it.
        try await feature.start()
        // The card is offered.
        #expect(cards.card(id: ObsidianFeature.cardID) != nil)
        // Not configured.
        #expect(feature.model.status == .notConfigured)
        // The card appears.
        feature.cardAppeared()
        // Still nothing to watch.
        #expect(!feature.isWatching)
        // It says why.
        #expect(feature.model.status == .failed(.notConfigured))
        // Stop it.
        await feature.stop()
        // The card is gone.
        #expect(cards.cards.isEmpty)
        // Nothing left behind.
        #expect(context.resources.isEmpty)
    }

    /// End to end: the card reads the note when shown, ticks it, follows outside edits, refuses a
    /// stale tick, and stops watching when hidden.
    @Test func cardReadsTicksAndFollows() async throws {
        // A vault.
        let vault = try makeFolder()
        // Cleaned up at the end.
        defer { try? FileManager.default.removeItem(at: vault) }
        // The note.
        let note = vault.appendingPathComponent("Today.md")
        // Two tasks.
        try Data("# Today\n- [ ] write tests\n- [x] coffee\n".utf8).write(to: note)
        // Settings pointing at it.
        let settings = makeSettings("card")
        // The vault.
        settings[ObsidianSettings.vaultPath] = vault.path
        // The note.
        settings[ObsidianSettings.notePath] = "Today.md"
        // A context.
        let context = FeatureContext(
            featureID: ObsidianFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry())
        // The feature.
        let feature = ObsidianFeature(context: context)
        // Start it.
        try await feature.start()
        // Configured but not read: the card hasn't shown.
        #expect(feature.model.status == .loading)
        // The name is known already.
        #expect(feature.model.noteName == "Today")
        // The card shows.
        feature.cardAppeared()
        // Watching.
        #expect(feature.isWatching)
        // Read.
        #expect(await eventually { feature.model.tasks.count == 2 })
        // One of two done.
        #expect(feature.model.doneCount == 1)
        // Tick "write tests".
        if let first = feature.model.tasks.first { feature.toggle(first) }
        // Written and shown.
        #expect(await eventually { feature.model.doneCount == 2 && feature.model.pendingLines.isEmpty })
        // On disk, only that box changed.
        #expect(try String(contentsOf: note, encoding: .utf8) == "# Today\n- [x] write tests\n- [x] coffee\n")
        // An edit from outside, saved atomically like many editors do.
        try Data("# Today\n- [x] write tests\n- [x] coffee\n- [ ] new task\n".utf8).write(to: note, options: .atomic)
        // The card follows.
        #expect(await eventually { feature.model.tasks.count == 3 })
        // A stale copy of "coffee" (the edit below changes its line).
        let staleCoffee = feature.model.tasks[1]
        // Someone renames it.
        try Data("# Today\n- [x] write tests\n- [x] tea\n- [ ] new task\n".utf8).write(to: note, options: .atomic)
        // Ticking the stale copy straight away.
        feature.toggle(staleCoffee)
        // Refused with a notice.
        #expect(await eventually { feature.model.notice == .lineChanged })
        // The file kept the outside edit.
        #expect(try String(contentsOf: note, encoding: .utf8).contains("- [x] tea"))
        // And the card shows it.
        #expect(await eventually { feature.model.tasks.map(\.text).contains("tea") })
        // The card leaves the screen.
        feature.cardDisappeared()
        // Not watching any more.
        #expect(!feature.isWatching)
        // Choosing another note while hidden doesn't read it.
        settings[ObsidianSettings.notePath] = "Other.md"
        // Waiting for the card.
        #expect(feature.model.status == .loading)
        // Stop.
        await feature.stop()
        // Nothing left behind.
        #expect(context.resources.isEmpty)
    }
}
