// Foundation provides UserDefaults and UUID.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// A String-backed enum used to check enum settings.
enum TestFruit: String, SettingValue {
    /// The default.
    case apple
    /// The other choice.
    case pear
}

/// Makes a fresh, empty defaults suite so tests never touch the real app's settings.
func makeTestDefaults() throws -> UserDefaults {
    // A unique suite per call keeps tests isolated from each other.
    try #require(UserDefaults(suiteName: "NotchKitTests.\(UUID().uuidString)"))
}

/// Tests for typed keys, change subscriptions and migrations.
@MainActor
@Suite("Settings store")
struct SettingsStoreTests {
    /// Unset keys read their default; set values round-trip; reset restores the default.
    @Test func defaultsSetAndReset() throws {
        // A store over an empty suite.
        let store = SettingsStore(defaults: try makeTestDefaults())
        // A Double key with a default.
        let key = SettingKey<Double>("test.delay", default: 0.25)
        // Nothing stored yet, so the default comes back.
        #expect(store[key] == 0.25)
        // Store a new value.
        store[key] = 1
        // It reads back.
        #expect(store[key] == 1)
        // Reset it.
        store.reset(key)
        // The default applies again.
        #expect(store[key] == 0.25)
    }

    /// Enums store their raw value and unknown raw values fall back to the default.
    @Test func enumsUseRawValues() throws {
        // An empty suite.
        let defaults = try makeTestDefaults()
        // A store over it.
        let store = SettingsStore(defaults: defaults)
        // An enum key.
        let key = SettingKey<TestFruit>("test.fruit", default: .apple)
        // Choose the other case.
        store[key] = .pear
        // The raw value is what's stored.
        #expect(defaults.string(forKey: "test.fruit") == "pear")
        // Simulate a value written by a future version we don't understand.
        defaults.set("mango", forKey: "test.fruit")
        // Unknown values fall back to the default rather than crashing.
        #expect(store[key] == .apple)
    }

    /// A stored value of the wrong type is ignored.
    @Test func wrongTypeFallsBack() throws {
        // An empty suite.
        let defaults = try makeTestDefaults()
        // A store over it.
        let store = SettingsStore(defaults: defaults)
        // Store a string where a Bool is expected.
        defaults.set("yes", forKey: "test.flag")
        // The Bool key reads its default.
        #expect(store[SettingKey<Bool>("test.flag", default: true)] == true)
    }

    /// Subscribers hear about changes to their key only, and stop after cancel.
    @Test func subscriptionsFireOnChange() throws {
        // A store over an empty suite.
        let store = SettingsStore(defaults: try makeTestDefaults())
        // The watched key.
        let watched = SettingKey<Bool>("test.watched", default: false)
        // Another key.
        let other = SettingKey<Bool>("test.other", default: false)
        // Every value the handler receives.
        var received: [Bool] = []
        // Subscribe to the watched key.
        let subscription = store.onChange(of: watched) { received.append($0) }
        // Change it.
        store[watched] = true
        // Writing the same value again is not a change.
        store[watched] = true
        // Changing another key doesn't reach this handler.
        store[other] = true
        // Exactly one change was delivered.
        #expect(received == [true])
        // Stop listening.
        subscription.cancel()
        // Change it again.
        store[watched] = false
        // Nothing new arrived.
        #expect(received == [true])
    }

    /// Migrations run once, in order, and record the schema version.
    @Test func migrationsRunOnceInOrder() throws {
        // An empty suite.
        let defaults = try makeTestDefaults()
        // A store over it.
        let store = SettingsStore(defaults: defaults)
        // Version 1 renames a key.
        let renameKey = SettingsMigration(version: 1) { defaults in
            // Copy the old value to the new key.
            defaults.set(defaults.object(forKey: "old.name"), forKey: "new.name")
            // Remove the old key.
            defaults.removeObject(forKey: "old.name")
        }
        // Version 2 converts milliseconds to seconds.
        let convertUnits = SettingsMigration(version: 2) { defaults in
            // Read milliseconds.
            let milliseconds = defaults.double(forKey: "new.name")
            // Store seconds.
            defaults.set(milliseconds / 1000, forKey: "new.name")
        }
        // Simulate a value from schema version 0.
        defaults.set(250.0, forKey: "old.name")
        // Pass them out of order to prove sorting.
        store.migrate([convertUnits, renameKey])
        // Both ran, rename first.
        #expect(defaults.double(forKey: "new.name") == 0.25)
        // The schema version moved to 2.
        #expect(defaults.integer(forKey: SettingsStore.schemaVersionKey) == 2)
        // Running again changes nothing (convert would divide again otherwise).
        store.migrate([convertUnits, renameKey])
        // Still 0.25.
        #expect(defaults.double(forKey: "new.name") == 0.25)
    }

