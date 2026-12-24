import CoreGraphics
import Foundation
// Settings that leave no files behind.
import NotchTestSupport
import Testing

@testable import NotchKit

/// Commands, permission gates and the tap's filtering answers.
@MainActor
@Suite("Commands and gates")
struct CommandTests {
    /// A context with its own settings, commands and permissions.
    /// - Parameters:
    ///   - commands: The command registry.
    ///   - permissions: The permissions.
    ///   - activities: The activity center.
    private func makeContext(
        commands: CommandRegistry = CommandRegistry(), permissions: PermissionsCenter = PermissionsCenter(),
        activities: ActivityCenter = ActivityCenter()
    ) -> FeatureContext {
        // Settings of its own, in memory only.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // The context.
        return FeatureContext(
            featureID: "test", settings: settings, permissions: permissions, tabs: TabRegistry(),
            activities: activities, commands: commands)
    }

    /// A feature's commands are listed, run by ID and withdrawn with the feature.
    @Test func commandsComeAndGo() async {
        // The registry and a feature.
        let registry = CommandRegistry()
        let context = makeContext(commands: registry)
        // Counts runs.
        var runs = 0
        // Two commands with the same ID: only the first counts.
        context.addCommands {
            [
                IslandCommand(id: "test.one", title: "One", systemImage: "star") { runs += 1 },
                IslandCommand(id: "test.one", title: "Again", systemImage: "star") { runs += 100 },
            ]
        }
        // Listed once.
        #expect(await registry.commands().map(\.title) == ["One"])
        // Runs by ID; unknown and empty IDs don't.
        #expect(await registry.run(id: "test.one"))
        #expect(!(await registry.run(id: "test.two")))
        #expect(!(await registry.run(id: "")))
        #expect(runs == 1)
        // Gone with the feature.
        context.resources.releaseAll()
        #expect(registry.sources.isEmpty)
    }

    /// A gate holds its resources only while every permission is granted.
    @Test func gateFollowsPermissions() async {
        // A permission whose answer the test changes.
        let answer = LockedAnswer()
        let permissions = PermissionsCenter()
        permissions.register(
            PermissionDescriptor(
                permission: Permission("fake"), title: "Fake", reason: "", settingsURL: URL(fileURLWithPath: "/"),
                suggestsRestartAfterGrant: false, check: { answer.state }, request: {}))
        // The feature.
        let context = makeContext(permissions: permissions)
        // Counts closings.
        var closed = 0
        // The gate.
        let gate = context.whileGranted(
            [Permission("fake")], begin: { [context.resources.track(.eventTap) {}] }, end: { closed += 1 })
        // Unknown counts as missing.
        #expect(!gate.isOpen && context.resources.count(of: .eventTap) == 0)
        // Granted.
        answer.state = .granted
        await permissions.refresh()
        #expect(gate.isOpen && context.resources.count(of: .eventTap) == 1)
        // Taken back.
        answer.state = .denied
        await permissions.refresh()
        #expect(!gate.isOpen && context.resources.count(of: .eventTap) == 0 && closed == 1)
        // Nothing left after stop.
        context.resources.releaseAll()
        #expect(context.resources.isEmpty)
    }

    /// Dropping beats adding modifiers, added modifiers add up, and listeners change nothing.
    @Test func filtersCombine() {
        // The pairs.
        #expect(TapDispatcher.combine(.pass, .pass) == .pass)
        #expect(TapDispatcher.combine(.addFlags(.maskCommand), .swallow) == .swallow)
        #expect(TapDispatcher.combine(.swallow, .pass) == .swallow)
        #expect(TapDispatcher.combine(.pass, .addFlags(.maskShift)) == .addFlags(.maskShift))
        #expect(
            TapDispatcher.combine(.addFlags(.maskCommand), .addFlags(.maskShift))
                == .addFlags([.maskCommand, .maskShift]))
        // Through a center without a real tap.
        let center = EventTapCenter.detached()
        let listener = center.subscribe(.keys) { _ in .swallow }
        #expect(center.deliver(TapEvent(type: .keyDown)) == .pass)
        let filter = center.subscribe(.keys, mode: .filter) { _ in .addFlags(.maskControl) }
        #expect(center.deliver(TapEvent(type: .keyDown)) == .addFlags(.maskControl))
        // Done.
        listener.cancel()
        filter.cancel()
    }

    /// ⌘K belongs to the palette only while it's on.
    @Test func paletteKey() {
        // The center and a feature.
        let activities = ActivityCenter()
        let context = makeContext(activities: activities)
        // Counts presses.
        var presses = 0
        context.onPaletteKey { presses += 1 }
        // Pressed.
        activities.paletteKeyHandler?()
        #expect(presses == 1)
        // Given back.
        context.resources.releaseAll()
        #expect(activities.paletteKeyHandler == nil)
    }

    /// Starting keys are stored under the feature's prefixed name.
    @Test func shortcutNames() {
        // With keys.
        let shortcut = FeatureShortcut("test", "open", initial: ShortcutKeys(40, [.control, .option]))
        #expect(shortcut.rawValue == "feature.test.open")
        #expect(shortcut.initial?.keyCode == 40 && shortcut.initial?.modifiers == [.control, .option])
        // Without.
        #expect(FeatureShortcut("test", "other").initial == nil)
    }
}

/// A permission answer a test can change from another thread's check.
private final class LockedAnswer: @unchecked Sendable {
    /// The answer, guarded by the lock.
    private var value = PermissionState.denied
    /// Guards `value`.
    private let lock = NSLock()

    /// The answer.
    var state: PermissionState {
        // Read safely.
        get { lock.withLock { value } }
        // Written safely.
        set { lock.withLock { value = newValue } }
    }
}
