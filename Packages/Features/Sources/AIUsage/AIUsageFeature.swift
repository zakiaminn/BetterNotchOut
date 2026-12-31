// Foundation provides dates and files.
import Foundation
// NotchKit provides the feature protocol.
import NotchKit
// Observation updates the views.
import Observation

/// The feature's settings.
enum AIUsageSettings {
    /// Shows "Project 1" instead of folder names.
    static let hidesProjects = SettingKey<Bool>("feature.aiUsage.hidesProjects", default: false)
    /// Says when a limit runs low, runs out or starts again.
    static let warns = SettingKey<Bool>("feature.aiUsage.warns", default: true)
    /// From how many percent on a limit is low.
    static let lowPercent = SettingKey<Int>("feature.aiUsage.lowPercent", default: 80)
    /// Shows the tightest limit in the menu bar.
    static let showsInMenuBar = SettingKey<Bool>("feature.aiUsage.menuBar", default: true)
    /// The user's own budget for a day in dollars; 0 for none.
    static let dailyBudget = SettingKey<Double>("feature.aiUsage.dailyBudget", default: 0)
    /// The credit below which the user wants to know.
    static let lowCredit = SettingKey<Double>("feature.aiUsage.lowCredit", default: 5)
    /// The companies with a saved key.
    static let accounts = SettingKey<[String]>("feature.aiUsage.accounts", default: [])
    /// What the lists show.
    static let list = SettingKey<String>("feature.aiUsage.list", default: UsageList.projects.rawValue)
    /// The span of the lists.
    static let period = SettingKey<String>("feature.aiUsage.period", default: UsagePeriod.today.rawValue)

    /// Whether an agent's logs are read.
    /// - Parameter tool: The agent.
    static func reads(_ tool: AgentTool) -> SettingKey<Bool> {
        // One switch each.
        SettingKey<Bool>("feature.aiUsage.reads.\(tool.rawValue)", default: true)
    }

    /// The agents whose logs are read.
    /// - Parameter settings: The settings.
    @MainActor
    static func tools(in settings: SettingsStore) -> Set<AgentTool> {
        // Those that are on.
        Set(AgentTool.allCases.filter { settings[reads($0)] })
    }
}

/// What the tab shows.
@MainActor
@Observable
final class AIUsageModel {
    /// The totals, or nil before the logs were read.
    var summary: UsageSummary?
    /// The agents with logs on this Mac.
    var tools: [AgentTool] = []
    /// Every limit, the tightest first.
    var limits: [UsageLimit] = []
    /// The companies with a saved key.
    var accounts: [UsageProvider] = []
    /// What each company says.
    var reports: [UsageProvider: ProviderReport] = [:]
    /// Why a company couldn't be asked.
    var problems: [UsageProvider: ProviderError] = [:]

    /// Back to nothing.
    func reset() {
        // No totals.
        summary = nil
        // No agents.
        tools = []
        // No limits.
        limits = []
        // No accounts.
        accounts = []
        // No reports.
        reports = [:]
        // No problems.
        problems = [:]
    }
}

