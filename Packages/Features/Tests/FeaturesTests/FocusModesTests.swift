// Foundation provides files and JSON.
import Foundation
// NotchKit provides the feature context.
import NotchKit
// Swift Testing provides @Test and #expect.
import Testing
// os provides OSAllocatedUnfairLock for the recording runner.
import os

// The feature under test.
@testable import FocusModes

/// Records Shortcut runs instead of running them.
final class RecordingRunner: ShortcutRunning {
    /// Names run so far.
    private let runs = OSAllocatedUnfairLock<[String]>(initialState: [])
    /// Whether runs succeed.
    let succeeds: Bool

    /// Creates a runner.
    /// - Parameter succeeds: Whether runs succeed.
    init(succeeds: Bool = true) {
        // Store it.
        self.succeeds = succeeds
    }

    /// The names run so far.
    var ran: [String] {
        // Under the lock.
        runs.withLock { $0 }
    }

    /// Records a run.
    /// - Parameter name: The Shortcut.
    func run(_ name: String) async -> Bool {
        // Remember it.
        runs.withLock { $0.append(name) }
        // The set answer.
        return succeeds
    }

    /// No Shortcuts listed.
    func list() async -> [String] {
        // None.
        []
    }
}

/// TIME-09: reading the Focus database (synthetic fixtures) and switching through Shortcuts.
@MainActor
struct FocusModesTests {
    /// A made-up mode list in the database's shape.
    static let modesJSON = """
        {"data":[{"modeConfigurations":{
          "test.mode.reading":{"mode":{"name":"Reading","modeIdentifier":"test.mode.reading",
            "symbolImageName":"book.fill","tintColorName":"systemOrangeColor"}},
          "test.mode.dnd":{"mode":{"name":"Do Not Disturb","modeIdentifier":"test.mode.dnd",
            "symbolImageName":"moon.fill"}},
          "test.mode.broken":{"mode":{"modeIdentifier":"test.mode.broken"}}
        }}]}
        """
    /// A made-up assertion list: two records, the newer one wins.
    static let assertionsJSON = """
        {"data":[{"storeAssertionRecords":[
          {"assertionDetails":{"assertionDetailsModeIdentifier":"test.mode.dnd"},"assertionStartDateTimestamp":100},
          {"assertionDetails":{"assertionDetailsModeIdentifier":"test.mode.reading"},"assertionStartDateTimestamp":200}
        ]}]}
        """

    /// Writes the fixtures to a temporary folder.
    /// - Parameter active: Whether to write the assertions file.
    static func makeDatabase(active: Bool = true) throws -> URL {
        // A fresh folder.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Create it.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // The modes.
        try Data(modesJSON.utf8).write(to: directory.appendingPathComponent(FocusStore.modesFile))
        // The active mode, if wanted.
        if active {
            // Write it.
            try Data(assertionsJSON.utf8).write(to: directory.appendingPathComponent(FocusDatabase.assertionsFile))
        }
        // The folder.
        return directory
    }

