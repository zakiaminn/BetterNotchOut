// Foundation provides Process, Pipe and FileManager.
import Foundation

/// Why a command-line tool gave no answer.
enum ToolError: Error, Equatable {
    /// It isn't installed.
    case missing
    /// It ended with this status (or was stopped for taking too long).
    case failed(Int32)
}

/// Runs a command-line tool off the main thread and returns what it printed.
enum ToolRunner {
    /// Holds a process for the timeout's closure.
    private final class Box: @unchecked Sendable {
        /// The process.
        let process = Process()
    }

    /// Runs a tool and waits for it, stopping it after a time limit.
    /// - Parameters:
    ///   - path: The tool's path.
    ///   - arguments: Its arguments (passed as they are, never through a shell).
    ///   - timeout: Seconds before it's stopped.
    static func run(_ path: String, _ arguments: [String], timeout: TimeInterval) async throws -> Data {
        // Wait for the background work.
        try await withCheckedThrowingContinuation { continuation in
            // Off the main thread.
            DispatchQueue.global(qos: .userInitiated).async {
                // The process.
                let box = Box()
                // The tool.
                box.process.executableURL = URL(fileURLWithPath: path)
                // Its arguments.
                box.process.arguments = arguments
                // What it prints.
                let output = Pipe()
                // Captured.
                box.process.standardOutput = output
                // Errors are dropped.
                box.process.standardError = FileHandle.nullDevice
                // Start it.
                do {
                    // Run.
                    try box.process.run()
                } catch {
                    // Couldn't start.
                    continuation.resume(throwing: ToolError.missing)
                    // Done.
                    return
                }
                // The time limit.
                let limit = DispatchWorkItem {
                    // Still going: stop it.
                    if box.process.isRunning { box.process.terminate() }
                }
                // Armed.
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: limit)
                // Read until it closes its output.
                let data = output.fileHandleForReading.readDataToEndOfFile()
                // Wait for it to end.
                box.process.waitUntilExit()
                // Disarm.
                limit.cancel()
                // Success only.
                guard box.process.terminationReason == .exit, box.process.terminationStatus == 0 else {
                    // Failed or stopped.
                    continuation.resume(throwing: ToolError.failed(box.process.terminationStatus))
                    // Done.
                    return
                }
                // Hand it back.
                continuation.resume(returning: data)
            }
        }
    }
}

/// Lists and runs the user's Shortcuts.
protocol ShortcutRunning: Sendable {
    /// The names of the user's Shortcuts.
    func list() async throws -> [String]
    /// Runs one and returns its text output.
    /// - Parameter name: The Shortcut's name.
    func run(_ name: String) async throws -> String
}

/// The user's Shortcuts through the `shortcuts` command.
struct SystemShortcuts: ShortcutRunning {
    /// The command.
    static let tool = "/usr/bin/shortcuts"

    /// The names of the user's Shortcuts.
    func list() async throws -> [String] {
        // One name per line.
        let data = try await ToolRunner.run(Self.tool, ["list"], timeout: 15)
        // Split and trimmed.
        return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init).filter {
            !$0.isEmpty
        }
    }

    /// Runs a Shortcut and reads its text output.
    /// - Parameter name: The Shortcut's name.
    func run(_ name: String) async throws -> String {
        // A file for the output.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("songid-\(UUID().uuidString).txt")
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: file) }
        // Run it (music recognition listens for up to about 15 seconds).
        let printed = try await ToolRunner.run(
            Self.tool, ["run", name, "--output-path", file.path, "--output-type", "public.plain-text"], timeout: 60)
        // The file's text, else what it printed.
        return (try? String(contentsOf: file, encoding: .utf8)) ?? String(decoding: printed, as: UTF8.self)
    }
}

/// Makes Chromaprint fingerprints of audio files.
protocol Fingerprinting: Sendable {
    /// Whether it can run here.
    var isAvailable: Bool { get }
    /// Fingerprints a file.
    /// - Parameter file: A WAV file.
    func fingerprint(_ file: URL) async throws -> (fingerprint: String, duration: Int)
}

/// Chromaprint's `fpcalc` tool, when the user has installed it (macOS doesn't ship one).
struct ChromaprintTool: Fingerprinting {
    /// Where package managers put it.
    static let candidates = ["/opt/homebrew/bin/fpcalc", "/usr/local/bin/fpcalc"]

    /// The installed tool's path.
    var path: String? {
        // The first that runs.
        Self.candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Whether it's installed.
    var isAvailable: Bool {
        // Found.
        path != nil
    }

    /// Fingerprints a file.
    /// - Parameter file: A WAV file.
    func fingerprint(_ file: URL) async throws -> (fingerprint: String, duration: Int) {
        // Installed?
        guard let path else { throw ToolError.missing }
        // JSON out.
        let data = try await ToolRunner.run(path, ["-json", file.path], timeout: 20)
        // Read.
        guard let result = ChromaprintOutput.parse(data) else { throw ToolError.failed(0) }
        // Done.
        return result
    }
}