/// What coding agents cost, from the logs they keep on this Mac, with warnings before a limit is
/// reached. Off by default.
///
/// The logs are read here and nothing from them leaves the Mac. A file is read again only where it
/// grew, and only after macOS says that it changed. Companies are asked only if the user adds a key.
@MainActor
final class AIUsageFeature: Feature {
    /// Stable key; also names its on/off setting.
    static let id: FeatureID = "aiUsage"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // The tab's name, too.
        String(localized: "AI Usage", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // What it does.
        String(
            localized:
                "What Claude Code, Codex and other coding agents cost today, by project and model, with a warning before a limit is reached.",
            bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "aiUsage.tab"
    /// How long changes are collected while the tab is on screen.
    static let quickDelay: Duration = .seconds(2)
    /// How long changes are collected otherwise: an agent writes to its log all the time.
    static let calmDelay: Duration = .seconds(60)
    /// How many seconds are between two saves while an agent works; switching off and quitting save, too.
    static let savePause: TimeInterval = 900
    /// How old a company's answer may be when the tab comes on screen, in seconds.
    static let reportAge: TimeInterval = 300
    /// How often companies are asked in the background, in seconds, so that a warning can come in time.
    static let reportInterval: TimeInterval = 1800

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The user's home folder.
    private let home: URL
    /// Adds up the logs.
    private let index: UsageIndex
    /// Asks companies.
    private let client: ProviderClient
    /// Where the keys are.
    private let secrets: any SecretStore
    /// Remembers which warnings were given.
    private let watchFile: FeatureDataFile<LimitWatch>
    /// The current time (fixed in tests).
    private let now: @Sendable () -> Date
    /// Decides when a day starts.
    private let calendar: Calendar
    /// What the tab shows.
    let model = AIUsageModel()

    /// What the logs add up to.
    private var snapshot = UsageIndex.Snapshot()
    /// Notices limits.
    private var watch = LimitWatch()
    /// The menu bar item.
    private var menuBar: LimitMenuBarItem?
    /// Watches the logs' folders.
    private var watcher: (watcher: FolderWatcher, token: ResourceLedger.Token)?
    /// The files that changed since the last look.
    private var changed: Set<String> = []
    /// Ends the wait after a change.
    private let changeAlarm = DeadlineAlarm()
    /// Rings when a limit starts again.
    private let resetAlarm = DeadlineAlarm()
    /// Reading right now.
    private var reading: ResourceLedger.Token?
    /// Asking companies right now.
    private var asking: ResourceLedger.Token?
    /// Whether something has to be read once this reading is done.
    private var readsAgain = false
    /// When companies were asked last.
    private var lastAsked: Date?
    /// How many tabs are on screen, one per display.
    private var visibleTabs = 0

    /// Stores the context, the real network and the Keychain.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real ones.
        self.init(
            context: context, home: UserHome.directory, fetcher: URLSessionFetcher(), secrets: KeychainStore(),
            folder: FeatureDataFile<LimitWatch>.defaultDirectory)
    }

    /// Stores the services; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - home: The user's home folder.
    ///   - fetcher: Sends requests (fixtures in tests).
    ///   - secrets: Where the keys are (in memory in tests).
    ///   - folder: Where the totals are saved.
    ///   - now: The current time.
    ///   - calendar: Decides when a day starts.
    init(
        context: FeatureContext, home: URL, fetcher: any HTTPFetching, secrets: any SecretStore, folder: URL,
        now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current
    ) {
        // Kept.
        self.context = context
        // Kept.
        self.home = home
        // Kept.
        self.secrets = secrets
        // Kept.
        self.now = now
        // Kept.
        self.calendar = calendar
        // Asks with the same clock.
        client = ProviderClient(fetcher: fetcher, now: now)
        // The totals.
        index = UsageIndex(
            home: home, file: FeatureDataFile(feature: Self.id, name: "usage.json", directory: folder), now: now)
        // The warnings.
        watchFile = FeatureDataFile(feature: Self.id, name: "warnings.json", directory: folder)
    }

    /// Adds the tab and starts reading.
    func start() async throws {
        // Fresh.
        model.reset()
        // What was said before.
        watch = watchFile.load() ?? LimitWatch()
        // The accounts.
        model.accounts = UsageProvider.accounts(in: context.settings[AIUsageSettings.accounts])
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: Self.displayName, systemImage: "chart.bar.xaxis", order: 90, preferredHeight: 220
            ) { [weak self, model, settings = context.settings] in
                // Its view.
                AIUsageTab(model: model, settings: settings) { self?.tabVisibilityChanged($0) }
            })
        // The menu bar item.
        menuBar = LimitMenuBarItem(model: model) { [weak self] in
            // Opens the tab.
            self?.context.openTab(Self.tabID)
        }
        // Everything that depends on settings.
        followSettings()
        // At midnight everything starts from zero.
        context.resources.observe(.NSCalendarDayChanged) { [weak self] in self?.summarize() }
        // Watches the logs.
        watchFolders()
        // Reads them.
        read(nil)
        // Asks companies now and then.
        context.resources.repeating(every: Self.reportInterval, leeway: 0.2) { [weak self] in
            // Only for the warnings and the menu bar.
            self?.askCompanies(ifOlderThan: Self.reportInterval / 2)
        }
        // And once now.
        askCompanies(ifOlderThan: 0)
    }

    /// Removes the tab and stops reading.
    func stop() async {
        // Everything registered.
        context.resources.releaseAll()
        // Gone from the menu bar.
        menuBar?.remove()
        // Forgotten.
        menuBar = nil
        // No waiting.
        changeAlarm.cancel()
        // None here either.
        resetAlarm.cancel()
        // Released above.
        (watcher, reading, asking) = (nil, nil, nil)
        // Nothing pending.
        (changed, readsAgain, visibleTabs, lastAsked) = ([], false, 0, nil)
        // Nothing known.
        snapshot = UsageIndex.Snapshot()
        // What's known is kept for next time.
        await index.save()
        // Nothing shown.
        model.reset()
    }

    // MARK: Logs

    /// Follows the settings that change what's read or shown.
    private func followSettings() {
        // Each agent's switch.
        for tool in AgentTool.allCases {
            // Other folders, other totals.
            context.onSettingChange(AIUsageSettings.reads(tool)) { [weak self] _ in
                // Watched anew.
                self?.watchFolders()
                // Read anew.
                self?.read(nil)
            }
        }
        // The span of the lists.
        context.onSettingChange(AIUsageSettings.period) { [weak self] _ in self?.summarize() }
        // The budget.
        context.onSettingChange(AIUsageSettings.dailyBudget) { [weak self] _ in self?.updateLimits() }
        // When a limit is low.
        context.onSettingChange(AIUsageSettings.lowPercent) { [weak self] _ in self?.updateLimits() }
        // When credit is low.
        context.onSettingChange(AIUsageSettings.lowCredit) { [weak self] _ in self?.updateLimits() }
        // The menu bar.
        context.onSettingChange(AIUsageSettings.showsInMenuBar) { [weak self] _ in self?.updateMenuBar() }
        // Added or removed accounts.
        context.onSettingChange(AIUsageSettings.accounts) { [weak self] _ in self?.accountsChanged() }
    }

    /// Watches the folders that exist.
    private func watchFolders() {
        // Where the logs are.
        let folders = UsageIndex.folders(in: home, of: AIUsageSettings.tools(in: context.settings)).map(\.path)
        // The same as before.
        guard folders != watcher?.watcher.paths ?? [] else { return }
        // Not the old ones.
        if let watcher { context.resources.release(watcher.token) }
        // Forgotten.
        watcher = nil
        // Nothing to watch.
        guard !folders.isEmpty else { return }
        // Their usual names.
        let places = folders.map { LogFolder(URL(fileURLWithPath: $0)) }
        // macOS says what changed; nothing is polled.
        let next = FolderWatcher(paths: folders, latency: 1) { [weak self] events in
            // The files, by their usual names.
            let paths = Set(
                events.filter { $0.isFile && !$0.isRemoved }.compactMap { event in
                    // In one of the folders.
                    places.lazy.compactMap { $0.usual(event.path) }.first
                })
            // Over to us.
            Task { @MainActor in self?.filesChanged(paths) }
        }
        // From now on.
        next.start()
        // Until the feature stops.
        watcher = (next, context.resources.track(.observer) { next.stop() })
    }

    /// Notes changed files and reads them after a while.
    /// - Parameter paths: The files.
    func filesChanged(_ paths: Set<String>) {
        // Logs only: agents write a lot of other files, too.
        let logs = paths.filter { path in
            // A database's companion counts as the database.
            let name = path.hasSuffix("-wal") ? String(path.dropLast(4)) : path
            // Of any agent.
            return UsageLogs.all.contains { $0.owns(name) }
        }
        // Nothing for us, or the feature stopped.
        guard !logs.isEmpty, watcher != nil else { return }
        // Noted.
        changed.formUnion(logs)
        // Already waiting.
        guard !changeAlarm.isArmed else { return }
        // Soon if someone's looking.
        changeAlarm.arm(at: .now + (visibleTabs > 0 ? Self.quickDelay : Self.calmDelay)) { [weak self] in
            // Now.
            self?.readChanges()
        }
    }

    /// Reads the files that changed.
    private func readChanges() {
        // No more waiting.
        changeAlarm.cancel()
        // Nothing did.
        guard !changed.isEmpty else { return }
        // These.
        let paths = changed
        // The next ones start a new wait.
        changed = []
        // Read.
        read(paths)
    }

    /// Reads logs in the background and shows what they add up to.
    /// - Parameter paths: The files that changed, or nil to look at every log.
    private func read(_ paths: Set<String>?) {
        // One after the other.
        guard reading == nil else {
            // Files wait for the next time; a full look covers them.
            if let paths { changed.formUnion(paths) } else { readsAgain = true }
            // Later.
            return
        }
        // Which agents.
        let tools = AIUsageSettings.tools(in: context.settings)
        // At a low priority: the first look can take a while.
        let task = Task.detached(priority: .utility) { [weak self, index] in
            // The logs.
            let snapshot = await index.refresh(paths, of: tools)
            // A switch-off keeps what was read; it's saved there.
            guard !Task.isCancelled else { return }
            // Kept for the next launch.
            await index.save(pause: Self.savePause)
            // Shown.
            await self?.show(snapshot)
        }
        // Ends with the feature.
        reading = context.resources.track(.task) { task.cancel() }
    }

    /// Shows what the logs add up to.
    /// - Parameter snapshot: The logs' contents.
    private func show(_ snapshot: UsageIndex.Snapshot) {
        // The feature stopped meanwhile.
        guard let reading else { return }
        // Done.
        context.resources.release(reading)
        // Free for the next one.
        self.reading = nil
        // Kept.
        self.snapshot = snapshot
        // The agents.
        if model.tools != snapshot.tools { model.tools = snapshot.tools }
        // Added up.
        summarize()
        // Something changed meanwhile.
        if readsAgain {
            // Once.
            readsAgain = false
            // All of it.
            read(nil)
        }
    }

    /// Adds everything up.
    private func summarize() {
        // What to add up.
        let records = snapshot.records
        // The span.
        let period = UsagePeriod(rawValue: context.settings[AIUsageSettings.period]) ?? .today
        // Not on the main thread.
        context.resources.task { [weak self, now, calendar] in
            // Every record.
            let summary = await Self.summary(of: records, period: period, now: now(), calendar: calendar)
            // Something newer came first.
            guard let self, !Task.isCancelled, records == self.snapshot.records else { return }
            // Shown.
            if self.model.summary != summary { self.model.summary = summary }
            // The budget depends on it.
            self.updateLimits()
        }
    }

    /// Adds up records away from the main thread.
    /// - Parameters:
    ///   - records: What was used.
    ///   - period: The span of the lists.
    ///   - now: The current time.
    ///   - calendar: Decides when a day starts.
    nonisolated private static func summary(
        of records: [UsageRecord], period: UsagePeriod, now: Date, calendar: Calendar
    ) async -> UsageSummary {
        // Added up.
        UsageSummary.make(records: records, period: period, now: now, calendar: calendar)
    }

    /// Reads faster while a tab is on screen.
    /// - Parameter isVisible: Whether a tab appeared or went away.
    private func tabVisibilityChanged(_ isVisible: Bool) {
        // Counted.
        visibleTabs = max(0, visibleTabs + (isVisible ? 1 : -1))
        // Only when the first one appears.
        guard isVisible, visibleTabs == 1 else { return }
        // An agent may be new on this Mac.
        watchFolders()
        // Whatever is waiting.
        readChanges()
        // The companies, unless they were asked just now.
        askCompanies(ifOlderThan: Self.reportAge)
    }

    // MARK: Limits

    /// Works out every limit, warns and updates the menu bar.
    private func updateLimits() {
        // Now.
        let time = now()
        // From where on a limit is low.
        let lowAt = Double(min(max(context.settings[AIUsageSettings.lowPercent], 10), 99)) / 100
        // What the logs say.
        var limits = snapshot.limits.map { UsageLimit($0, now: time) }
        // The next midnight.
        let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: time))
        // The user's own budget.
        if let budget = UsageLimit(
            budget: context.settings[AIUsageSettings.dailyBudget], spent: model.summary?.today ?? 0, midnight: midnight)
        {
            // One of them.
            limits.append(budget)
        }
        // The credit with companies.
        limits += model.accounts.compactMap { provider in
            // Where it's known.
            model.reports[provider].flatMap {
                // Against the user's line.
                UsageLimit(provider, $0, line: context.settings[AIUsageSettings.lowCredit], lowAt: lowAt)
            }
        }
        // The tightest first.
        let sorted = limits.sorted { ($1.used, $0.name) < ($0.used, $1.name) }
        // Shown.
        if model.limits != sorted { model.limits = sorted }
        // Not before everything is known: a missing budget or account would count as gone.
        if model.summary != nil { warn(limits, lowAt: lowAt) }
        // The menu bar.
        updateMenuBar()
    }

    /// Says what's new about the limits.
    /// - Parameters:
    ///   - limits: The limits now.
    ///   - lowAt: From where on a limit is low.
    private func warn(_ limits: [UsageLimit], lowAt: Double) {
        // As it was.
        let before = watch
        // What's new; noted even if nothing is said, so that switching warnings on doesn't bring old ones.
        let news = watch.update(limits, lowAt: lowAt)
        // For the next launch.
        if watch != before { try? watchFile.save(watch) }
        // Said.
        if context.settings[AIUsageSettings.warns] {
            // One popup each.
            for item in news {
                // With a sound, if the user wants sounds.
                context.showPopup(
                    IslandPopup(
                        systemImage: item.kind == .reset ? "arrow.clockwise" : "gauge.with.dots.needle.67percent",
                        title: Self.text(for: item, now: now()), duration: 5, alert: .agents))
            }
        }
        // The next limit that starts again.
        guard let reset = watch.nextReset(of: limits) else { return resetAlarm.cancel() }
        // Just after it.
        resetAlarm.arm(at: .now + .seconds(max(1, reset.timeIntervalSince(now()) + 1))) { [weak self] in
            // It has.
            self?.updateLimits()
        }
    }

    /// What a popup says.
    /// - Parameters:
    ///   - news: What happened.
    ///   - now: The current time.
    static func text(for news: LimitNews, now: Date) -> String {
        // The limit.
        let name = news.limit.name
        // What happened.
        switch news.kind {
        // Credit has an amount, other limits a share.
        case .low:
            // Either.
            return news.limit.left.map { String(localized: "\(name): only \($0) left", bundle: .texts) }
                ?? String(localized: "\(name): \(UsageText.percent(news.limit.used)) used", bundle: .texts)
        // Used up.
        case .out:
            // Until when, if that's known.
            guard let resets = news.limit.resets else { return String(localized: "\(name): used up", bundle: .texts) }
            // Today, or with the day.
            return String(localized: "\(name): used up until \(UsageLimit.time(resets, now: now))", bundle: .texts)
        // Fresh.
        case .reset: return String(localized: "\(name): available again", bundle: .texts)
        }
    }

    /// Shows, updates or hides the menu bar item.
    private func updateMenuBar() {
        // Wanted, and there's a limit.
        if context.settings[AIUsageSettings.showsInMenuBar], !model.limits.isEmpty {
            // Shown.
            menuBar?.show()
        } else {
            // Not shown.
            menuBar?.remove()
        }
    }

    // MARK: Companies

    /// Follows added and removed accounts.
    private func accountsChanged() {
        // The accounts now.
        model.accounts = UsageProvider.accounts(in: context.settings[AIUsageSettings.accounts])
        // Without the ones that are gone.
        model.reports = model.reports.filter { model.accounts.contains($0.key) }
        // The same.
        model.problems = model.problems.filter { model.accounts.contains($0.key) }
        // Fewer limits, maybe.
        updateLimits()
        // The new one.
        askCompanies(ifOlderThan: 0)
    }

    /// Asks every company with a key.
    /// - Parameter age: How old the last answers must be, in seconds.
    private func askCompanies(ifOlderThan age: TimeInterval) {
        // Nobody to ask.
        guard !model.accounts.isEmpty else { return }
        // Asked just now.
        if let lastAsked, age > 0, now().timeIntervalSince(lastAsked) < age { return }
        // Not the old ones any more.
        if let asking { context.resources.release(asking) }
        // Now.
        lastAsked = now()
        // Whose keys.
        let accounts = model.accounts
        // In the background.
        asking = context.resources.task { [weak self, client, secrets] in
            // The keys come from the Keychain. Not on the main thread, since the keeper's first answer takes a moment.
            let keys = await Task.detached {
                // Those that have one.
                accounts.compactMap { provider in secrets.secret(for: provider.keychainAccount).map { (provider, $0) } }
            }.value
            // All at once.
            await withTaskGroup(of: (UsageProvider, Result<ProviderReport, ProviderError>).self) { group in
                // Each company.
                for (provider, key) in keys {
                    // Its own request.
                    group.addTask {
                        // What it says, or why it doesn't.
                        do throws(ProviderError) {
                            // The numbers.
                            return (provider, .success(try await client.report(for: provider, key: key)))
                        } catch {
                            // The reason.
                            return (provider, .failure(error))
                        }
                    }
                }
                // As they come.
                for await (provider, result) in group where !Task.isCancelled { self?.note(result, from: provider) }
            }
        }
    }

    /// Notes what a company says.
    /// - Parameters:
    ///   - result: What it says, or why it doesn't.
    ///   - provider: The company.
    private func note(_ result: Result<ProviderReport, ProviderError>, from provider: UsageProvider) {
        // Either.
        switch result {
        // Numbers.
        case .success(let report):
            // Kept.
            model.reports[provider] = report
            // No problem any more.
            model.problems[provider] = nil
        // None; the old ones stay.
        case .failure(let error):
            // Kept.
            model.problems[provider] = error
            // Without the key.
            context.logger.notice(
                "asking \(provider.rawValue, privacy: .public) failed: \(String(describing: error), privacy: .public)")
        }
        // Credit is a limit.
        updateLimits()
    }
}

extension UsageLimit {
    /// A time today as "14:30", another day with its name.
    /// - Parameters:
    ///   - date: The time.
    ///   - now: The current time.
    ///   - calendar: Decides what today is.
    static func time(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        // Within a day the time says enough.
        date.timeIntervalSince(now) < 86400
            ? date.formatted(date: .omitted, time: .shortened)
            : date.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }
}
