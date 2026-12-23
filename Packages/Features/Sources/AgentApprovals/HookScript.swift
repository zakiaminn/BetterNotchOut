// AIUsage knows the agents.
import AIUsage
// Foundation provides files.
import Foundation
// NotchKit changes other programs' files safely.
import NotchKit

/// The agents that can ask from the island.
enum ApprovalAgent: String, CaseIterable, Codable, Sendable {
    /// Claude Code.
    case claude
    /// Codex.
    case codex

    /// The agent in the usage logs.
    var tool: AgentTool {
        // The same two.
        switch self {
        // Claude Code.
        case .claude: .claudeCode
        // Codex.
        case .codex: .codex
        }
    }

    /// Its name.
    var displayName: String {
        // As everywhere.
        tool.displayName
    }

    /// Its folder in the home folder. It's there once the agent has been used.
    var folder: String {
        // Hidden, both of them.
        switch self {
        // Claude Code's.
        case .claude: ".claude"
        // Codex's.
        case .codex: ".codex"
        }
    }

    /// Its hook settings, from the home folder.
    var settingsPath: String {
        // Each has its own file.
        switch self {
        // Along with all other settings.
        case .claude: ".claude/settings.json"
        // Only hooks.
        case .codex: ".codex/hooks.json"
        }
    }

    /// The events we want to hear about.
    var events: [String] {
        // Both ask and finish; Claude Code also says when it waits for something else.
        switch self {
        // Three.
        case .claude: ["PermissionRequest", "Notification", "Stop"]
        // Two.
        case .codex: ["PermissionRequest", "Stop"]
        }
    }
}

/// Installs our small script and the lines that run it.
struct HookInstaller: Sendable {
    /// How long the agent waits for our script, in seconds: longer than the script waits for us.
    static let timeout = 130
    /// How long the script waits for the app, in seconds: longer than the app waits for the user.
    static let patience = 125

    /// The user's home folder.
    let home: URL
    /// Our folder: the script, the socket and the backups.
    let folder: URL

    /// The script.
    var script: URL {
        // Its path must not change: Codex would ask for trust again.
        folder.appendingPathComponent("hook.sh")
    }

    /// The socket the script talks to. The script looks for it in its own folder.
    var socket: URL {
        // A short name: macOS allows 103 characters for all of it.
        folder.appendingPathComponent("sock")
    }

    /// Whether an agent has been used on this Mac.
    /// - Parameter agent: The agent.
    func isPresent(_ agent: ApprovalAgent) -> Bool {
        // It has a folder.
        FileManager.default.fileExists(atPath: home.appendingPathComponent(agent.folder).path)
    }

    /// The file an agent's hooks are in.
    /// - Parameter agent: The agent.
    func editor(for agent: ApprovalAgent) -> ConfigFileEditor {
        // With the backup in our folder.
        ConfigFileEditor(file: home.appendingPathComponent(agent.settingsPath), folder: folder)
    }

    /// Our entries for an agent.
    /// - Parameter agent: The agent.
    func hooks(for agent: ApprovalAgent) -> HookFile {
        // The path the way a shell wants it.
        let path = Self.escaped(script.path)
        // Nothing happens, and nothing fails, if the script is gone.
        return HookFile(
            command: #"[ ! -x "\#(path)" ] || "\#(path)" \#(agent.rawValue)"#, mark: path, timeout: Self.timeout,
            events: agent.events)
    }

    /// Writes the script, or a newer one.
    func installScript() throws {
        // Only the user can look into it.
        try ConfigFileEditor.makePrivateFolder(folder)
        // Only the user can run it.
        try ConfigFileEditor.writePrivately(Data(Self.text.utf8), to: script, executable: true)
    }

    /// Puts our entries into an agent's settings.
    /// - Parameter agent: The agent.
    func install(_ agent: ApprovalAgent) throws {
        // What to put in.
        let hooks = hooks(for: agent)
        // In place of older ones.
        try editor(for: agent).install(hooks.adding(to:), undo: hooks.removing(from:original:))
    }

    /// Takes our entries out of an agent's settings.
    /// - Parameter agent: The agent.
    func uninstall(_ agent: ApprovalAgent) throws {
        // Whatever is there of ours.
        try editor(for: agent).uninstall(undo: hooks(for: agent).removing(from:original:))
    }

    /// Whether an agent's settings have our entries now.
    /// - Parameter agent: The agent.
    func isInstalled(_ agent: ApprovalAgent) -> Bool {
        // As the agent reads them.
        guard let content = try? Data(contentsOf: home.appendingPathComponent(agent.settingsPath)) else { return false }
        // All of them.
        return hooks(for: agent).isIn(content)
    }

    /// Deletes the script and the socket.
    func removeScript() {
        // Not needed any more.
        try? FileManager.default.removeItem(at: script)
        // Gone with the server, usually.
        try? FileManager.default.removeItem(at: socket)
    }

    /// A path inside a shell's double quotes.
    /// - Parameter path: The path.
    static func escaped(_ path: String) -> String {
        // The four characters that mean something there.
        path.reduce(into: "") { result, character in
            // With a backslash in front.
            if "\\\"$`".contains(character) { result.append("\\") }
            // The character.
            result.append(character)
        }
    }

    /// The script: sends the question to the app and prints the answer, if there is one.
    static let text = """
        #!/bin/zsh -f
        # Part of BetterNotchOut (Settings > Agent Approvals). It shows this agent's questions in the island.
        # Without an answer it prints nothing, and the agent asks in the terminal as always.

        # Plain zsh, whatever the user's own settings are.
        emulate -R zsh
        # Lengths in bytes, not in characters.
        setopt no_multibyte
        # The app may hang up at any time.
        trap '' PIPE
        # The app listens here while it runs.
        socket=${0:h}/sock
        # It doesn't run.
        [[ -S $socket ]] || exit 0
        # Talks to a socket without another program.
        zmodload zsh/net/socket 2>/dev/null || exit 0
        # What the agent says.
        question=$(</dev/stdin)
        # Who asks, and from which app; then the question itself.
        message="${1//[^a-z]/}"$'\\t'"$PPID"$'\\t'"${__CFBundleIdentifier//[^A-Za-z0-9._-]/}"$'\\n'"$question"
        # Nobody listens any more.
        zsocket $socket 2>/dev/null || exit 0
        # The connection.
        typeset -i connection=$REPLY
        # The length first, so that the app knows when it has everything.
        print -rn -u $connection -- "BNO1 ${#message}"$'\\n'"$message" 2>/dev/null || exit 0
        # One line, or nothing if the app hangs up. The app does so after two minutes; this is for when it can't.
        IFS= read -r -t \(patience) -u $connection answer 2>/dev/null || exit 0
        # The agent reads it.
        [[ -n $answer ]] && print -r -- "$answer"
        # Never an error: the agent would show it.
        exit 0

        """
}
