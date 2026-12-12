// Foundation provides the clock.
import Foundation
// Observation provides the @Observable macro.
import Observation

/// What the Homebrew tab shows, and the one job it runs at a time.
@MainActor
@Observable
final class HomebrewModel {
    /// Something being done.
    struct Job: Equatable {
        /// The package it's about, or nil for all of them.
        let packageID: String?
        /// What it does, in words.
        let title: String
        /// The last line Homebrew printed.
        var line = ""
    }

    /// How long typing pauses before a search starts.
    static let typingPause: Duration = .milliseconds(400)
    /// How long Homebrew's lists count as fresh.
    static let listAge: Duration = .seconds(12 * 60 * 60)

    /// What's typed in the search field.
    var query = "" {
        // Search after a pause.
        didSet { if query != oldValue { queryChanged() } }
    }
    /// Everything installed; nil until it was read.
    private(set) var installed: [BrewPackage]?
    /// What the search found; nil while nothing is searched for.
    private(set) var found: [BrewPackage]?
    /// Whether a search is running.
    private(set) var isSearching = false
    /// What's being done.
    private(set) var job: Job?
    /// Why the last job didn't work.
    private(set) var failure: BrewFailure?

    /// Asks Homebrew.
    @ObservationIgnored let client: BrewClient
    /// Tells the feature a job ended: what it did and whether it worked.
    @ObservationIgnored var onJobEnd: (@MainActor (String, Bool) -> Void)?
    /// The running job.
    @ObservationIgnored private var jobTask: Task<Void, Never>?
    /// The running search.
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    /// When Homebrew's lists were last fetched.
    @ObservationIgnored private var listsFetched: ContinuousClock.Instant?

    /// Creates the model.
    /// - Parameter client: Asks Homebrew.
    init(client: BrewClient) {
        // Kept.
        self.client = client
    }

    /// Whether Homebrew is on this Mac.
    var isAvailable: Bool {
        // The client knows.
        client.isInstalled
    }

    /// How many installed packages have a newer version.
    var outdatedCount: Int {
        // Counted.
        (installed ?? []).filter(\.isOutdated).count
    }

    /// Reads what's installed, and fetches newer lists when the last ones are old.
    func load() async {
        // Nothing to ask.
        guard isAvailable else { return }
        // Right away, from what Homebrew knows.
        installed = await client.installed()
        // Fresh enough.
        if let listsFetched, ContinuousClock.now - listsFetched < Self.listAge { return }
        // Not again for a while.
        listsFetched = .now
        // From Homebrew's servers.
        await client.refreshLists()
        // Closed meanwhile: the next opening reads again.
        guard !Task.isCancelled else { return }
        // With the updates.
        installed = await client.installed()
    }

    /// Installs a package.
    /// - Parameter package: The package.
    func install(_ package: BrewPackage) {
        // One job.
        run(String(localized: "Installing \(package.title)", bundle: .module), on: package) { client, onLine in
            // Homebrew does the rest.
            try await client.install(package, onLine: onLine)
        }
    }

    /// Updates a package.
    /// - Parameter package: The package.
    func upgrade(_ package: BrewPackage) {
        // One job.
        run(String(localized: "Updating \(package.title)", bundle: .module), on: package) { client, onLine in
            // Homebrew does the rest.
            try await client.upgrade(package, onLine: onLine)
        }
    }

    /// Updates everything.
    func upgradeAll() {
        // One job.
        run(String(localized: "Updating everything", bundle: .module), on: nil) { client, onLine in
            // Homebrew does the rest.
            try await client.upgradeAll(onLine: onLine)
        }
    }

    /// Removes a package.
    /// - Parameter package: The package.
    func uninstall(_ package: BrewPackage) {
        // One job.
        run(String(localized: "Removing \(package.title)", bundle: .module), on: package) { client, onLine in
            // Homebrew does the rest.
            try await client.uninstall(package, onLine: onLine)
        }
    }

    /// Stops the running job and the search.
    func cancel() {
        // Homebrew is asked to stop.
        jobTask?.cancel()
        // The search too.
        searchTask?.cancel()
    }

    /// Runs a job, unless one is running.
    /// - Parameters:
    ///   - title: What it does.
    ///   - package: The package, or nil for all.
    ///   - work: The job.
    private func run(
        _ title: String, on package: BrewPackage?,
        work: @escaping @Sendable (BrewClient, @escaping @Sendable (String) -> Void) async throws -> Void
    ) {
        // One at a time: Homebrew locks itself.
        guard job == nil else { return }
        // Shown.
        job = Job(packageID: package?.id, title: title)
        // A fresh start.
        failure = nil
        // Each line is shown as it comes.
        let show: @Sendable (String) -> Void = { [weak self] line in
            // On the main actor.
            Task { @MainActor in self?.job?.line = line }
        }
        // In the background.
        jobTask = Task { @MainActor [weak self, client] in
            // Whether it worked.
            var worked = false
            // Try.
            do {
                // Homebrew does it.
                try await work(client, show)
                // It did.
                worked = true
            } catch let reason as BrewFailure {
                // Why not.
                self?.failure = reason
            } catch {
                // Stopped by the user: nothing to say.
                self?.failure = nil
            }
            // Done.
            self?.job = nil
            // What's there now.
            await self?.reload()
            // Told, unless the user stopped it.
            if !Task.isCancelled { self?.onJobEnd?(title, worked) }
        }
    }

    /// Reads what's installed and searches again, after something changed.
    private func reload() async {
        // What's there now.
        installed = await client.installed()
        // The results show what's installed too.
        guard let shown = found else { return }
        // By key.
        let now = Dictionary((installed ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Each result as it is now.
        found = shown.map { package in
            // Installed, or not any more.
            now[package.id]
                ?? BrewPackage(
                    name: package.name, kind: package.kind, title: package.title, summary: package.summary,
                    latest: package.latest)
        }
    }

    /// Searches once typing pauses.
    private func queryChanged() {
        // Not for the old text.
        searchTask?.cancel()
        // Without the spaces around it.
        let text = query.trimmingCharacters(in: .whitespaces)
        // Back to what's installed.
        guard text.count > 1 else {
            // No results.
            (found, isSearching) = (nil, false)
            // Done.
            return
        }
        // Soon.
        isSearching = true
        // In the background.
        searchTask = Task { @MainActor [weak self, client] in
            // More may follow.
            try? await Task.sleep(for: Self.typingPause)
            // It did.
            guard !Task.isCancelled else { return }
            // Ask.
            let packages = await client.search(text)
            // Typed on meanwhile.
            guard !Task.isCancelled else { return }
            // Shown.
            self?.found = packages
            // Done.
            self?.isSearching = false
        }
    }
}
