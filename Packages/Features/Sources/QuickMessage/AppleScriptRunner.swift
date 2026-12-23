// Foundation provides Process and Pipe.
import Foundation

/// Why a script failed, with AppleScript's error number when it printed one.
package struct AppleScriptError: Error, Equatable, LocalizedError {
    /// AppleScript's error number, like -1743, or nil when none was printed.
    package let code: Int?
    /// What osascript printed.
    package let message: String

    /// The error number macOS gives when the user hasn't allowed Automation for the target app.
    package static let notAuthorized = -1743

    /// Reads osascript's error output, e.g. "0:120: execution error: Not authorized to send Apple
    /// events to Messages. (-1743)".
    /// - Parameter output: What osascript printed on standard error.
    package init(output: String) {
        // Drop the trailing line break.
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        // The number in the last parentheses, if any.
        let number = trimmed.range(of: #"\((-?\d+)\)$"#, options: .regularExpression).flatMap { range in
            // Without the parentheses.
            Int(trimmed[range].dropFirst().dropLast())
        }
        // Store it.
        code = number
        // Store the text.
        message = trimmed
    }

    /// A short, user-facing description.
    package var errorDescription: String? {
        // Known numbers get plain words.
        switch code {
        // Automation not allowed.
        case Self.notAuthorized:
            String(
                localized:
                    "BetterNotchOut isn't allowed to control Messages. Turn it on in System Settings → Privacy & Security → Automation.",
                bundle: .module)
        // Anything else: what AppleScript said.
        default:
            String(localized: "Messages couldn't send it: \(message)", bundle: .module)
        }
    }
}

/// Runs an AppleScript, behind a protocol so tests record the script instead of running it.
package protocol AppleScriptRunning: Sendable {
    /// Runs a script and waits for it to finish.
    /// - Parameter source: The script's text.
    func run(_ source: String) async throws
}

/// Runs scripts with `/usr/bin/osascript` in a child process, so nothing runs on the main thread
/// and a slow target app can't freeze the island. macOS attributes the Apple Events to the app, so
/// its own Automation prompt names BetterNotchOut.
package struct OSAScriptRunner: AppleScriptRunning {
    /// Creates a runner.
    package init() {}

    /// The system's script runner.
    static let executable = URL(fileURLWithPath: "/usr/bin/osascript")

    /// osascript's arguments for a script: one `-e` per line.
    /// - Parameter source: The script's text.
    static func arguments(for source: String) -> [String] {
        // Each line becomes its own "-e" statement, which osascript joins back into one script.
        source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).flatMap { line in
            // The flag, then the line.
            ["-e", String(line)]
        }
    }

    /// Runs the script and throws what osascript reported if it failed.
    /// - Parameter source: The script's text.
    package func run(_ source: String) async throws {
        // The child process.
        let process = Process()
        // osascript.
        process.executableURL = Self.executable
        // The script, line by line.
        process.arguments = Self.arguments(for: source)
        // Errors come back on standard error.
        let errors = Pipe()
        // Collect them.
        process.standardError = errors
        // Nothing is read from standard output.
        process.standardOutput = FileHandle.nullDevice
        // Nothing is typed in.
        process.standardInput = FileHandle.nullDevice
        // Wait for the process without blocking a thread.
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            // Called once, on a background queue, when the process exits.
            process.terminationHandler = { finished in
                // The short error text, if any.
                let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                // Zero means the script ran.
                if finished.terminationStatus == 0 {
                    // Done.
                    continuation.resume()
                } else {
                    // Say why.
                    continuation.resume(throwing: AppleScriptError(output: output))
                }
            }
            // Launch it.
            do {
                // Start.
                try process.run()
            } catch {
                // It never started, so the handler will never run.
                continuation.resume(throwing: error)
            }
        }
    }
}
