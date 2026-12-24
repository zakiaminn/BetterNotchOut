// Foundation provides UserDefaults.
import Foundation
// KeyboardShortcuts stores shortcuts among the settings.
import KeyboardShortcuts
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides Binding.
import SwiftUI

/// One schema change to stored settings, applied once when the stored version is older.
public struct SettingsMigration: Sendable {
    /// The schema version this migration upgrades to. Versions start at 1 and only grow.
    public let version: Int
    /// Rewrites stored values (rename keys, convert units, drop dead keys).
    public let migrate: @Sendable (UserDefaults) -> Void

    /// Creates a migration.
    /// - Parameters:
    ///   - version: The schema version this migration upgrades to.
    ///   - migrate: The rewrite to apply.
    public init(version: Int, migrate: @escaping @Sendable (UserDefaults) -> Void) {
        // Remember the target version.
        self.version = version
        // Remember the rewrite.
        self.migrate = migrate
    }
}

/// Typed access to user preferences stored in `UserDefaults`.
///
/// Reads go straight to `UserDefaults` (it caches in memory), so there is no second copy of the
/// data to keep in sync. SwiftUI views that read a value redraw when any value changes; code that
/// needs one key can subscribe with `onChange(of:perform:)`.
@MainActor
@Observable
public final class SettingsStore {
    /// The defaults key that records the settings schema version.
    public nonisolated static let schemaVersionKey = "settings.schemaVersion"

    /// The underlying defaults database; `.standard` in the app, a private suite in tests.
    @ObservationIgnored public let defaults: UserDefaults
    /// Bumped on every write so observing views redraw.
    private var revision = 0
    /// Change handlers by key name, then by subscription ID.
    @ObservationIgnored private var handlers: [String: [UUID: @MainActor () -> Void]] = [:]
    /// Handlers that run after any change, by subscription ID.
    @ObservationIgnored private var anyHandlers: [UUID: @MainActor () -> Void] = [:]

    /// Creates a store over a defaults database.
    /// - Parameter defaults: Where values are kept.
    public init(defaults: UserDefaults = .standard) {
        // Keep the database.
        self.defaults = defaults
    }

    /// Reads a setting, falling back to the key's default.
    /// - Parameter key: The typed key.
    public func value<Value>(_ key: SettingKey<Value>) -> Value {
        // Touch the revision so SwiftUI and Observation track this read.
        _ = revision
        // Read the stored value, or use the default when none (or the wrong type) is stored.
        return Value.read(from: defaults, key: key.name) ?? key.defaultValue
    }

    /// Writes a setting and notifies observers if it changed.
    /// - Parameters:
    ///   - value: The new value.
    ///   - key: The typed key.
    public func set<Value>(_ value: Value, for key: SettingKey<Value>) {
        // Skip writes that change nothing, so observers don't fire for no reason.
        guard value != self.value(key) else { return }
        // Persist the value.
        value.write(to: defaults, key: key.name)
        // Notify views and subscribers.
        didChange(key.name)
    }

    /// Removes a stored value so the key's default applies again.
    /// - Parameter key: The typed key.
    public func reset<Value>(_ key: SettingKey<Value>) {
        // Nothing to do if nothing is stored.
        guard defaults.object(forKey: key.name) != nil else { return }
        // Delete the stored value.
        defaults.removeObject(forKey: key.name)
        // Notify views and subscribers.
        didChange(key.name)
    }

    /// Writes a value stored under a key name, for diagnostics that don't know the key's type
    /// (the debug command listener). Typed code uses the subscript instead.
    /// - Parameters:
    ///   - value: A property-list value, or nil to remove the stored value.
    ///   - name: The key's name.
    public func setStoredValue(_ value: Any?, forKeyNamed name: String) {
        // Persist or remove it.
        defaults.set(value, forKey: name)
        // Notify views and subscribers.
        didChange(name)
    }

    /// The stored settings that "Restore Defaults" would put back on a page.
    /// - Parameter prefixes: How the names of the page's settings begin.
    public func restorable(_ prefixes: [String]) -> [String] {
        // Views look again after every change.
        _ = revision
        // Everything that's set, by us or by macOS.
        return defaults.dictionaryRepresentation().keys.filter { name in
            // On this page, and nothing the user would miss.
            guard prefixes.contains(where: { Self.matches(name, $0) }), AppTraces.isRestorable(name) else {
                // Left alone.
                return false
            }
            // Shortcuts are stored from the start, so what counts is whether they changed.
            guard name.hasPrefix(AppTraces.shortcutPrefix) else { return true }
            // By its name.
            return KnownShortcuts.isChanged(String(name.dropFirst(AppTraces.shortcutPrefix.count)))
        }
        // In the same order every time.
        .sorted()
    }

