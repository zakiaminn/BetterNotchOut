// Foundation provides Duration.
import Foundation
// OSLog provides Logger.
import OSLog
// Observation provides the @Observable macro.
import Observation

/// Starts a piece of async work for a model. Features pass their ledger's `task`, so the work is
/// cancelled when they stop; Settings passes a plain task.
typealias TaskStarter = @MainActor (@escaping @MainActor () async -> Void) -> Void

/// The user's shortcuts as last listed: loaded the first time they're needed, then kept until
/// the user refreshes (HOME-04).
@MainActor
@Observable
final class ShortcutsLibrary {
    /// The shortcuts from the last successful list.
    private(set) var shortcuts: [ShortcutInfo] = []
    /// Whether a list has succeeded since the last reset.
    private(set) var hasLoaded = false
    /// Whether a list is running.
    private(set) var isLoading = false
    /// Why the last list failed, or nil.
    private(set) var errorMessage: String?

    /// Lists the shortcuts.
    @ObservationIgnored private let runner: any ShortcutsRunning
    /// Starts the list in the background.
    @ObservationIgnored private let startTask: TaskStarter
    /// Bumped by every load and reset, so a stale answer is dropped.
    @ObservationIgnored private var generation = 0

    /// Creates an empty library.
    /// - Parameters:
    ///   - runner: Lists the shortcuts.
    ///   - startTask: Starts background work.
    init(runner: any ShortcutsRunning, startTask: @escaping TaskStarter) {
        // Store the runner.
        self.runner = runner
        // Store the starter.
        self.startTask = startTask
    }

    /// Lists the shortcuts unless they're already loaded or loading.
    /// - Parameter folder: Only this folder, or empty for all.
    func loadIfNeeded(folder: String) {
        // Cached or on its way.
        guard !hasLoaded, !isLoading else { return }
        // List them.
        refresh(folder: folder)
    }

    /// Lists the shortcuts again, keeping the old list on screen until the new one arrives.
    /// - Parameter folder: Only this folder, or empty for all.
    func refresh(folder: String) {
        // One list at a time.
        guard !isLoading else { return }
        // Show the spinner.
        isLoading = true
        // A new generation for this load.
        generation += 1
        // Remember it, to recognize this load's answer.
        let current = generation
        // In the background.
        startTask { [weak self] in
            // Wait for the answer and keep it.
            await self?.load(generation: current, folder: folder)
        }
    }

    /// Lists the shortcuts and stores the result if no newer load or reset happened meanwhile.
    /// - Parameters:
    ///   - current: The generation this load belongs to.
    ///   - folder: Only this folder, or empty for all.
    func load(generation current: Int, folder: String) async {
        // Ask the runner.
        do {
            // The list.
            let list = try await runner.list(folder: folder.isEmpty ? nil : folder)
            // A newer load or a reset won.
            guard current == generation else { return }
            // Keep it.
            shortcuts = list
            // Cached from now on.
            hasLoaded = true
            // No error to show.
            errorMessage = nil
        } catch {
            // A newer load or a reset won.
            guard current == generation else { return }
            // Say why, keeping the old list.
            errorMessage = error.localizedDescription
        }
        // Done loading.
        isLoading = false
    }

    /// Forgets the list, so the next view lists again (the folder changed, or the feature stopped).
    func reset() {
        // Drop answers still on their way.
        generation += 1
        // No shortcuts.
        shortcuts = []
        // Not loaded.
        hasLoaded = false
        // Not loading.
        isLoading = false
        // No error.
        errorMessage = nil
    }
}

/// Where one shortcut run stands, for the brief feedback on its button.
enum ShortcutRunState: Equatable, Sendable {
    /// Started and not finished.
    case running
    /// Finished without an error.
    case succeeded
    /// Finished with an error.
    case failed(String)
}

/// Runs shortcuts on click and remembers how each run went for a moment, so buttons can say
/// "Running…", "Done" or "Failed" (HOME-03, HOME-04).
@MainActor
@Observable
final class ShortcutRuns {
    /// The state of each recent run, by shortcut ID.
    private(set) var states: [String: ShortcutRunState] = [:]

    /// Runs the shortcuts.
    @ObservationIgnored private let runner: any ShortcutsRunning
    /// Starts runs in the background.
    @ObservationIgnored private let startTask: TaskStarter
    /// How long "Done" or "Failed" stays before the button goes back to normal.
    @ObservationIgnored private let feedbackDuration: Duration
    /// Where failures are logged, without the shortcut's name.
    @ObservationIgnored private let logger: Logger?

    /// Creates the tracker.
    /// - Parameters:
    ///   - runner: Runs the shortcuts.
    ///   - startTask: Starts background work.
    ///   - feedbackDuration: How long the result shows.
    ///   - logger: Where failures are logged.
    init(
        runner: any ShortcutsRunning, startTask: @escaping TaskStarter, feedbackDuration: Duration = .seconds(2),
        logger: Logger? = nil
    ) {
        // Store the runner.
        self.runner = runner
        // Store the starter.
        self.startTask = startTask
        // Store the duration.
        self.feedbackDuration = feedbackDuration
        // Store the logger.
        self.logger = logger
    }

    /// The state of a shortcut's latest run, or nil when it isn't running or recently finished.
    /// - Parameter id: The shortcut's ID.
    func state(of id: String) -> ShortcutRunState? {
        // Look it up.
        states[id]
    }

    /// Runs a shortcut in the background unless it's already running; the result shows briefly.
    /// - Parameter shortcut: The shortcut.
    func run(_ shortcut: ShortcutInfo) {
        // A second click while it runs does nothing.
        guard states[shortcut.id] != .running else { return }
        // Show "Running…" at once.
        states[shortcut.id] = .running
        // How long the result stays.
        let feedback = feedbackDuration
        // In the background.
        startTask { [weak self] in
            // Run it and record the result.
            await self?.perform(shortcut)
            // Let the result show for a moment.
            try? await Task.sleep(for: feedback)
            // Stopped meanwhile: the reset already cleared everything.
            guard !Task.isCancelled else { return }
            // Back to normal.
            self?.clearResult(of: shortcut.id)
        }
    }

    /// Runs a shortcut now and records how it went.
    /// - Parameter shortcut: The shortcut.
    func perform(_ shortcut: ShortcutInfo) async {
        // Running.
        states[shortcut.id] = .running
        // Ask the runner.
        do {
            // Wait for it to finish.
            try await runner.run(shortcut)
            // Done.
            states[shortcut.id] = .succeeded
        } catch {
            // Why it failed.
            let message = error.localizedDescription
            // Failed.
            states[shortcut.id] = .failed(message)
            // Logged without the name, which is the user's own text.
            logger?.error("shortcut run failed: \(message, privacy: .private)")
        }
    }

    /// Forgets a finished run's result; a run still going is left alone.
    /// - Parameter id: The shortcut's ID.
    func clearResult(of id: String) {
        // A new run started meanwhile: keep showing it.
        guard states[id] != .running else { return }
        // Back to normal.
        states[id] = nil
    }

    /// Forgets every run (the feature stopped).
    func reset() {
        // Nothing running or recent.
        states = [:]
    }
}
