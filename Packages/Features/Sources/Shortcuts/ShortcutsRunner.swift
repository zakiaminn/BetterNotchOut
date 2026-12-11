// Foundation provides Process, Pipe and FileHandle.
import Foundation
// os provides OSAllocatedUnfairLock.
import os

/// One of the user's Apple Shortcuts, as `shortcuts list --show-identifiers` names it.
struct ShortcutInfo: Hashable, Sendable, Identifiable, Codable {
    /// The name shown in the Shortcuts app.
    var name: String
    /// The shortcut's UUID, which survives renames; nil when the list didn't include one.
    var identifier: String?

    /// The identifier when there is one, else the name.
    var id: String {
        // UUIDs are stable across renames; names are the fallback.
        identifier ?? name
    }

    /// What `shortcuts run` is given: the identifier when known, so a renamed shortcut still runs.
    var runArgument: String {
        // Same rule as the ID.
        identifier ?? name
    }
}

/// Why listing or running shortcuts failed.
enum ShortcutsError: Error, Equatable, LocalizedError {
    /// The `shortcuts` command isn't on this Mac.
    case notInstalled
    /// The command couldn't be started.
    case launchFailed(String)
    /// The command ran but reported a failure.
    case failed(status: Int32, message: String)
    /// The command took longer than allowed and was stopped.
    case timedOut

    /// A short, user-facing description.
    var errorDescription: String? {
        // One line per case.
        switch self {
        // macOS 12 and later ship it, so this only happens on a damaged system.
        case .notInstalled:
            String(localized: "The shortcuts command isn't available on this Mac.", bundle: .module)
        // Process.run threw.
        case .launchFailed(let detail):
            String(localized: "Shortcuts couldn't start: \(detail)", bundle: .module)
        // A non-zero exit, with what the command printed when it said anything.
        case .failed(let status, let message):
            message.isEmpty
                ? String(localized: "Shortcuts stopped with error \(Int(status)).", bundle: .module) : message
        // The watchdog stopped it.
        case .timedOut:
            String(localized: "Shortcuts took too long and was stopped.", bundle: .module)
        }
    }
}

/// Lists and runs the user's shortcuts. The app uses `SystemShortcutsRunner`; tests use a fake
/// that records calls and never touches the user's real shortcuts.
protocol ShortcutsRunning: Sendable {
    /// The user's shortcuts, in the order the Shortcuts app keeps them.
    /// - Parameter folder: Only this folder's shortcuts, or nil for all of them.
    func list(folder: String?) async throws -> [ShortcutInfo]

    /// Runs a shortcut and waits for it to finish.
    /// - Parameter shortcut: The shortcut to run.
    func run(_ shortcut: ShortcutInfo) async throws
}

/// What a finished command left behind.
struct CommandOutput: Sendable, Equatable {
    /// The exit status; 0 is success.
    var status: Int32
    /// Everything it wrote to standard output.
    var output: Data
    /// Everything it wrote to standard error.
    var errors: Data

