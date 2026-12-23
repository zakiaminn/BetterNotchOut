// Foundation provides files.
import Foundation
// NotchKit changes other programs' files safely.
import NotchKit

/// Our lines in the user's `.zshrc`: they load a small script of ours, if it's there.
struct ShellBlock: Sendable {
    /// The script.
    let script: URL

    /// The first line, by which the block is found again.
    static let begin = "# >>> BetterNotchOut: long commands >>>"
    /// The last line.
    static let end = "# <<< BetterNotchOut: long commands <<<"

    /// The whole block.
    var text: String {
        // In double quotes, with what means something there made harmless.
        let path = script.path.reduce(into: "") { result, character in
            // With a backslash in front.
            if "\\\"$`".contains(character) { result.append("\\") }
            // The character.
            result.append(character)
        }
        // Does nothing once the script is gone.
        return """
            \(Self.begin)
            # Shows commands that take long in the island. Turning that off in Settings removes these lines.
            [[ ! -r "\(path)" ]] || source "\(path)"
            \(Self.end)

            """
    }

    /// Adds the block at the end, in place of an older one.
    /// - Parameter content: The file; nil if there's none.
    func adding(to content: Data?) throws -> Data {
        // Without an older one.
        var data =
            try Self.range(in: content ?? Data()).map { range in
                // The rest.
                (content ?? Data()).replacingSubrange(range)
            } ?? content ?? Data()
        // The last line has to end first.
        if let last = data.last, last != UInt8(ascii: "\n") { data.append(UInt8(ascii: "\n")) }
        // Ours.
        data.append(Data(text.utf8))
        // Together.
        return data
    }

    /// Takes the block out.
    /// - Parameters:
    ///   - content: The file.
    ///   - original: What it held before we first changed it.
    /// - Returns: Nil if nothing is left of a file that we made.
    func removing(from content: Data, original: Data?) throws -> Data? {
        // Ours, if it's there.
        guard var range = try Self.range(in: content) else { return content }
        // The end of the line before, if that's ours as well.
        if let last = original?.last, last != UInt8(ascii: "\n"), range.upperBound == content.count,
            range.lowerBound > 0
        {
            // As it was.
            range = (range.lowerBound - 1)..<range.upperBound
        }
        // The rest.
        let rest = content.replacingSubrange(range)
        // Nothing but ours was in it.
        return rest.isEmpty && original == nil ? nil : rest
    }

    /// Whether the block is in a file.
    /// - Parameter content: The file.
    func isIn(_ content: Data) -> Bool {
        // Word for word.
        content.range(of: Data(text.utf8)) != nil
    }

    /// Where the block is.
    /// - Parameter content: The file.
    /// - Returns: From the start of its first line to the end of its last one.
    private static func range(in content: Data) throws -> Range<Int>? {
        // Counted from zero.
        let content = Data(content)
        // Its first line.
        guard let first = content.range(of: Data(begin.utf8)) else { return nil }
        // Its last one; half a block isn't ours to repair.
        guard let last = content.range(of: Data(end.utf8), in: first.upperBound..<content.count),
            first.lowerBound == 0 || content[first.lowerBound - 1] == UInt8(ascii: "\n")
        else { throw ConfigFileEditor.Problem.malformed }
        // With the end of that line.
        let isLineEnded = last.upperBound < content.count && content[last.upperBound] == UInt8(ascii: "\n")
        // All of it.
        return first.lowerBound..<(last.upperBound + (isLineEnded ? 1 : 0))
    }
}

extension Data {
    /// The data without a part of it.
    /// - Parameter range: The part, counted from zero.
    fileprivate func replacingSubrange(_ range: Range<Int>) -> Data {
        // A copy.
        var copy = Data(self)
        // Without it.
        copy.removeSubrange(range)
        // The rest.
        return copy
    }
}

/// Installs the script and the lines that load it.
struct ShellInstaller: Sendable {
    /// The user's home folder.
    let home: URL
    /// Our folder: the script, the socket and the backup.
    let folder: URL

