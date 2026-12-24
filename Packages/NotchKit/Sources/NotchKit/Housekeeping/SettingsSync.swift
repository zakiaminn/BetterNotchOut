// Foundation provides dates and UUIDs.
import Foundation
// KeyboardShortcuts registers a shortcut that came from another Mac.
import KeyboardShortcuts
// Observation provides the @Observable macro.
import Observation

/// Keeps the settings of the user's Macs the same through a folder in iCloud Drive (APP-05).
///
/// Off until the user turns it on. While it's on it waits for a change here or in the folder and does nothing
/// in between. There's no account, no server of ours and no iCloud entitlement: it's an ordinary folder that
/// macOS copies.
@MainActor
@Observable
public final class SettingsSync {
    /// What's going on, for Settings.
    public enum Status: Equatable, Sendable {
        /// Not turned on.
        case off
        /// iCloud Drive isn't on.
        case noCloud
        /// Up to date since.
        case synced(Date)
        /// The folder can't be written, and why.
        case failed(String)
    }

    /// The switch.
    public static let isOn = SettingKey<Bool>("settingsSync.isOn", default: false)
    /// This Mac's name in the folder: random, so it says nothing about the Mac.
    static let device = SettingKey<String>("settingsSync.device", default: "")

    /// What's going on.
    public private(set) var status = Status.off

    /// The settings.
    @ObservationIgnored private let settings: SettingsStore
    /// Where things are.
    @ObservationIgnored private let places: AppPlaces
    /// Runs after settings from another Mac were taken over.
    @ObservationIgnored private let onChange: @MainActor () async -> Void
    /// How long to wait for more changes, so that dragging a slider writes once.
    @ObservationIgnored private let patience: Duration
    /// The time.
    @ObservationIgnored private let now: @MainActor () -> Date
    /// What this Mac knew the last time.
    @ObservationIgnored private let memory: FeatureDataFile<SyncedSettings>
    /// The switch's subscription.
    @ObservationIgnored private var switchSubscription: ChangeSubscription?
    /// Every setting's subscription, while it's on.
    @ObservationIgnored private var changeSubscription: ChangeSubscription?
    /// Waits for a pause in the changes.
    @ObservationIgnored private let alarm = DeadlineAlarm()
    /// Notices other Macs' files.
    @ObservationIgnored private var watcher: FolderWatcher?
    /// The shared folder, while it's on.
    @ObservationIgnored private var folder: SyncedSettingsFolder?
    /// One round after the other.
    @ObservationIgnored private var round: Task<Void, Never>?

    /// Creates the sync; nothing happens until `start()`.
    /// - Parameters:
    ///   - settings: The settings.
    ///   - places: Where things are.
    ///   - patience: How long to wait for more changes.
    ///   - now: The time.
    ///   - onChange: Runs after settings from another Mac were taken over.
    public init(
        settings: SettingsStore, places: AppPlaces, patience: Duration = .seconds(2),
        now: @escaping @MainActor () -> Date = { Date() }, onChange: @escaping @MainActor () async -> Void
    ) {
        // Kept.
        self.settings = settings
        // Kept.
        self.places = places
        // Kept.
        self.patience = patience
        // Kept.
        self.now = now
        // Kept.
        self.onChange = onChange
        // In the app's own folder.
        memory = FeatureDataFile(feature: "settingsSync", name: "state.json", directory: places.support)
    }

    /// Follows the switch from now on.
    public func start() {
        // Once.
        guard switchSubscription == nil else { return }
        // On or off.
        switchSubscription = settings.onChange(of: Self.isOn) { [weak self] _ in self?.update() }
        // As it is now.
        update()
    }

    /// Stops everything, on quit or before the settings are replaced.
    public func stop() {
        // Not the switch.
        switchSubscription?.cancel()
        // Forgotten.
        switchSubscription = nil
        // Nor anything else.
        end()
    }

    /// Waits until everything that's under way is done, for tests.
    func settle() async {
        // The last round waits for those before it.
        await round?.value
    }

    /// Begins or ends, as the switch says.
    private func update() {
        // Off.
        guard settings[Self.isOn] else {
            // Nothing runs.
            end()
            // Said.
            status = .off
            // The other Macs keep what they have. The next time starts afresh.
            memory.remove()
            // Done.
            return
        }
        // Already on.
        guard folder == nil else { return }
        // iCloud Drive has to be on.
        guard let cloud = places.cloudFolder else {
            // Said.
            status = .noCloud
            // Looked at again at the next launch, or when the switch is used.
            return
        }
        // A name for this Mac.
        if settings[Self.device].isEmpty { settings[Self.device] = UUID().uuidString }
        // Beside the clipboard's.
        let url = cloud.appendingPathComponent("Settings", isDirectory: true)
        // Opened.
        folder = SyncedSettingsFolder(folder: url, device: settings[Self.device])
        // It has to be there to be watched.
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Other Macs' files.
        let watcher = FolderWatcher(paths: [url.path]) { [weak self] _ in
            // On the main actor.
            Task { @MainActor in self?.sync() }
        }
        // From now on.
        watcher.start()
        // Kept.
        self.watcher = watcher
        // Changes on this Mac.
        changeSubscription = settings.onAnyChange { [weak self] in self?.settingsChanged() }
        // What happened in the meantime.
        sync()
    }