    /// Standard error as trimmed text, for error messages.
    var errorText: String {
        // Decode leniently and drop the trailing newline.
        String(decoding: errors, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Runs `/usr/bin/shortcuts` off the main thread, with a time limit on every call.
///
/// An actor, so the processes it starts are only touched from one place; waiting for a process
/// suspends rather than blocks, so a long-running shortcut doesn't hold up a list request.
actor SystemShortcutsRunner: ShortcutsRunning {
    /// The one runner the app shares between the Shortcuts tab, Home controls and Settings.
    static let shared = SystemShortcutsRunner()

    /// The most output kept from one command, so a runaway command can't fill memory.
    static let outputLimit = 4 * 1024 * 1024
    /// How long listing may take.
    static let listTimeout = Duration.seconds(20)
    /// How long a shortcut may run before it's stopped.
    static let runTimeout = Duration.seconds(90)

    /// The command to run; `/usr/bin/shortcuts` except in tests of the process plumbing.
    private let executable: URL
    /// Processes still running, by call, so the watchdog and cancellation can stop them.
    private var running: [UUID: Process] = [:]
    /// Calls the watchdog stopped, so they report a timeout rather than a failure.
    private var expired: Set<UUID> = []

    /// Creates a runner.
    /// - Parameter executable: The command; the system's `shortcuts` by default.
    init(executable: URL = URL(fileURLWithPath: "/usr/bin/shortcuts")) {
        // Remember the command.
        self.executable = executable
    }

    /// Lists the user's shortcuts with their identifiers.
    /// - Parameter folder: Only this folder's shortcuts, or nil for all of them.
    func list(folder: String?) async throws -> [ShortcutInfo] {
        // Identifiers let runs survive renames.
        var arguments = ["list", "--show-identifiers"]
        // Narrow to one folder when asked.
        if let folder, !folder.isEmpty {
            // The CLI takes a folder name or identifier.
            arguments += ["--folder-name", folder]
        }
        // Run it.
        let result = try await execute(arguments, timeout: Self.listTimeout)
        // A non-zero exit is a failure, with whatever it printed.
        guard result.status == 0 else { throw ShortcutsError.failed(status: result.status, message: result.errorText) }
        // One shortcut per line.
        return ShortcutsListParser.parse(String(decoding: result.output, as: UTF8.self))
    }

    /// Runs one shortcut and waits until it finishes.
    /// - Parameter shortcut: The shortcut to run.
    func run(_ shortcut: ShortcutInfo) async throws {
        // By identifier when known.
        let result = try await execute(["run", shortcut.runArgument], timeout: Self.runTimeout)
        // A non-zero exit is a failure, with whatever it printed.
        guard result.status == 0 else { throw ShortcutsError.failed(status: result.status, message: result.errorText) }
    }

    /// Starts the command with some arguments and waits for it, stopping it after `timeout` or
    /// when the calling task is cancelled.
    /// - Parameters:
    ///   - arguments: The command's arguments.
    ///   - timeout: The longest it may run.
    func execute(_ arguments: [String], timeout: Duration) async throws -> CommandOutput {
        // The caller already gave up: don't start anything.
        try Task.checkCancellation()
        // A missing command is reported clearly instead of as a launch error.
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw ShortcutsError.notInstalled }
        // The process.
        let process = Process()
        // The command.
        process.executableURL = executable
        // Its arguments.
        process.arguments = arguments
        // It never reads input.
        process.standardInput = FileHandle.nullDevice
        // Collects standard output.
        let outputPipe = Pipe()
        // Collects standard error.
        let errorPipe = Pipe()
        // Attach standard output.
        process.standardOutput = outputPipe
        // Attach standard error.
        process.standardError = errorPipe
        // Delivers the exit status once the process ends.
        let (exits, exitContinuation) = AsyncStream<Int32>.makeStream(bufferingPolicy: .bufferingNewest(1))
        // Called on a background thread when the process ends.
        process.terminationHandler = { finished in
            // Hand the status over.
            exitContinuation.yield(finished.terminationStatus)
            // Nothing else will come.
            exitContinuation.finish()
        }
        // Start it; a launch error is reported in our own terms.
        do {
            // Launch.
            try process.run()
        } catch {
            // Say why.
            throw ShortcutsError.launchFailed(error.localizedDescription)
        }
        // This call's key.
        let id = UUID()
        // Keep it reachable for the watchdog and cancellation.
        running[id] = process
        // Collect standard output while it runs, so a full pipe never stalls it.
        let output = PipeCollector(outputPipe.fileHandleForReading, limit: Self.outputLimit)
        // The same for standard error.
        let errors = PipeCollector(errorPipe.fileHandleForReading, limit: Self.outputLimit)
        // Stops the process when it runs too long.
        let watchdog = Task { [weak self] in
            // Wait out the limit; cancellation means it finished in time.
            try? await Task.sleep(for: timeout)
            // Finished in time.
            guard !Task.isCancelled else { return }
            // Too long: stop it.
            await self?.expire(id)
        }
        // Wait for the exit, stopping the process if the caller is cancelled meanwhile.
        let status = await withTaskCancellationHandler {
            // The first and only status.
            for await status in exits {
                // Done.
                return status
            }
            // No status: the wait was cancelled, which ends the stream early; treat it as a failure.
            return -1
        } onCancel: {
            // Hop onto the actor to stop it.
            Task { [weak self] in await self?.terminate(id) }
        }
        // A cancelled wait ends at once, so the handler's hop may arrive after the process is forgotten: stop it here.
        if Task.isCancelled { terminate(id) }
        // It finished; the watchdog can stand down.
        watchdog.cancel()
        // Forget the process.
        running[id] = nil
        // Whether the watchdog stopped it.
        let timedOut = expired.remove(id) != nil
        // What it printed.
        let result = CommandOutput(status: status, output: await output.collected(), errors: await errors.collected())
        // Stopped by the watchdog.
        if timedOut { throw ShortcutsError.timedOut }
        // Stopped because the caller gave up.
        try Task.checkCancellation()
        // Hand it back.
        return result
    }

    /// Marks a call as timed out and stops its process.
    /// - Parameter id: The call.
    private func expire(_ id: UUID) {
        // Only calls still running can time out.
        guard running[id] != nil else { return }
        // Remember why it stopped.
        expired.insert(id)
        // Stop it.
        terminate(id)
    }

    /// Stops a call's process if it's still running.
    /// - Parameter id: The call.
    private func terminate(_ id: UUID) {
        // Only a running process can be stopped.
        guard let process = running[id], process.isRunning else { return }
        // SIGTERM; the termination handler reports the exit as usual.
        process.terminate()
    }
}

/// Collects everything written to a pipe until its writer closes it. Reading happens on a
/// background dispatch queue, so a long-running command never ties up a Swift concurrency thread
/// (which would starve the watchdog that stops it).
final class PipeCollector: Sendable {
    /// What has arrived so far, whether the pipe has closed, and who waits for the end.
    private struct State: Sendable {
        /// The bytes read, at most `limit` of them.
        var data = Data()
        /// Whether the writer closed the pipe.
        var isFinished = false
        /// The caller waiting in `collected()`, if any.
        var waiter: CheckedContinuation<Data, Never>?
    }

    /// The state, shared with the read handler's queue.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Starts collecting from a pipe's read end.
    /// - Parameters:
    ///   - handle: The read end.
    ///   - limit: The most bytes kept; later bytes are read and dropped so the writer never stalls.
    init(_ handle: FileHandle, limit: Int) {
        // Called on a background queue whenever bytes arrive, and once with none at the end.
        handle.readabilityHandler = { [state] handle in
            // What's waiting in the pipe.
            let chunk = handle.availableData
            // Bytes: keep them, up to the limit.
            guard chunk.isEmpty else {
                // One writer at a time.
                state.withLock { state in
                    // Only the part that still fits.
                    state.data.append(chunk.prefix(max(limit - state.data.count, 0)))
                }
                // Wait for more.
                return
            }
            // The end: stop watching the pipe.
            handle.readabilityHandler = nil
            // Mark it finished and take the waiter, if one is waiting.
            let (waiter, data) = state.withLock { state in
                // Finished.
                state.isFinished = true
                // The waiter, handed over once.
                defer { state.waiter = nil }
                // Both, for resuming outside the lock.
                return (state.waiter, state.data)
            }
            // Wake the waiter.
            waiter?.resume(returning: data)
        }
    }

    /// Everything the pipe carried, once its writer has closed it.
    func collected() async -> Data {
        // Suspend until the end, unless it has already come.
        await withCheckedContinuation { continuation in
            // Either the data now, or nil after registering as the waiter.
            let ready: Data? = state.withLock { state in
                // Already finished: the data, now.
                if state.isFinished { return state.data }
                // Otherwise wait to be woken.
                state.waiter = continuation
                // Nothing yet.
                return nil
            }
            // Finished before we asked: resume at once.
            if let ready { continuation.resume(returning: ready) }
        }
    }
}

/// Reads the output of `shortcuts list`, with or without `--show-identifiers`.
enum ShortcutsListParser {
    /// The shortcuts in the output, in order, skipping blank lines and repeats.
    /// - Parameter output: The command's standard output.
    static func parse(_ output: String) -> [ShortcutInfo] {
        // A name followed by " (UUID)", as `--show-identifiers` prints it.
        let identifierSuffix = /^(.+) \(([0-9A-Fa-f-]{36})\)$/
        // The result, in the CLI's order.
        var shortcuts: [ShortcutInfo] = []
        // IDs already added.
        var seen: Set<String> = []
        // One shortcut per line.
        for rawLine in output.split(whereSeparator: \.isNewline) {
            // Trailing spaces and carriage returns aren't part of the name.
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            // Skip blank lines.
            guard !line.isEmpty else { continue }
            // "Name (UUID)" splits into both; anything else is just a name.
            let shortcut =
                if let match = line.wholeMatch(of: identifierSuffix) {
                    // The name and its identifier.
                    ShortcutInfo(name: String(match.1), identifier: String(match.2).uppercased())
                } else {
                    // A name without an identifier.
                    ShortcutInfo(name: line, identifier: nil)
                }
            // Each shortcut once.
            guard seen.insert(shortcut.id).inserted else { continue }
            // Keep it.
            shortcuts.append(shortcut)
        }
        // Done.
        return shortcuts
    }
}

/// Matches shortcuts against what the user typed in the search field.
enum ShortcutsSearch {
    /// The shortcuts whose names contain every word of the query, ignoring case and accents.
    /// - Parameters:
    ///   - shortcuts: All shortcuts.
    ///   - query: What the user typed.
    static func filter(_ shortcuts: [ShortcutInfo], query: String) -> [ShortcutInfo] {
        // The words to look for, folded the same way as the names.
        let terms = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        // An empty query matches everything.
        guard !terms.isEmpty else { return shortcuts }
        // Every word must appear in the name.
        return shortcuts.filter { shortcut in
            // The folded name.
            let name = fold(shortcut.name)
            // All words present.
            return terms.allSatisfy { name.contains($0) }
        }
    }

    /// Lowercases and strips accents, so "Cafe" finds "Café".
    /// - Parameter text: Any text.
    static func fold(_ text: String) -> String {
        // Case- and accent-insensitive form.
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
