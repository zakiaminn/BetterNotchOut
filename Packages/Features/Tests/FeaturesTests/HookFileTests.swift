// Foundation provides JSON.
import Foundation
// NotchKit changes files safely.
import NotchKit
// The test framework.
import Testing

// The code under test.
@testable import AgentApprovals

/// Our lines in the agents' settings files.
@Suite("Agent hook files")
struct HookFileTests {
    /// The entries we test with.
    static let hooks = HookFile(
        command: #"[ ! -x "/x/agents/hook.sh" ] || "/x/agents/hook.sh" claude"#, mark: "/x/agents/hook.sh",
        timeout: 130,
        events: ["PermissionRequest", "Stop"])

    /// Files the way people have them.
    static let files = [
        // Nothing in it.
        "{}", "{}\n", "{ }", "{\n}\n",
        // All on one line.
        #"{"model":"opus"}"#, #"{ "model": "opus", "hooks": {} }"#,
        // Indented with two spaces, four and tabs.
        "{\n  \"model\": \"opus\"\n}\n", "{\n    \"model\": \"opus\",\n    \"hooks\": {\n    }\n}",
        "{\n\t\"hooks\": {\n\t\t\"Stop\": []\n\t}\n}\n",
        // Lines that end like on Windows.
        "{\r\n  \"model\": \"opus\"\r\n}\r\n",
        // Hooks of someone else, for the same event and for another one.
        """
        {
          "hooks": {
            "Stop": [
              {
                "matcher": "",
                "hooks": [{ "type": "command", "command": "say done" }]
              }
            ],
            "PostToolUse": [{ "hooks": [{"type": "command", "command": "echo \\"über\\" # {[,"}] }]
          },
          "permissions": { "allow": ["Bash(ls:*)"] }
        }

        """,
        // Odd, but JSON.
        "{\n\n\n  \"a\" : [ 1 , 2.5e-3 , null ] ,\n \"b\":{\"c\":\"\\u007d\\\\\"}  }",
    ]