    /// Modes parse, sorted by name, skipping a nameless one; the newest assertion is active.
    @Test func parsesTheDatabase() throws {
        // The fixtures.
        let directory = try Self.makeDatabase()
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: directory) }
        // Read.
        let snapshot = FocusStore.read(from: directory)
        // Two named modes, by name.
        #expect(snapshot.modes.map(\.name) == ["Do Not Disturb", "Reading"])
        // Symbols and tints carried over.
        #expect(snapshot.modes.last?.symbol == "book.fill" && snapshot.modes.last?.tint == "systemOrangeColor")
        // The newer assertion wins.
        #expect(snapshot.active?.id == "test.mode.reading")
    }

    /// Garbage and missing files read as nothing, never a crash.
    @Test func lenientParsing() throws {
        // Not JSON.
        #expect(FocusStore.parseModes(Data("nope".utf8)).isEmpty)
        // The wrong shape.
        #expect(FocusDatabase.activeModeID(in: Data(#"{"data":"x"}"#.utf8)) == nil)
        // No assertions: nothing on.
        #expect(FocusDatabase.activeModeID(in: Data(#"{"data":[{"storeAssertionRecords":[]}]}"#.utf8)) == nil)
        // A folder that doesn't exist.
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Empty.
        #expect(FocusStore.read(from: missing) == FocusSnapshot())
    }

    /// The Shortcut map round-trips and skips bad lines.
    @Test func shortcutMap() {
        // Stored lines, one malformed.
        var map = FocusShortcutMap(lines: ["test.mode.reading\tStart Reading", "garbage", "off\tFocus Off"])
        // Read.
        #expect(map["test.mode.reading"] == "Start Reading" && map[FocusShortcutMap.offKey] == "Focus Off")
        // Clear one.
        map["test.mode.reading"] = ""
        // Gone, and the lines say so.
        #expect(map["test.mode.reading"] == nil && map.lines == ["off\tFocus Off"])
    }

    /// The feature reads the modes, shows the active one beside the notch, and switches through
    /// the mapped Shortcut; an unmapped mode says what's missing.
    @Test func featureSwitches() async throws {
        // The fixtures.
        let directory = try Self.makeDatabase()
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: directory) }
        // A context.
        let context = FeatureContext(
            featureID: FocusModesFeature.id,
            settings: SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // A Shortcut for Do Not Disturb and for off.
        context.settings[FocusModesSettings.shortcuts] = ["test.mode.dnd\tDND On", "off\tFocus Off"]
        // A recording runner.
        let runner = RecordingRunner()
        // The feature.
        let feature = FocusModesFeature(
            context: context, directory: directory, runner: runner, focusState: SystemFocus())
        // Start (reads once).
        try await feature.start()
        // Reading is on.
        #expect(feature.model.snapshot.active?.name == "Reading")
        // An unmapped mode.
        feature.switchTo("test.mode.reading")
        // Says what's missing, runs nothing.
        #expect(feature.model.problem == .noShortcut && runner.ran.isEmpty)
        // A mapped one.
        feature.switchTo("test.mode.dnd")
        // Let it run (up to 2 s on a busy machine).
        await BreakRemindersTests.waitUntil { !runner.ran.isEmpty && !feature.model.isSwitching }
        // Its Shortcut ran, nothing went wrong.
        #expect(runner.ran == ["DND On"] && feature.model.problem == nil && !feature.model.isSwitching)
        // Off.
        feature.switchTo(nil)
        // Let it run (up to 2 s on a busy machine).
        await BreakRemindersTests.waitUntil { runner.ran.count == 2 && !feature.model.isSwitching }
        // The off Shortcut ran.
        #expect(runner.ran == ["DND On", "Focus Off"])
        // Stop.
        await feature.stop()
        // Nothing held.
        #expect(context.resources.isEmpty)
    }

    /// A change in the folder is picked up by the watcher.
    @Test func watchesTheFolder() async throws {
        // The fixtures, nothing on yet.
        let directory = try Self.makeDatabase(active: false)
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: directory) }
        // Where popups go.
        let recorder = PopupRecorder()
        // A context.
        let context = FeatureContext(
            featureID: FocusModesFeature.id,
            settings: SettingsStore(defaults: UserDefaults(suiteName: UUID().uuidString) ?? .standard),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: recorder.center())
        // The shared state, private to this test.
        let focus = SystemFocus()
        // The feature.
        let feature = FocusModesFeature(
            context: context, directory: directory, runner: RecordingRunner(), focusState: focus)
        // Start.
        try await feature.start()
        // Nothing on, and others are told so; the first read shows no popup.
        #expect(feature.model.snapshot.active == nil && focus.isOn == false && recorder.popups.isEmpty)
        // A mode turns on (a new file in the folder).
        try Data(Self.assertionsJSON.utf8).write(
            to: directory.appendingPathComponent(FocusDatabase.assertionsFile), options: .atomic)
        // Wait for the watcher and the settle delay (up to 2 s on a busy machine).
        await BreakRemindersTests.waitUntil { feature.model.snapshot.active != nil }
        // Seen.
        #expect(feature.model.snapshot.active?.id == "test.mode.reading")
        // Others are told, and a popup names it (AUD-05).
        #expect(focus.isOn == true && focus.wantsQuiet && recorder.popups.map(\.title) == ["Reading on"])
        // Stop.
        await feature.stop()
        // Nobody knows any more.
        #expect(focus.isOn == nil)
    }
}
