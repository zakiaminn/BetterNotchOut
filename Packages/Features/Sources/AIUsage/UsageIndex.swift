// Foundation provides files and dates.
import Foundation
// NotchKit provides the feature's data file.
import NotchKit

/// Everything the logs add up to, kept up to date with as little reading as possible.
///
/// A log is read once and then only where it grew. What it added up to is saved, so the next launch
/// doesn't start over: someone who works with agents all day has gigabytes of logs.
actor UsageIndex {
    /// What's saved between launches.
    struct Saved: Codable, Sendable {
        /// Raised when logs have to be read again from the start.
        static let current = 1
        /// The version it was saved by.
        var version = Saved.current
        /// Every log, by name.
        var logs: [String: LogState] = [:]
        /// The answers counted in the last weeks, eight bytes each.
        var recent = Data()
        /// Those of the weeks before.
        var older = Data()
        /// When the last weeks began.
        var since = Date.distantPast
        /// The newest reading of each limit.
        var limits: [String: LimitReading] = [:]
    }

    /// What the logs add up to.
    struct Snapshot: Sendable, Equatable {
        /// The tokens.
        var records: [UsageRecord] = []
        /// The newest reading of each limit.
        var limits: [LimitReading] = []
        /// The agents that have logs on this Mac.
        var tools: [AgentTool] = []
    }

    /// How many days are kept: enough to know what a normal day is.
    static let days = 30

    /// The user's home folder.
    private let home: URL
    /// The readers.
    private let readers: [any UsageLog]
    /// Where it's saved.
    private let file: FeatureDataFile<Saved>
    /// The current time (fixed in tests).
    private let now: @Sendable () -> Date
    /// Every log, by name.
    private var logs: [String: LogState] = [:]
    /// What reading brought to light.
    private var findings = LogFindings()
    /// Whether what's saved was read.
    private var isLoaded = false
    /// Whether something changed since it was saved.
    private var isDirty = false
    /// When it was saved last, since the launch.
    private var lastSave: Date?

    /// Creates an index; nothing is read until `refresh`.
    /// - Parameters:
    ///   - home: The user's home folder.
    ///   - readers: The readers.
    ///   - file: Where it's saved.
    ///   - now: The current time.
    init(
        home: URL, readers: [any UsageLog] = UsageLogs.all, file: FeatureDataFile<Saved>,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        // Kept.
        self.home = home
        // Kept.
        self.readers = readers
        // Kept.
        self.file = file
        // Kept.
        self.now = now
    }

    /// The folders to watch: the ones that exist, of some agents.
    /// - Parameters:
    ///   - home: The user's home folder.
    ///   - tools: The agents.
    static func folders(in home: URL, of tools: Set<AgentTool>) -> [URL] {
        // Each reader's.
        UsageLogs.all.filter { tools.contains($0.tool) }.flatMap { $0.folders(in: home) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Reads what's new.
    /// - Parameters:
    ///   - paths: The files that changed, or nil to look at every log.
    ///   - tools: The agents to read.
    /// - Returns: What it all adds up to.
    func refresh(_ paths: Set<String>? = nil, of tools: Set<AgentTool> = Set(AgentTool.allCases)) -> Snapshot {
        // What was saved.
        load()
        // The oldest day that's kept.
        let oldest = now().addingTimeInterval(-Double(Self.days) * 86400)
        // Each reader.
        for reader in readers where tools.contains(reader.tool) {
            // The files: the ones named, or all of them.
            let files = paths.map { Self.files(named: $0, for: reader) } ?? files(of: reader, since: oldest)
            // Each one, unless we're told to stop.
            for file in files where !Task.isCancelled { read(file, with: reader) }
        }
        // Old days are forgotten.
        prune(before: oldest)
        // Together.
        return snapshot(of: tools)
    }

    /// Saves what's known, if something changed. Nothing is lost by waiting: after a crash the logs are read
    /// again from where they were when it was saved.
    /// - Parameter pause: How many seconds have to be between two saves; all of it is written each time.
    func save(pause: TimeInterval = 0) {
        // Nothing new.
        guard isDirty else { return }
        // Not again yet.
        if let lastSave, now().timeIntervalSince(lastSave) < pause { return }
        // Everything.
        let saved = Saved(
            logs: logs, recent: SeenAnswers.packed(findings.seen.recent),
            older: SeenAnswers.packed(findings.seen.older),
            since: findings.seen.since, limits: findings.limits)
        // Written.
        try? file.save(saved)
        // Just now.
        lastSave = now()
        // Up to date.
        isDirty = false
    }

    /// Forgets everything, on disk too; the logs are read again next time.
    func clear() {
        // Gone.
        logs = [:]
        // Gone.
        findings = LogFindings()
        // Gone.
        file.remove()
        // Nothing to save.
        isDirty = false
    }

    // MARK: Steps

    /// Reads what was saved, once.
    private func load() {
        // Once.
        guard !isLoaded else { return }
        // Done with this.
        isLoaded = true
        // Of this version.
        guard let saved = file.load(), saved.version == Saved.current else { return }
        // The logs.
        logs = saved.logs
        // The answers.
        findings.seen = SeenAnswers(recent: saved.recent, older: saved.older, since: saved.since)
        // The limits.
        findings.limits = saved.limits
    }

    /// Reads one log if it changed.
    /// - Parameters:
    ///   - file: The log.
    ///   - reader: Its reader.
    private func read(_ file: URL, with reader: any UsageLog) {
        // Its size and when it was changed.
        guard let values = try? FileManager.default.attributesOfItem(atPath: file.path),
            let size = (values[.size] as? NSNumber)?.uint64Value, let changed = values[.modificationDate] as? Date
        else { return }
        // What stays when it's moved.
        let name = reader.name(of: file)
        // What's known.
        var state = logs[name] ?? LogState()
        // A database is changed in the file next to it.
        let latest = max(changed, Self.companionDate(of: file) ?? changed).timeIntervalSince1970
        // Nothing new.
        guard state.size != size || state.changed != latest else { return }
        // Its size now.
        state.size = size
        // Its time now.
        state.changed = latest
        // Read.
        reader.read(file, state: &state, findings: &findings)
        // Kept.
        logs[name] = state
        // To be saved.
        isDirty = true
    }

    /// When the file was changed that a database writes to first.
    /// - Parameter file: The database.
    private static func companionDate(of file: URL) -> Date? {
        // Only databases have one.
        guard ["db", "vscdb"].contains(file.pathExtension) else { return nil }
        // Its time.
        return (try? FileManager.default.attributesOfItem(atPath: file.path + "-wal"))?[.modificationDate] as? Date
    }

    /// The logs among some files that changed.
    /// - Parameters:
    ///   - paths: The files.
    ///   - reader: The reader.
    private static func files(named paths: Set<String>, for reader: any UsageLog) -> [URL] {
        // A database's companions stand for it.
        let names = Set(
            paths.map { path in
                // "-wal" and "-shm".
                path.hasSuffix("-wal") || path.hasSuffix("-shm") ? String(path.dropLast(4)) : path
            })
        // Ours.
        return names.filter(reader.owns).sorted().map { URL(fileURLWithPath: $0) }
    }

    /// Every log of an agent that changed lately.
    /// - Parameters:
    ///   - reader: Its reader.
    ///   - oldest: Older ones have nothing that counts.
    private func files(of reader: any UsageLog, since oldest: Date) -> [URL] {
        // In all of its folders.
        reader.folders(in: home).map(LogFolder.init).flatMap { folder -> [URL] in
            // Everything below it. A link isn't followed here, so it starts where the folder really is.
            guard
                let all = FileManager.default.enumerator(
                    at: URL(fileURLWithPath: folder.real, isDirectory: true),
                    includingPropertiesForKeys: [.contentModificationDateKey],
                    options: [.skipsPackageDescendants])
            else { return [] }
            // The logs.
            return all.compactMap { $0 as? URL }.filter { file in
                // By name first, which costs nothing.
                guard folder.usual(file.path).map(reader.owns) == true else { return false }
                // By age; a database can be older than what's in it.
                let changed = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                    .contentModificationDate
                // Lately.
                return max(changed ?? .distantPast, Self.companionDate(of: file) ?? .distantPast) >= oldest
            }.compactMap { folder.usual($0.path) }.sorted().map { URL(fileURLWithPath: $0) }
        }
    }

    /// Forgets old days, and logs with nothing left in them that aren't there any more.
    /// - Parameter oldest: The oldest moment that's kept.
    private func prune(before oldest: Date) {
        // As a slot.
        let first = Int(oldest.timeIntervalSince1970 / UsageSlot.length)
        // Each log.
        for (name, state) in logs {
            // One that's old.
            guard state.records.contains(where: { $0.slot.index < first }) else { continue }
            // Without the old days.
            logs[name]?.records.removeAll { $0.slot.index < first }
            // To be saved.
            isDirty = true
        }
        // Logs that haven't changed since then aren't looked at again.
        logs = logs.filter { !$0.value.records.isEmpty || $0.value.changed >= oldest.timeIntervalSince1970 }
        // Neither are answers from back then.
        findings.seen.age(now: now(), span: Double(Self.days + 5) * 86400)
        // Limits that started again long ago say nothing.
        findings.limits = findings.limits.filter { $0.value.seen >= oldest }
    }

    /// What it all adds up to.
    /// - Parameter tools: The agents that count.
    private func snapshot(of tools: Set<AgentTool>) -> Snapshot {
        // By slot.
        var sums: [UsageSlot: TokenCounts] = [:]
        // Each log.
        for state in logs.values {
            // Each slot.
            for record in state.records where tools.contains(record.slot.tool) {
                // Added.
                sums[record.slot, default: TokenCounts()] += record.tokens
            }
        }
        // Sorted, so that nothing changes when nothing changed.
        let records = sums.map { UsageRecord(slot: $0.key, tokens: $0.value) }.filter { $0.tokens.total > 0 }.sorted {
            // By time, agent, project and model.
            ($0.slot.index, $0.slot.tool, $0.slot.project, $0.slot.model)
                < ($1.slot.index, $1.slot.tool, $1.slot.project, $1.slot.model)
        }
        // The limits, too.
        let limits = findings.limits.values.filter { tools.contains($0.tool) }.sorted { $0.id < $1.id }
        // The agents with a folder here.
        let present = readers.filter { reader in
            // Any of its folders.
            reader.folders(in: home).contains { FileManager.default.fileExists(atPath: $0.path) }
        }.map(\.tool)
        // Together.
        return Snapshot(records: records, limits: limits, tools: present)
    }
}
