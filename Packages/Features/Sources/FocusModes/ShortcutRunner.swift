// Foundation provides Process.
import Foundation

/// Runs the user's Shortcuts (the only public way to switch Focus modes) and lists them.
protocol ShortcutRunning: Sendable {
    /// Runs a shortcut by name; returns whether it finished without an error.
    /// - Parameter name: The shortcut's name.
    func run(_ name: String) async -> Bool
    /// The names of the user's shortcuts.
    func list() async -> [String]
}

/// Uses `/usr/bin/shortcuts`, always off the main thread.
struct ShortcutsCommand: ShortcutRunning {
    /// The command-line tool that ships with macOS.
    static let tool = URL(fileURLWithPath: "/usr/bin/shortcuts")

    /// Runs a shortcut by name.
    /// - Parameter name: The shortcut's name.
    func run(_ name: String) async -> Bool {
        // `shortcuts run <name>`.
        await Self.execute(["run", name]).status == 0
    }

    /// The names of the user's shortcuts.
    func list() async -> [String] {
        // `shortcuts list` prints one name per line.
        let result = await Self.execute(["list"])
        // Only on success.
        guard result.status == 0 else { return [] }
        // One name per non-empty line.
        return result.output.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
    }

    /// Runs the tool on a background thread and waits for it.
    /// - Parameter arguments: Its arguments.
    static func execute(_ arguments: [String]) async -> (status: Int32, output: String) {
        // Off the caller's actor.
        await Task.detached(priority: .userInitiated) {
            // The process.
            let process = Process()
            // The tool.
            process.executableURL = tool
            // Its arguments (passed as-is, never through a shell).
            process.arguments = arguments
            // Collect what it prints.
            let pipe = Pipe()
            // Standard output.
            process.standardOutput = pipe
            // Errors are dropped.
            process.standardError = FileHandle.nullDevice
            // Start it; a missing tool fails.
            do {
                // Launch.
                try process.run()
            } catch {
                // Couldn't run.
                return (-1, "")
            }
            // Read everything it prints (until it exits).
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            // Wait for it to finish.
            process.waitUntilExit()
            // Its status and output.
            return (process.terminationStatus, String(decoding: data, as: UTF8.self))
        }.value
    }
}
