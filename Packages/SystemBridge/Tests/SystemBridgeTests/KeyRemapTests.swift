// Foundation makes a stand-in tool.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import SystemBridge

/// Remapping Caps Lock, against a script that stands in for the system's tool: the real keyboard
/// is never touched.
@Suite("Key remapping")
struct KeyRemapTests {
    /// Reads what the tool prints, and refuses what it can't put back.
    @Test func parsing() {
        // Nothing mapped.
        #expect(KeyRemapBridge.parse("(null)\n") == [] && KeyRemapBridge.parse("(\n)\n") == [])
        // One, as the tool prints it.
        let one = """
            (
                    {
                    HIDKeyboardModifierMappingDst = 30064771129;
                    HIDKeyboardModifierMappingSrc = 30064771296;
                }
            )
            """
        // Right Control as Caps Lock.
        #expect(KeyRemapBridge.parse(one) == [KeyMapping(source: 30_064_771_296, destination: 30_064_771_129)])
        // Something else.
        #expect(KeyRemapBridge.parse("{ nonsense") == nil && KeyRemapBridge.parse("( { Other = 1; } )") == nil)
        // Written the way the tool reads it.
        #expect(
            KeyRemapBridge.argument(for: [KeyMapping(source: 1, destination: 2)])
                == #"{"UserKeyMapping":[{"HIDKeyboardModifierMappingSrc":1,"HIDKeyboardModifierMappingDst":2}]}"#)
        // Cleared.
        #expect(KeyRemapBridge.argument(for: []) == #"{"UserKeyMapping":[]}"#)
    }

    /// A tool that keeps its mapping in a file.
    private struct FakeTool {
        /// Its folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        /// The script.
        var path: String { folder.appendingPathComponent("tool").path }
        /// What was last set.
        var state: String {
            // As written by the script.
            (try? String(contentsOf: folder.appendingPathComponent("set"), encoding: .utf8)) ?? ""
        }

        /// Writes the script.
        /// - Parameters:
        ///   - initial: What's mapped at first, as the tool prints it.
        ///   - works: Whether setting does anything.
        init(initial: String, works: Bool = true) throws {
            // Its folder.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // The state at first.
            try initial.write(to: folder.appendingPathComponent("get"), atomically: true, encoding: .utf8)
            // Reads print the file; writes are noted, and Caps Lock shows up in the next read.
            let script = """
                #!/bin/sh
                cd "$(dirname "$0")"
                if [ "$2" = "--get" ]; then cat get; exit 0; fi
                \(works ? "" : "exit 0")
                printf '%s' "$3" > set
                case "$3" in
                *30064771181*) printf '( { HIDKeyboardModifierMappingSrc = 30064771129; HIDKeyboardModifierMappingDst = 30064771181; } )' > get ;;
                *) printf '(null)' > get ;;
                esac
                """
            // The script.
            try script.write(toFile: path, atomically: true, encoding: .utf8)
            // Runnable.
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        }

        /// Deletes it.
        func remove() { try? FileManager.default.removeItem(at: folder) }
    }

    /// The user's own mapping stays while Caps Lock is remapped, and comes back exactly afterwards.
    @Test func restoresTheOriginal() async throws {
        // Caps Lock as Control, and one other key.
        let tool = try FakeTool(
            initial:
                "( { HIDKeyboardModifierMappingSrc = 30064771129; HIDKeyboardModifierMappingDst = 30064771296; }, { HIDKeyboardModifierMappingSrc = 5; HIDKeyboardModifierMappingDst = 6; } )"
        )
        // Gone afterwards.
        defer { tool.remove() }
        // The bridge.
        let bridge = KeyRemapBridge(tool: tool.path, isAllowed: true)
        // Remapped.
        #expect(await bridge.begin())
        // The other key is still there; Caps Lock has one mapping.
        #expect(KeyMappingText.count(of: "30064771129", in: tool.state) == 1 && tool.state.contains(#"Src":5"#))
        // A second time changes nothing.
        #expect(await bridge.begin())
        // Put back.
        await bridge.end()
        // Both, as they were.
        #expect(
            tool.state
                == KeyRemapBridge.argument(for: [
                    KeyMapping(source: 30_064_771_129, destination: 30_064_771_296),
                    KeyMapping(source: 5, destination: 6),
                ]))
    }

    /// If the app dies, the pipe closes and the shell puts the mapping back by itself.
    @Test func survivesACrash() async throws {
        // Nothing mapped.
        let tool = try FakeTool(initial: "(null)")
        // Gone afterwards.
        defer { tool.remove() }
        // A bridge that's simply forgotten, like a crashed app's.
        var bridge: KeyRemapBridge? = KeyRemapBridge(tool: tool.path, isAllowed: true)
        // Remapped.
        #expect(await bridge?.begin() == true)
        // Caps Lock is F18.
        #expect(tool.state.contains("30064771181"))
        // Gone, and its pipe with it.
        bridge = nil
        // The shell needs a moment.
        for _ in 0..<200 where tool.state != #"{"UserKeyMapping":[]}"# { try await Task.sleep(for: .milliseconds(10)) }
        // Cleared again.
        #expect(tool.state == #"{"UserKeyMapping":[]}"#)
    }

    /// A refused, unreadable or forbidden mapping is reported, and nothing is left changed.
    @Test func failures() async throws {
        // A tool that ignores writes.
        let deaf = try FakeTool(initial: "(null)", works: false)
        // One whose answer makes no sense.
        let odd = try FakeTool(initial: "something new")
        // One that already does it.
        let done = try FakeTool(
            initial: "( { HIDKeyboardModifierMappingSrc = 30064771129; HIDKeyboardModifierMappingDst = 30064771181; } )"
        )
        // Gone afterwards.
        defer { for tool in [deaf, odd, done] { tool.remove() } }
        // Not remapped.
        #expect(await KeyRemapBridge(tool: deaf.path, isAllowed: true).begin() == false)
        // Not even tried.
        #expect(await KeyRemapBridge(tool: odd.path, isAllowed: true).begin() == false && odd.state.isEmpty)
        // The user's own: works, and is never touched.
        let own = KeyRemapBridge(tool: done.path, isAllowed: true)
        // On.
        #expect(await own.begin())
        // Off.
        await own.end()
        // Never written.
        #expect(done.state.isEmpty)
        // Outside an app bundle, like here, the shared one refuses.
        #expect(await KeyRemapBridge.shared.begin() == false)
    }
}

/// Counts text in text.
private enum KeyMappingText {
    /// How often a part appears.
    /// - Parameters:
    ///   - part: The part.
    ///   - text: The text.
    static func count(of part: String, in text: String) -> Int {
        // Pieces between them.
        text.components(separatedBy: part).count - 1
    }
}
