// AppKit provides NSEvent.
import AppKit
// NotchUI provides the motion system.
import NotchUI
// Swift Testing provides @Test and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Typing in the island's real window keeps the island open.
@MainActor
struct PanelTypingTests {
    /// A key event for a window.
    /// - Parameters:
    ///   - kind: Down or up.
    ///   - characters: What it types.
    ///   - flags: The modifiers held.
    private func key(
        _ kind: NSEvent.EventType, _ characters: String, flags: NSEvent.ModifierFlags = []
    ) throws -> NSEvent {
        // As the keyboard sends it.
        try #require(
            NSEvent.keyEvent(
                with: kind, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 0))
    }

    /// Keys and ⌘ shortcuts sent to the window restart the countdown; letting go of a key doesn't.
    @Test func keysInTheWindowRestartTheCountdown() throws {
        // A closed island.
        let fixture = try IslandFixture()
        // Its real window, never shown.
        let controller = NotchPanelController(
            island: fixture.island,
            services: IslandServices(
                settings: fixture.settings, motion: MotionSystem(readSystemReduceMotion: { false }),
                tabs: TabRegistry(), buttons: HeaderButtonRegistry(), status: StatusRegistry(),
                actions: IslandActions(openSettings: { _ in })))
        // Opened with the shortcut.
        fixture.island.send(.toggle)
        // Each countdown started so far, pending or not.
        func countdowns() -> Int {
            // The default is 8 s.
            fixture.scheduler.items.filter { $0.delay == 8 }.count
        }
        // The first.
        let opened = countdowns()
        // Just that one.
        #expect(opened == 1)
        // A letter.
        controller.panel.sendEvent(try key(.keyDown, "a"))
        // AppKit may offer the window an unused key twice, so how many doesn't matter.
        let typed = countdowns()
        // Started over.
        #expect(typed > opened)
        // The letter comes up.
        controller.panel.sendEvent(try key(.keyUp, "a"))
        // Nothing new.
        #expect(countdowns() == typed)
        // ⌘V.
        _ = controller.panel.performKeyEquivalent(with: try key(.keyDown, "v", flags: .command))
        // Started over.
        #expect(countdowns() > typed)
        // Only the last one is still running.
        #expect(fixture.scheduler.pendingDelays == [8])
        // Closed for good.
        controller.tearDown()
    }
}