    /// Ends the watching and waiting.
    private func end() {
        // No round any more.
        alarm.cancel()
        // The folder.
        watcher?.stop()
        // Gone.
        watcher = nil
        // The settings.
        changeSubscription?.cancel()
        // Gone.
        changeSubscription = nil
        // Closed.
        folder = nil
    }

    /// Waits for a pause and then syncs.
    private func settingsChanged() {
        // A new wait with every change.
        alarm.arm(at: .now + patience, tolerance: .milliseconds(500)) { [weak self] in self?.sync() }
    }

    /// Queues a round behind the one that's going on.
    func sync() {
        // The one before.
        let previous = round
        // One after the other.
        round = Task { [weak self] in
            // Finished first.
            await previous?.value
            // This one.
            await self?.syncOnce()
        }
    }

    /// Notes what changed here, takes over what changed elsewhere and writes the result.
    private func syncOnce() async {
        // Turned off in the meantime.
        guard let folder else { return }
        // Read away from the main thread, and before anything else, so nothing can change in between.
        let others = await folder.others()
        // Turned off while reading.
        guard self.folder === folder else { return }
        // What this Mac knew.
        let known = memory.load()
        // Or nothing yet.
        var synced = known ?? SyncedSettings()
        // Changes on this Mac. The first time, whatever the other Macs say comes first, so a new Mac takes over
        // the settings and doesn't overwrite them.
        synced.note(stored(), at: known == nil ? .distantPast : now())
        // Changes on the others.
        for other in others { synced.merge(other, now: now()) }
        // Taken over.
        let changed = apply(synced)
        // For the other Macs, and for the next time.
        do {
            // Remembered first: the settings are already in use.
            try memory.save(synced)
            // Then shared.
            try await folder.write(synced)
            // All is well.
            if self.folder === folder { status = .synced(now()) }
        } catch {
            // The user can see why.
            status = .failed(error.localizedDescription)
            // And the log.
            Log.settings.error("settings sync failed: \(error.localizedDescription, privacy: .public)")
        }
        // Features start or stop to match.
        if changed { await onChange() }
    }

    /// The settings as they're stored now.
    private func stored() -> [String: StoredValue] {
        // Only what's shared.
        SyncedSettings.current(in: settings.defaults.persistentDomain(forName: places.defaultsDomain) ?? [:])
    }

    /// Sets what's different here.
    /// - Parameter synced: The settings of all Macs.
    /// - Returns: Whether anything was.
    private func apply(_ synced: SyncedSettings) -> Bool {
        // As they are.
        let current = stored()
        // The ones that differ.
        let changes = synced.entries.filter { current[$0.key] != $0.value.value }
        // Each of them, in the same order every time.
        for (name, entry) in changes.sorted(by: { $0.key < $1.key }) {
            // A shortcut has to be registered as well.
            if name.hasPrefix(AppTraces.shortcutPrefix) {
                // The library stores it itself.
                applyShortcut(entry.value, named: String(name.dropFirst(AppTraces.shortcutPrefix.count)))
            } else {
                // Everybody who follows the setting is told.
                settings.setStoredValue(entry.value?.object, forKeyNamed: name)
            }
        }
        // For the caller.
        return !changes.isEmpty
    }

    /// Sets a shortcut from another Mac.
    /// - Parameters:
    ///   - value: As the library stores it; nil for its standard.
    ///   - name: The library's name for it.
    private func applyShortcut(_ value: StoredValue?, named name: String) {
        // Its name.
        let name = KeyboardShortcuts.Name(name)
        // Text is a shortcut, `false` stands for one that was removed.
        switch value {
        // Keys.
        case .text(let text):
            // As the library reads it.
            let shortcut = try? JSONDecoder().decode(KeyboardShortcuts.Shortcut.self, from: Data(text.utf8))
            // Registered and stored.
            if let shortcut { KeyboardShortcuts.setShortcut(shortcut, for: name) }
        // Back to the standard.
        case nil: KeyboardShortcuts.reset(name)
        // None.
        default: KeyboardShortcuts.setShortcut(nil, for: name)
        }
    }
}
