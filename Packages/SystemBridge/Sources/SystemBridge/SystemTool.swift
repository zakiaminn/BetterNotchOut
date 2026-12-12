// Darwin provides read and kill.
import Darwin
// Foundation runs programs.
import Foundation

/// Runs command-line programs without a shell and without blocking a thread.
public enum SystemTool {
    /// How a program ended.
    public struct Result: Equatable, Sendable {
        /// Its exit status; 0 is fine.
        public let status: Int32
        /// Everything it printed.
        public let output: String

        /// Creates a result.
        /// - Parameters:
        ///   - status: Its exit status.
        ///   - output: Everything it printed.
        public init(status: Int32, output: String) {
            // Kept.
            self.status = status
            // Kept.
            self.output = output
        }
    }

    /// Runs a program to its end.
    /// - Parameters:
    ///   - path: The program.
    ///   - arguments: Its arguments, passed as they are.
    ///   - environment: Its environment, or nil for the app's own.
    ///   - onLine: Receives each line as it's printed, off the main thread.
    /// - Returns: How it ended, or nil when it couldn't be started. Cancelling the task stops it.
    public static func run(
        _ path: String, _ arguments: [String], environment: [String: String]? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) async -> Result? {
        // The program.
        let process = Process()
        // Where it is.
        process.executableURL = URL(fileURLWithPath: path)
        // What it's told.
        process.arguments = arguments
        // Its surroundings.
        if let environment { process.environment = environment }
        // What it prints.
        let pipe = Pipe()
        // Both kinds together, in order.
        process.standardOutput = pipe
        // Errors too.
        process.standardError = pipe
        // Nothing to type.
        process.standardInput = FileHandle.nullDevice
        // Told when it ends; waiting on it from another thread can miss that.
        let (exits, exited) = AsyncStream<Int32>.makeStream()
        // Once.
        process.terminationHandler = { process in
            // How it went.
            exited.yield(process.terminationStatus)
            // Nothing more.
            exited.finish()
        }
        // Missing program.
        do { try process.run() } catch { return nil }
        // Its process ID, for stopping it.
        let identifier = process.processIdentifier
        // Stopped when nobody waits anymore.
        return await withTaskCancellationHandler {
            // Read while it runs, so a long answer never fills the pipe and stalls it.
            let output = await read(pipe.fileHandleForReading, onLine: onLine)
            // Its end.
            let status = await exits.first { _ in true } ?? -1
            // Together.
            return Result(status: status, output: output)
        } onCancel: {
            // Asked politely.
            kill(identifier, SIGTERM)
        }
    }

    /// Reads a pipe to its end on a background thread.
    /// - Parameters:
    ///   - handle: The reading end.
    ///   - onLine: Receives each whole line.
    private static func read(_ handle: FileHandle, onLine: (@Sendable (String) -> Void)?) async -> String {
        // Reading blocks, so it gets a thread of its own.
        await withCheckedContinuation { continuation in
            // In the background.
            DispatchQueue.global(qos: .utility).async {
                // Everything so far.
                var all = Data()
                // The line being built.
                var line = Data()
                // Room for what arrives; the plain call returns as soon as there's something.
                var buffer = [UInt8](repeating: 0, count: 16_384)
                // Until the other end closes.
                while true {
                    // The next piece.
                    let count = Darwin.read(handle.fileDescriptor, &buffer, buffer.count)
                    // Interrupted: once more.
                    if count < 0, errno == EINTR { continue }
                    // The end, or broken.
                    guard count > 0 else { break }
                    // As data.
                    let chunk = Data(buffer.prefix(count))
                    // Kept.
                    all.append(chunk)
                    // Nobody reads along.
                    guard let onLine else { continue }
                    // Added to the line.
                    line.append(chunk)
                    // Each whole line.
                    while let end = line.firstIndex(of: 0x0A) {
                        // Told, without its end.
                        onLine(String(decoding: line[line.startIndex..<end], as: UTF8.self))
                        // Gone.
                        line = Data(line[line.index(after: end)...])
                    }
                }
                // The last line, if it had no end.
                if let onLine, !line.isEmpty { onLine(String(decoding: line, as: UTF8.self)) }
                // Done.
                continuation.resume(returning: String(decoding: all, as: UTF8.self))
            }
        }
    }
}
