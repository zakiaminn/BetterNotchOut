// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the context.
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
// SystemBridge provides the Spaces and typing doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import Spaces

/// Desktops: numbering, names, the way to one, and announcing switches. No key is ever pressed.
@MainActor
@Suite("Spaces")
struct SpacesTests {
    /// ⌃←, ⌃→ and nothing else.
    private nonisolated static let arrows = DesktopShortcuts(
        previous: KeyCombination(keyCode: 123, flags: .maskControl),
        next: KeyCombination(keyCode: 124, flags: .maskControl), direct: [:])
    /// Two displays: three desktops and a full-screen app, then one desktop.
    private static let displays = [
        DisplaySpaces(
            display: "AAA",
            spaces: [
                DesktopSpace(id: 1, uuid: ""), DesktopSpace(id: 2, uuid: "u-2"),
                DesktopSpace(id: 3, uuid: "u-3", isFullScreen: true), DesktopSpace(id: 4, uuid: "u-4"),
            ], current: 1),
        DisplaySpaces(display: "BBB", spaces: [DesktopSpace(id: 9, uuid: "u-9")], current: 9),
    ]

    /// Desktops are numbered across displays like Mission Control, and names stick to their ID.
    @Test func entriesAndNames() {
        // One name.
        let text = DesktopList.renaming("u-4", to: "  Music ", in: "")
        // Listed.
        let entries = DesktopList.entries(from: Self.displays, names: DesktopList.names(from: text))
        // Numbers skip the full-screen app.
        #expect(entries.map(\.number) == [1, 2, nil, 3, 4])
        // One current per display.
        #expect(entries.map(\.isCurrent) == [true, false, false, false, true])
        // Trimmed.
        #expect(entries[3].title == "Music")
        // The first desktop has an ID of its own even without one from the system.
        #expect(entries[0].id == "first.0" && Set(entries.map(\.id)).count == 5)
        // Renamed again replaces it; an empty name forgets it.
        #expect(DesktopList.names(from: DesktopList.renaming("u-4", to: "Mail", in: text)) == ["u-4": "Mail"])
        // Forgotten.
        #expect(DesktopList.renaming("u-4", to: " ", in: text).isEmpty)
    }

    /// Straight there when the numbered shortcut is on, else step by step, else not at all.
    @Test func routes() {
        // The entries.
        let entries = DesktopList.entries(from: Self.displays, names: [:])
        // ⌃2 is on.
        let two = KeyCombination(keyCode: 19, flags: .maskControl)
        // With the arrows.
        let shortcuts = DesktopShortcuts(previous: Self.arrows.previous, next: Self.arrows.next, direct: [2: two])
        // Already there.
        #expect(SpaceRoute.to(entries[0], in: entries, shortcuts: shortcuts, activeDisplay: 0) == .arrived)
        // Straight to 2.
        #expect(SpaceRoute.to(entries[1], in: entries, shortcuts: shortcuts, activeDisplay: 0) == .press(two, times: 1))
        // Desktop 3 is three steps on, past the full-screen app.
        #expect(
            SpaceRoute.to(entries[3], in: entries, shortcuts: shortcuts, activeDisplay: 0)
                == .press(KeyCombination(keyCode: 124, flags: .maskControl), times: 3))
        // The arrows act on the other display now.
        #expect(SpaceRoute.to(entries[3], in: entries, shortcuts: shortcuts, activeDisplay: 1) == .unreachable)
        // Everything turned off.
        #expect(
            SpaceRoute.to(
                entries[1], in: entries, shortcuts: DesktopShortcuts(previous: nil, next: nil, direct: [:]),
                activeDisplay: 0) == .unreachable)
    }

    /// Starts a feature.
    /// - Parameters:
    ///   - spaces: The Spaces.
    ///   - keys: The typing double.
    ///   - popups: Records popups.
    private func start(
        _ spaces: MemorySpaces, keys: MemoryKeyTyper, popups: PopupRecorder
    ) async throws -> (SpacesFeature, FeatureContext) {
        // Settings of its own.
        let context = FeatureContext(
            featureID: SpacesFeature.id,
            settings: SettingsStore(defaults: MemoryDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry(), activities: popups.center())
        // The feature.
        let feature = SpacesFeature(
            context: context,
            environment: SpacesEnvironment(
                spaces: spaces, keys: keys, shortcuts: { Self.arrows }, activeDisplay: { "AAA" }, pause: .zero))
        // Started.
        try await feature.start()
        // The first read.
        await feature.reading?.value
        // Ready.
        return (feature, context)
    }

    /// Switching presses the arrows; a switch is announced once with the desktop's name.
    @Test func switchesAndAnnounces() async throws {
        // Doubles.
        let spaces = MemorySpaces(Self.displays)
        // Keys.
        let keys = MemoryKeyTyper()
        // Popups.
        let popups = PopupRecorder()
        // Started.
        let (feature, context) = try await start(spaces, keys: keys, popups: popups)
        // Starting says nothing.
        #expect(popups.popups.isEmpty && feature.model.entries.count == 5 && feature.model.canSwitch)
        // Named.
        feature.rename(feature.model.entries[3], to: "Music")
        // Go there.
        feature.go(to: feature.model.entries[3], closesIsland: false)
        // Pressed.
        await feature.switching?.value
        // Three times right.
        #expect(keys.pressed == Array(repeating: KeyCombination(keyCode: 124, flags: .maskControl), count: 3))
        // The system switched.
        spaces.set([
            DisplaySpaces(display: "AAA", spaces: Self.displays[0].spaces, current: 4), Self.displays[1],
        ])
        // It announces that.
        feature.read(announcing: true)
        // Read.
        await feature.reading?.value
        // By name.
        #expect(popups.popups.map(\.title) == ["Music"])
        // The same desktop again is no news.
        feature.read(announcing: true)
        // Read.
        await feature.reading?.value
        // Still one.
        #expect(popups.popups.count == 1)
        // One to the left.
        feature.step(by: -1)
        // Pressed.
        await feature.switching?.value
        // ⌃←.
        #expect(keys.pressed.last?.keyCode == 123)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }

    /// Without Accessibility, or on a macOS where Spaces can't be read, the user is told.
    @Test func explainsWhatIsMissing() async throws {
        // Not allowed to press keys.
        let keys = MemoryKeyTyper(allowed: false)
        // Popups.
        let popups = PopupRecorder()
        // Unreadable Spaces.
        let spaces = MemorySpaces(nil)
        // Started.
        let (feature, _) = try await start(spaces, keys: keys, popups: popups)
        // The tab says so.
        #expect(!feature.model.isAvailable && feature.model.entries.isEmpty)
        // Tried anyway.
        feature.step(by: 1)
        // Told.
        #expect(popups.popups.count == 1 && keys.pressed.isEmpty)
        // Stopped.
        await feature.stop()
    }
}