    /// Whether a setting's name begins as described.
    /// - Parameters:
    ///   - name: The name.
    ///   - prefix: How it begins. One star stands for anything, and then the rest has to be the end:
    ///     "display.*.enabled".
    static func matches(_ name: String, _ prefix: String) -> Bool {
        // Around the star.
        let parts = prefix.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false)
        // Without one it's simple.
        guard parts.count == 2 else { return name.hasPrefix(prefix) }
        // Both ends, and something between them.
        return name.hasPrefix(parts[0]) && name.hasSuffix(parts[1]) && name.count > prefix.count - 1
    }

    /// Puts a page's settings back to their standard. What the user added themself stays, and so does the
    /// feature's own switch.
    /// - Parameter prefixes: How the names of the page's settings begin.
    public func restoreDefaults(_ prefixes: [String]) {
        // Each of them.
        for name in restorable(prefixes) {
            // A shortcut has to be registered again as well.
            if name.hasPrefix(AppTraces.shortcutPrefix) {
                // The library does both.
                KeyboardShortcuts.reset(KnownShortcuts.name(String(name.dropFirst(AppTraces.shortcutPrefix.count))))
            } else {
                // Everybody who follows the setting is told.
                setStoredValue(nil, forKeyNamed: name)
            }
        }
        // Shortcuts don't tell the store.
        revision &+= 1
    }

    /// Subscript sugar: `settings[CoreSettings.hoverOpenDelay]`.
    public subscript<Value>(key: SettingKey<Value>) -> Value {
        // Read through `value(_:)`.
        get { value(key) }
        // Write through `set(_:for:)`.
        set { set(newValue, for: key) }
    }

    /// A SwiftUI binding to a setting, for toggles, sliders and pickers.
    /// - Parameter key: The typed key.
    public func binding<Value>(_ key: SettingKey<Value>) -> Binding<Value> {
        // Read and write through the store so changes are persisted and observed.
        Binding(get: { self.value(key) }, set: { self.set($0, for: key) })
    }

    /// Calls `handler` with the new value whenever `key` changes through this store.
    /// - Parameters:
    ///   - key: The key to watch.
    ///   - handler: Receives the new value on the main actor.
    /// - Returns: A subscription; keep it and call `cancel()` (or hand it to a ResourceLedger).
    public func onChange<Value>(
        of key: SettingKey<Value>,
        perform handler: @escaping @MainActor (Value) -> Void
    ) -> ChangeSubscription {
        // A unique ID for this subscription.
        let id = UUID()
        // Store a handler that reads the fresh value and passes it on.
        handlers[key.name, default: [:]][id] = { [unowned self] in
            // Read the value as it is now.
            handler(self.value(key))
        }
        // The subscription removes exactly this handler.
        return ChangeSubscription { [weak self] in
            // Remove the handler if the store is still alive.
            self?.handlers[key.name]?[id] = nil
        }
    }

    /// Calls `handler` after any setting changes through this store (or after migrations).
    ///
    /// For code whose output depends on many keys at once (the island's layout reads a dozen), so
    /// it can recompute once instead of subscribing key by key.
    /// - Parameter handler: Runs on the main actor after each change.
    /// - Returns: A subscription; keep it and call `cancel()`.
    public func onAnyChange(perform handler: @escaping @MainActor () -> Void) -> ChangeSubscription {
        // A unique ID for this subscription.
        let id = UUID()
        // Store the handler in the catch-all list.
        anyHandlers[id] = handler
        // The subscription removes exactly this handler.
        return ChangeSubscription { [weak self] in
            // Remove the handler if the store is still alive.
            self?.anyHandlers[id] = nil
        }
    }

    /// Applies every migration newer than the stored schema version, in order.
    /// - Parameter migrations: All migrations the app knows about.
    public func migrate(_ migrations: [SettingsMigration]) {
        // The version stored by the last launch (0 on a fresh install).
        let stored = defaults.integer(forKey: Self.schemaVersionKey)
        // Only the migrations newer than that, oldest first.
        let pending = migrations.filter { $0.version > stored }.sorted { $0.version < $1.version }
        // Apply each one.
        for migration in pending {
            // Log it, so a bad migration can be traced.
            Log.settings.info("applying settings migration \(migration.version)")
            // Rewrite the stored values.
            migration.migrate(defaults)
            // Record progress after each step, so a crash mid-way doesn't repeat finished steps.
            defaults.set(migration.version, forKey: Self.schemaVersionKey)
        }
        // Migrations may have changed anything, so tell every observer.
        if !pending.isEmpty {
            // Bump the revision for views.
            revision &+= 1
            // Let catch-all subscribers recompute.
            runAnyHandlers()
        }
    }

    /// Bumps the revision and runs the handlers for one key.
    /// - Parameter name: The key that changed.
    private func didChange(_ name: String) {
        // Make observing views redraw.
        revision &+= 1
        // Run every handler subscribed to this key.
        for handler in handlers[name, default: [:]].values {
            // Each handler reads the new value itself.
            handler()
        }
        // Then every catch-all handler.
        runAnyHandlers()
    }

    /// Runs every catch-all handler.
    private func runAnyHandlers() {
        // Each one recomputes whatever depends on several keys.
        for handler in anyHandlers.values {
            // Run it.
            handler()
        }
    }
}