    /// String lists round-trip and lists holding other types read as missing.
    @Test func stringListsRoundTrip() throws {
        // An empty suite.
        let defaults = try makeTestDefaults()
        // A store over it.
        let store = SettingsStore(defaults: defaults)
        // A list key that defaults to empty.
        let key = SettingKey<[String]>("test.apps", default: [])
        // Nothing stored yet.
        #expect(store[key].isEmpty)
        // Store two bundle IDs.
        store[key] = ["com.example.a", "com.example.b"]
        // They read back in order.
        #expect(store[key] == ["com.example.a", "com.example.b"])
        // A list of numbers written by hand isn't a string list.
        defaults.set([1, 2], forKey: "test.apps")
        // So the default applies.
        #expect(store[key].isEmpty)
    }

    /// Catch-all handlers run after every change and stop after cancel.
    @Test func anyChangeHandlersRunForEveryKey() throws {
        // A store over an empty suite.
        let store = SettingsStore(defaults: try makeTestDefaults())
        // Two unrelated keys.
        let first = SettingKey<Bool>("test.first", default: false)
        // The second key.
        let second = SettingKey<Int>("test.second", default: 0)
        // Count catch-all calls.
        var calls = 0
        // Subscribe to everything.
        let subscription = store.onAnyChange { calls += 1 }
        // Change the first key.
        store[first] = true
        // Change the second key.
        store[second] = 3
        // Writing the same value again is not a change.
        store[second] = 3
        // One call per real change.
        #expect(calls == 2)
        // Stop listening.
        subscription.cancel()
        // Change again.
        store[first] = false
        // No more calls.
        #expect(calls == 2)
    }

    /// A star in the middle of a prefix stands for any name.
    @Test func prefixesMatch() {
        // A plain beginning.
        #expect(SettingsStore.matches("look.haptics", "look."))
        // Another area.
        #expect(!SettingsStore.matches("lookout.haptics", "look."))
        // A display's own setting.
        #expect(SettingsStore.matches("display.1234.shape", "display.*.shape"))
        // The other setting of the same display.
        #expect(!SettingsStore.matches("display.1234.enabled", "display.*.shape"))
        // Something has to be between the two.
        #expect(!SettingsStore.matches("display.shape", "display.*.shape"))
    }

    /// "Restore Defaults" changes one page's options, and neither what the user added nor the feature's switch.
    @Test func restoresOnePage() throws {
        // A store over an empty suite.
        let store = SettingsStore(defaults: try makeTestDefaults())
        // An option.
        store.setStoredValue(true, forKeyNamed: "todo.showsDone")
        // What the user wrote.
        store.setStoredValue("milk", forKeyNamed: "todo.items")
        // The switch.
        store.setStoredValue(true, forKeyNamed: "feature.todo.enabled")
        // Another page.
        store.setStoredValue(false, forKeyNamed: "look.haptics")
        // What those who follow the option hear.
        var heard: [Bool] = []
        // Follow it.
        let subscription = store.onChange(of: SettingKey<Bool>("todo.showsDone", default: false)) { heard.append($0) }
        // The page of the to-do list.
        let page = ["todo.", "feature.todo."]
        // Only the option can go back.
        #expect(store.restorable(page) == ["todo.showsDone"])
        // Do it.
        store.restoreDefaults(page)
        // Nothing left to restore.
        #expect(store.restorable(page) == [])
        // Those who follow the option know.
        #expect(heard == [false])
        // The rest is as it was.
        #expect(store.defaults.string(forKey: "todo.items") == "milk")
        // On.
        #expect(store.defaults.bool(forKey: "feature.todo.enabled"))
        // Untouched.
        #expect(store.defaults.object(forKey: "look.haptics") as? Bool == false)
        // Stop following.
        subscription.cancel()
    }
}
