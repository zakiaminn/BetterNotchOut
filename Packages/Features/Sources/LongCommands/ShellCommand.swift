// AgentApprovals finds the way back to a terminal.
import AgentApprovals
// Foundation provides dates.
import Foundation

/// What the shell's script sent.
struct ShellMessage: Equatable, Sendable {
    /// What happened.
    enum Event: Equatable, Sendable {
        /// A command begins.
        case start(folder: String, command: String)
        /// It has ended, with this code.
        case end(code: Int)
    }

    /// The shell.
    var shell: pid_t
    /// The app it runs in, as far as the shell knows.
    var app: String?
    /// What happened.
    var event: Event

    /// Reads a message.
    /// - Parameter data: The kind, the shell, the app and a code on the first line; then the folder and the command.
    init?(_ data: Data) {
        // As text.
        let text = String(decoding: data, as: UTF8.self)
        // The first line and the rest.
        let parts = text.split(separator: "\n", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
        // Its four words.
        let words = parts[0].split(separator: "\t", omittingEmptySubsequences: false)
        // Who.
        guard words.count == 4, let shell = pid_t(words[1]), shell > 0 else { return nil }
        // Kept.
        self.shell = shell
        // If it's known.
        app = words[2].isEmpty ? nil : String(words[2])
        // By kind.
        switch words[0] {
        // With a folder and a command.
        case "start" where parts.count == 3: event = .start(folder: parts[1], command: parts[2])
        // With a code.
        case "end":
            // A number.
            guard let code = Int(words[3]) else { return nil }
            // Kept.
            event = .end(code: code)
        // Not ours.
        default: return nil
        }
    }
}

/// A command that runs in a shell.
struct RunningCommand: Identifiable, Equatable, Sendable {
    /// The shell; it runs one at a time.
    let id: pid_t
    /// What the user typed, on one line.
    let title: String
    /// The folder it runs in.
    let folder: String
    /// When it began.
    let started: Date
    /// Where the terminal is.
    let place: TerminalPlace?
}

/// Reads command lines, just enough to know what to show.
enum CommandLine {
    /// Programs that run until the user leaves them, so how long they take says nothing.
    static let interactive: Set<String> = [
        "agy", "aider", "bash", "btop", "claude", "codex", "copilot", "cursor-agent", "emacs", "fg", "fish", "fzf",
        "gemini",
        "helix", "htop", "hx", "irb", "k9s", "lazygit", "less", "lldb", "man", "micro", "mosh", "more", "mysql", "nano",
        "nvim",
        "opencode", "psql", "ranger", "screen", "sftp", "sqlite3", "ssh", "telnet", "tig", "tmux", "top", "vi", "view",
        "vim", "vimdiff", "watch", "yazi", "zellij", "zsh",
    ]
    /// Words in front of a program that only say how to run it.
    private static let prefixes: Set<String> = [
        "sudo", "command", "builtin", "exec", "noglob", "nocorrect", "time", "nohup", "caffeinate", "env",
    ]

    /// The program a command line starts, without its path.
    /// - Parameter command: The command line.
    static func program(of command: String) -> String? {
        // Word by word.
        command.split(whereSeparator: \.isWhitespace).lazy.map(String.init).first { word in
            // Not "NAME=value", not a word in front, and not one of its options.
            !isAssignment(word) && !prefixes.contains(word) && !word.hasPrefix("-")
        }.map { ($0 as NSString).lastPathComponent }
    }

    /// Whether a command is worth showing.
    /// - Parameters:
    ///   - command: The command line.
    ///   - ignored: More programs the user doesn't want to see, with spaces or commas in between.
    static func isShown(_ command: String, ignored: String) -> Bool {
        // A space in front keeps a command out of the shell's history, and out of here.
        guard let first = command.first, !first.isWhitespace, let program = program(of: command) else { return false }
        // The user's own list.
        let more = ignored.split { $0.isWhitespace || $0 == "," }.map(String.init)
        // On neither.
        return !interactive.contains(program) && !more.contains(program)
    }

    /// A command line for the island: on one line, without what's set in front, which is where passwords are.
    /// - Parameter command: The command line.
    static func title(of command: String) -> String {
        // Its words, from the first one that's a command.
        let words = command.split(whereSeparator: \.isWhitespace).map(String.init).drop(while: isAssignment)
        // Together, without characters that can't be seen.
        let line = String(
            words.joined(separator: " ").unicodeScalars.filter {
                $0.properties.generalCategory != .format && $0.properties.generalCategory != .control
            })
        // As much as anyone reads.
        return line.count > 120 ? line.prefix(120) + "…" : line
    }

    /// Whether a word sets a variable for the command behind it.
    /// - Parameter word: The word.
    private static func isAssignment(_ word: String) -> Bool {
        // A name, then "=".
        word.range(of: "^[A-Za-z_][A-Za-z0-9_]*=", options: .regularExpression) != nil
    }

    /// Whether the user ended or paused the command, which they know.
    /// - Parameter code: The code it ended with: 128 and the number of a signal.
    static func wasInterrupted(_ code: Int) -> Bool {
        // ⌃C, and ⌃Z, which has the number 18 here.
        code == 128 + Int(SIGINT) || code == 128 + Int(SIGTSTP)
    }
}
