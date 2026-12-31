// Foundation provides URL.
import Foundation
// NotchKit provides the Feature protocol, the context and Home cards.
import NotchKit
// SwiftUI provides the card's view.
import SwiftUI

/// An Obsidian card for Home (HOME-05): pick a vault and a note in Settings, and the note's
/// `- [ ]` and `- [x]` lines become checkboxes you can tick from the island. Ticking rewrites that
/// one character of that one line, after checking the line hasn't changed, and saves atomically.
///
/// Off by default. The note is read and watched only while the card is on screen, and watching is
/// event-driven (`ObsidianNoteWatcher`), so the card costs nothing while Home is closed or the note
/// doesn't change.
@MainActor
final class ObsidianFeature: Feature {
    /// Stable key; also names its on/off setting `feature.obsidian.enabled`.
    static let id: FeatureID = "obsidian"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Obsidian", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A Home card with the checkboxes from one of your Obsidian notes.", bundle: .texts)
    }

    /// The card's ID.
    static let cardID = "obsidian.note"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the card shows.
    let model = ObsidianModel()
    /// Reads and writes the note off the main actor.
    private let store = ObsidianFileStore()
    /// How many copies of the card are on screen (one per display showing Home).
    private var visibleCards = 0
    /// The ledger token that stops the watcher.
    private var watcherToken: ResourceLedger.Token?
    /// Whether a read is running.
    private var isReading = false
    /// Whether another change arrived during the read, so it must read again.
    private var needsAnotherRead = false
    /// Bumped whenever the note changes or the feature stops, so late results about the old
    /// note are dropped.
    private var generation = 0

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Offers the card and follows the vault and note settings. Touches no files: the note is read
    /// when the card appears.
    func start() async throws {
        // Not chosen, or chosen and waiting for the card to show.
        resetModel()
        // The card, removed automatically on stop.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Obsidian", bundle: .texts), systemImage: "checklist",
                order: 70, defaultSpan: .large, minimumSpan: .small, maximumSpan: HomeCardSpan(columns: 4, rows: 3)
            ) { [weak self, model] span in
                // The checklist.
                ObsidianCardView(
                    model: model, span: span,
                    onAppear: {
                        // One more copy on screen.
                        self?.cardAppeared()
                    },
                    onDisappear: {
                        // One fewer.
                        self?.cardDisappeared()
                    },
                    onToggle: { task in
                        // Write the tick.
                        self?.toggle(task)
                    })
            })
        // A new vault starts over.
        context.onSettingChange(ObsidianSettings.vaultPath) { [weak self] _ in
            // Follow it.
            self?.configurationChanged()
        }
        // So does a new note.
        context.onSettingChange(ObsidianSettings.notePath) { [weak self] _ in
            // Follow it.
            self?.configurationChanged()
        }
    }

    /// Removes the card and stops watching.
    func stop() async {
        // The card, the settings subscriptions, the watcher and any read or write.
        context.resources.releaseAll()
        // The watcher went with the rest.
        watcherToken = nil
        // No card on screen.
        visibleCards = 0
        // No read running.
        isReading = false
        // Nothing queued.
        needsAnotherRead = false
        // Results still on their way are about a stopped feature.
        generation &+= 1
        // Nothing shown.
        model.reset(configured: false, name: "")
    }

    // MARK: Card visibility

    /// A copy of the card came on screen; the first one starts reading and watching.
    func cardAppeared() {
        // Count it.
        visibleCards += 1
        // Only the first copy starts anything.
        guard visibleCards == 1 else { return }
        // Watch and read.
        activate()
    }

    /// A copy of the card left the screen; the last one stops watching.
    func cardDisappeared() {
        // Count it, never below zero.
        visibleCards = max(0, visibleCards - 1)
        // Others still show it.
        guard visibleCards == 0 else { return }
        // Stop watching.
        stopWatching()
    }

    /// Whether the note is being watched (for tests).
    var isWatching: Bool {
        // The token exists while the watcher runs.
        watcherToken != nil
    }

    // MARK: Reading and watching

    /// The note's file, or why there isn't one.
    private func noteURL() throws(ObsidianError) -> URL {
        // From the settings.
        try ObsidianPaths.noteURL(
            vaultPath: context.settings[ObsidianSettings.vaultPath],
            notePath: context.settings[ObsidianSettings.notePath])
    }

    /// Shows the setup state for the current settings.
    private func resetModel() {
        // The chosen note, if any.
        let notePath = context.settings[ObsidianSettings.notePath]
        // Configured when both are chosen.
        let configured = !notePath.isEmpty && !context.settings[ObsidianSettings.vaultPath].isEmpty
        // Show it.
        model.reset(configured: configured, name: ObsidianPaths.displayName(notePath))
    }

    /// The vault or note changed: forget the old note, and read the new one if the card shows.
    private func configurationChanged() {
        // Results still on their way are about the old note.
        generation &+= 1
        // A read of the old note no longer counts as running.
        isReading = false
        // Nor does a read queued for it.
        needsAnotherRead = false
        // The old note isn't watched any more.
        stopWatching()
        // Nothing shown from it.
        resetModel()
        // Only while on screen.
        guard visibleCards > 0 else { return }
        // Watch and read the new one.
        activate()
    }

    /// Starts watching the note and reads it.
    private func activate() {
        // Watch first, so a change during the read isn't missed.
        startWatching()
        // Read.
        reload()
    }

    /// Starts the event-driven watcher, owned by the ledger.
    private func startWatching() {
        // Already watching.
        guard watcherToken == nil else { return }
        // Only a valid note can be watched; `reload` shows why not.
        guard let url = try? noteURL() else { return }
        // Each change reads the note again.
        let watcher = ObsidianNoteWatcher(url: url) { [weak self] in
            // Read it.
            self?.reload()
        }
        // Open the sources.
        watcher.start()
        // Cancelling is the release, on stop or when the card goes away.
        watcherToken = context.resources.track(.observer) {
            // Close the sources.
            watcher.cancel()
        }
    }

    /// Stops the watcher.
    private func stopWatching() {
        // Release it through the ledger.
        if let watcherToken { context.resources.release(watcherToken) }
        // Forget the token.
        watcherToken = nil
    }

    /// Reads the note and shows it; changes during a read cause one more read afterwards.
    func reload() {
        // A read is running: do one more when it ends.
        guard !isReading else {
            // Remember.
            needsAnotherRead = true
            // Done for now.
            return
        }
        // The note's file.
        let url: URL
        // Check the settings.
        do {
            // Inside the vault and a Markdown file.
            url = try noteURL()
        } catch {
            // Show why not.
            model.show(error)
            // Nothing to read.
            return
        }
        // Reading.
        isReading = true
        // Which note this read is about.
        let generation = generation
        // Off the main actor, owned by the ledger.
        context.resources.task { [weak self, store] in
            // The note or the reason.
            let result: Result<Data, ObsidianError>
            // Read it; only the store's own errors can come out.
            do throws(ObsidianError) {
                // The bytes.
                result = .success(try await store.read(url))
            } catch {
                // Why not.
                result = .failure(error)
            }
            // Stopped meanwhile: show nothing.
            guard !Task.isCancelled else { return }
            // Show it, unless the note changed meanwhile.
            self?.finishReading(result, generation: generation)
        }
    }

    /// Shows a finished read and starts the queued one, if any.
    /// - Parameters:
    ///   - result: The note or why it couldn't be read.
    ///   - generation: Which note the read was about.
    private func finishReading(_ result: Result<Data, ObsidianError>, generation: Int) {
        // A read of a note that's no longer chosen.
        guard generation == self.generation else { return }
        // Not reading any more.
        isReading = false
        // Show it.
        switch result {
        // The note.
        case .success(let data): model.show(data)
        // The reason.
        case .failure(let error): model.show(error)
        }
        // Something changed during the read.
        if needsAnotherRead {
            // Only once.
            needsAnotherRead = false
            // Read again.
            reload()
        }
    }

    // MARK: Ticking

    /// Ticks or unticks a task in the note.
    /// - Parameter task: The task as the card shows it.
    func toggle(_ task: ObsidianTask) {
        // Not twice at once.
        guard !model.pendingLines.contains(task.line) else { return }
        // The note's file.
        guard let url = try? noteURL() else { return }
        // Busy.
        model.beginWriting(task.line)
        // Which note this tick is about.
        let generation = generation
        // Off the main actor, owned by the ledger.
        context.resources.task { [weak self, store] in
            // Write it; only the store's own errors can come out.
            do throws(ObsidianError) {
                // Re-read, check, flip, save.
                let data = try await store.toggle(task, in: url)
                // Stopped or switched notes meanwhile: the note is saved, but there's nothing to show.
                guard !Task.isCancelled, generation == self?.generation else { return }
                // Done.
                self?.model.endWriting(task.line, error: nil)
                // Show the new contents right away; the watcher's read will agree.
                self?.model.show(data)
            } catch {
                // Stopped or switched notes meanwhile: nothing to show.
                guard !Task.isCancelled, generation == self?.generation else { return }
                // Say why.
                self?.model.endWriting(task.line, error: error)
                // Show the note as it really is now.
                self?.reload()
            }
        }
    }
}