    /// The script.
    var script: URL {
        // Loaded by every new shell.
        folder.appendingPathComponent("hook.zsh")
    }

    /// The socket the script talks to. The script looks for it in its own folder.
    var socket: URL {
        // A short name: macOS allows 103 characters for all of it.
        folder.appendingPathComponent("sock")
    }

    /// The file our lines go in.
    var editor: ConfigFileEditor {
        // With the backup in our folder.
        ConfigFileEditor(file: home.appendingPathComponent(".zshrc"), folder: folder)
    }

    /// Our lines.
    private var block: ShellBlock {
        // For this script.
        ShellBlock(script: script)
    }

    /// Whether our lines are in the file now.
    var isInstalled: Bool {
        // As the shell reads them.
        (try? Data(contentsOf: editor.file)).map(block.isIn) ?? false
    }

    /// Writes the script and adds our lines.
    func install() throws {
        // Only the user can look into it.
        try ConfigFileEditor.makePrivateFolder(folder)
        // The script first.
        try ConfigFileEditor.writePrivately(Data(Self.text.utf8), to: script)
        // Then what loads it.
        try editor.install(block.adding(to:), undo: block.removing(from:original:))
    }

    /// Takes our lines out and deletes the script.
    func uninstall() throws {
        // Shells that run already find neither script nor socket.
        try? FileManager.default.removeItem(at: script)
        // Gone with the server, usually.
        try? FileManager.default.removeItem(at: socket)
        // The file as it was.
        try editor.uninstall(undo: block.removing(from:original:))
    }

    /// The script: tells the app when a command begins and when it has ended.
    static let text = """
        # Part of BetterNotchOut (Settings > Long Commands). It tells the app when a command begins and ends, so
        # that the island can show the ones that take long. It never changes or delays a command, and it does
        # nothing while the app isn't running.

        # Only for people, once, and only if zsh can talk to a socket.
        if [[ -o interactive ]] && (( ! ${+functions[_bno_send]} )) && zmodload zsh/net/socket 2>/dev/null; then
            # The app listens here while it runs. Links aren't followed: a socket's path may only be so long.
            typeset -g _bno_socket=${${(%):-%x}:a:h}/sock
            # Whether the app knows about the command that runs.
            typeset -gi _bno_told=0

            # Sends one message: the kind, this shell, its app and a number; then up to two more lines.
            _bno_send() {
                # Plain zsh in here, whatever the user's own settings are; and the app may hang up at any time.
                emulate -L zsh
                # Lengths in bytes, not in characters.
                setopt no_multibyte
                # Only in here.
                trap '' PIPE
                # The app isn't running.
                [[ -S $_bno_socket ]] || return 1
                # Kept apart from the user's own.
                local REPLY
                # Nobody listens any more.
                zsocket $_bno_socket 2>/dev/null || return 1
                # The connection.
                local -i connection=$REPLY
                # The first line.
                local message="$1"$'\\t'"$$"$'\\t'"${__CFBundleIdentifier//[^A-Za-z0-9._-]/}"$'\\t'"$2"$'\\n'"$3"
                # The length first, so that the app knows when it has everything.
                print -rn -u $connection -- "BNO1 ${#message}"$'\\n'"$message" 2>/dev/null
                # The app doesn't answer.
                exec {connection}>&-
                # Sent.
                return 0
            }

            # Before a command runs.
            _bno_preexec() {
                # Where, and what the user typed. Very long input is cut.
                _bno_send start 0 "$PWD"$'\\n'"${1:0:2000}" && _bno_told=1
            }

            # Before the next prompt.
            _bno_precmd() {
                # How the command ended; has to be first.
                local -i code=$?
                # The app doesn't wait for this.
                (( _bno_told )) || return 0
                # Once.
                _bno_told=0
                # Told.
                _bno_send end $code ""
            }

            # Along with the user's own.
            autoload -Uz add-zsh-hook
            # Before each command.
            add-zsh-hook preexec _bno_preexec
            # After each command.
            add-zsh-hook precmd _bno_precmd
        fi

        """
}