    /// The commands for an event, as an agent reads them.
    /// - Parameters:
    ///   - event: The event.
    ///   - data: The file.
    static func commands(_ event: String, in data: Data) throws -> [String] {
        // The file.
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        // The groups.
        let groups = (root["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
        // Their commands.
        return groups.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
    }

    /// In and out again, byte for byte.
    @Test("Putting hooks in keeps everything, taking them out restores it", arguments: files)
    func roundTrip(_ file: String) throws {
        // The file.
        let before = Data(file.utf8)
        // With our hooks.
        let after = try Self.hooks.adding(to: before)
        // Still JSON, with ours at the end.
        #expect(try Self.commands("PermissionRequest", in: after).last == Self.hooks.command)
        // For both events.
        #expect(try Self.commands("Stop", in: after).last == Self.hooks.command)
        // Recognized.
        #expect(Self.hooks.isIn(after) && !Self.hooks.isIn(before))
        // Nothing else has changed.
        let kept = try #require(try JSONSerialization.jsonObject(with: before) as? NSDictionary)
        // Without ours.
        let removed = try #require(try Self.hooks.removing(from: after, original: before))
        // The same content.
        #expect(try JSONSerialization.jsonObject(with: removed) as? NSDictionary == kept)
        // Once more in and out changes nothing.
        #expect(
            try Self.hooks.adding(to: removed)
                == Self.hooks.adding(to: Self.hooks.removing(from: after, original: before)))
        // Files that had something in them come back byte for byte even without the backup.
        if !kept.allKeys.isEmpty, (kept["hooks"] as? NSDictionary)?.count != 0 { #expect(removed == before) }
    }

    /// What our lines look like.
    @Test("New hooks look like the file around them")
    func looks() throws {
        // Two spaces.
        let after = try HookFile(command: "c", mark: "c", timeout: 130, events: ["Stop"]).adding(
            to: Data("{\n  \"model\": \"opus\"\n}\n".utf8))
        // Indented the same way.
        #expect(
            String(decoding: after, as: UTF8.self) == """
                {
                  "model": "opus",
                  "hooks": {
                    "Stop": [
                      {
                        "hooks": [
                          {
                            "type": "command",
                            "command": "c",
                            "timeout": 130
                          }
                        ]
                      }
                    ]
                  }
                }

                """)
    }

    /// Someone else's changes stay while ours go.
    @Test("Changes made in the meantime stay")
    func changedMeanwhile() throws {
        // A file that we made.
        let ours = try Self.hooks.adding(to: nil)
        // It goes when nothing else is in it.
        #expect(try Self.hooks.removing(from: ours, original: nil) == nil)
        // Someone adds a setting in front and a hook of their own behind ours.
        let edited = String(decoding: ours, as: UTF8.self)
            .replacingOccurrences(of: "{\n  \"hooks\"", with: "{\n  \"theme\": \"dark\",\n  \"hooks\"")
            .replacingOccurrences(of: "\"Stop\": [", with: "\"Stop\": [ {\"hooks\": [{\"command\": \"mine\"}]},")
        // Ours go.
        let after = try #require(try Self.hooks.removing(from: Data(edited.utf8), original: nil))
        // Theirs stay.
        #expect(try Self.commands("Stop", in: after) == ["mine"])
        // The empty list went, too.
        #expect(!String(decoding: after, as: UTF8.self).contains("PermissionRequest"))
        // The setting stays.
        #expect(String(decoding: after, as: UTF8.self).contains(#""theme": "dark""#))
        // Someone put their own hook into our group.
        let shared =
            #"{"hooks":{"Stop":[{"hooks":[{"command":"a"},{"command":"\#("/x/agents/hook.sh")"},{"command":"b"}]}]}}"#
        // Only ours goes.
        #expect(
            try Self.hooks.removing(from: Data(shared.utf8), original: Data(shared.utf8))
                == Data(#"{"hooks":{"Stop":[{"hooks":[{"command":"a"},{"command":"b"}]}]}}"#.utf8))
        // Without any of ours nothing changes.
        #expect(
            try Self.hooks.removing(from: Data("not json at all".utf8), original: nil) == Data("not json at all".utf8))
    }

    /// Files we don't touch.
    @Test(
        "Files with mistakes are left alone",
        arguments: [
            "[]", "{", "{\"a\":1,}", "{\"a\":1 \"b\":2}", "// note\n{}", "{\"a\":1}{}", "{\"a\":01}", "{\"a\":tru}",
            "{\"hooks\":[]}", "{\"hooks\":{\"Stop\":{}}}", "{\"a\":1,\"a\":2}", "{\"a\":\"\n\"}", "{\"a\":\"open}",
            "\u{FEFF}{}", String(repeating: "[", count: 5000),
        ])
    func malformed(_ file: String) {
        // Said so.
        #expect(throws: ConfigFileEditor.Problem.malformed) { try Self.hooks.adding(to: Data(file.utf8)) }
    }

    /// Through the real editor, in a folder of its own.
    @Test("Both agents' files come back byte for byte")
    func installer() throws {
        // A home folder with an odd name.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ho me$\"-\(UUID().uuidString)")
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: home) }
        // Ours.
        let installer = HookInstaller(home: home, folder: home.appendingPathComponent("app/agents"))
        // Claude Code is there with settings, Codex without a hooks file.
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".claude"), withIntermediateDirectories: true)
        // Its folder only.
        try FileManager.default.createDirectory(
            at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        // The settings.
        let settings = home.appendingPathComponent(".claude/settings.json")
        // With hooks of someone else.
        let before = Data(Self.files[10].utf8)
        // Written.
        try before.write(to: settings)
        // Both are there.
        #expect(ApprovalAgent.allCases.allSatisfy { installer.isPresent($0) && !installer.isInstalled($0) })
        // In.
        for agent in ApprovalAgent.allCases { try installer.install(agent) }
        // Both have them.
        #expect(ApprovalAgent.allCases.allSatisfy(installer.isInstalled))
        // Codex takes nothing but "hooks" at the top.
        let codex = try Data(contentsOf: home.appendingPathComponent(".codex/hooks.json"))
        // Just that.
        #expect(try (JSONSerialization.jsonObject(with: codex) as? [String: Any])?.keys.sorted() == ["hooks"])
        // Twice is once.
        try installer.install(.claude)
        // One line of ours.
        #expect(try Self.commands("PermissionRequest", in: Data(contentsOf: settings)).count == 1)
        // Out.
        for agent in ApprovalAgent.allCases { try installer.uninstall(agent) }
        // As it was.
        #expect(try Data(contentsOf: settings) == before)
        // The file we made is gone, its folder stays.
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(".codex").path).isEmpty)
    }
}
