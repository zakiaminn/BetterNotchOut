// CoreGraphics provides the event flags.
import CoreGraphics
// Foundation provides NSNumber.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import SystemBridge

/// Listing desktops, reading the system's desktop shortcuts and splitting text for typing. Nothing
/// here posts a key.
@Suite("Spaces and keys")
struct SpacesAndKeysTests {
    /// Desktops and full-screen apps are listed in order; other kinds are skipped.
    @Test func parsesSpaces() {
        // Two desktops and a full-screen app, on the second desktop.
        let entry: [String: Any] = [
            "Display Identifier": "AAA", "Current Space": ["id64": UInt64(7), "type": 0],
            "Spaces": [
                // The first desktop can have no name.
                ["id64": UInt64(3), "type": 0, "uuid": ""],
                // A named one.
                ["id64": UInt64(7), "type": 0, "uuid": "U-7"],
                // A system Space.
                ["id64": UInt64(8), "type": 2, "uuid": "U-8"],
                // A full-screen app.
                ["id64": UInt64(9), "type": 4, "uuid": "U-9"],
            ],
        ]
        // Parsed, with an entry nobody understands beside it.
        let displays = SpacesBridge.parse([entry, ["Something": "Else"]])
        // Three Spaces.
        #expect(
            displays == [
                DisplaySpaces(
                    display: "AAA",
                    spaces: [
                        DesktopSpace(id: 3, uuid: ""), DesktopSpace(id: 7, uuid: "U-7"),
                        DesktopSpace(id: 9, uuid: "U-9", isFullScreen: true),
                    ], current: 7)
            ])
        // A changed format.
        #expect(SpacesBridge.parse([["Something": "Else"]]) == nil)
    }

    /// The real bridge lists at least one desktop, with the current one among them.
    @Test func listsRealSpaces() async throws {
        // Its own (empty) kill-switch suite.
        let bridge = SpacesBridge(defaultsSuiteName: "spaces-\(UUID().uuidString)")
        // Read-only; some build machines have no window server session.
        guard let displays = await bridge.displays(), let first = displays.first else { return }
        // Consistent.
        #expect(first.spaces.contains { $0.id == first.current })
    }

    /// Untouched preferences mean ⌃← and ⌃→ and no numbered shortcuts; changes are followed.
    @Test func readsDesktopShortcuts() {
        // Never changed.
        let fresh = DesktopShortcuts.parse([:])
        // The arrows.
        #expect(fresh.previous?.keyCode == 123 && fresh.next?.keyCode == 124 && fresh.direct.isEmpty)
        // As System Settings writes them.
        func entry(_ enabled: Bool, _ key: Int, _ flags: Int) -> [String: Any] {
            // Character, key, modifiers.
            ["enabled": enabled, "value": ["type": "standard", "parameters": [65535, key, flags] as [NSNumber]]]
        }
        // ⌃← off, ⌃→ now ⌘→, ⌃1 on, ⌃2 off.
        let changed = DesktopShortcuts.parse([
            "79": entry(false, 123, 8_650_752), "81": entry(true, 124, 1_048_576), "118": entry(true, 18, 262144),
            "119": entry(false, 19, 262144),
        ])
        // Off.
        #expect(changed.previous == nil)
        // Changed.
        #expect(changed.next == KeyCombination(keyCode: 124, flags: .maskCommand))
        // Only the first desktop.
        #expect(changed.direct == [1: KeyCombination(keyCode: 18, flags: .maskControl)])
    }

    /// Long text is split without ever cutting a character in half.
    @Test func splitsText() {
        // Nothing to type.
        #expect(SyntheticKeys.chunks(of: "").isEmpty)
        // A family of eleven units, twice, with words around it.
        let text = "Hello there 👨‍👩‍👧‍👦👨‍👩‍👧‍👦 and a longer sentence after it, with accents: éàü"
        // Split.
        let chunks = SyntheticKeys.chunks(of: text)
        // Each fits.
        #expect(chunks.allSatisfy { $0.count <= SyntheticKeys.chunkLimit && !$0.isEmpty })
        // Whole characters only: every piece reads back on its own.
        #expect(chunks.map { String(decoding: $0, as: UTF16.self) }.joined() == text)
        // No broken halves.
        #expect(chunks.allSatisfy { !String(decoding: $0, as: UTF16.self).contains("\u{FFFD}") })
    }

    /// The typing double refuses without permission and remembers otherwise.
    @Test func typingDouble() async {
        // Not allowed.
        let refused = MemoryKeyTyper(allowed: false)
        // Nothing typed.
        #expect(await refused.type("hi") == false && refused.typed.isEmpty)
        // Allowed.
        let typer = MemoryKeyTyper()
        // Typed.
        await typer.type("hi")
        // Pressed.
        await typer.press(KeyCombination(keyCode: 124, flags: .maskControl))
        // Remembered.
        #expect(typer.typed == ["hi"] && typer.pressed.map(\.keyCode) == [124])
    }
}
