// Foundation provides dates.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Notes what the updater was asked instead of starting it.
@MainActor
final class FakeUpdater: UpdaterStarting {
    /// Whether the build has a key.
    var isSetUp = true
    /// Each start's arguments.
    var starts: [[String]] = []

    /// Noted.
    func start(arguments: [String]) { starts.append(arguments) }
}

/// Tests for when updates are looked for and what the updater is told (APP-07).
@MainActor
@Suite("Updates")
struct UpdateTests {
    /// The updater hears about each switch.
    @Test func argumentsFollowSettings() throws {
        // Empty settings.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // Noted.
        let updater = FakeUpdater()
        // The app speaks German.
        let updates = UpdateController(settings: settings, updater: updater, language: { "de" })
        // By hand, with everything off.
        updates.checkNow()
        // Only the language.
        #expect(updater.starts == [["-AppleLanguages", "(de)"]])
        // Betas.
        settings[UpdateSettings.includesBetas] = true
        // Without asking.
        settings[UpdateSettings.installsByItself] = true
        // All of them.
        #expect(updates.arguments(isQuiet: true).prefix(3) == ["--quiet", "--betas", "--automatic"])
    }

    /// Nothing asks the network until the user turns it on, and never in a build without a key.
    @Test func quietUntilTurnedOn() throws {
        // Empty settings.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // Noted.
        let updater = FakeUpdater()
        // The usual language.
        let updates = UpdateController(settings: settings, updater: updater)
        // As at launch.
        updates.start()
        // Off, so nothing waits.
        #expect(!updates.isWaiting && updater.starts.isEmpty)
        // On.
        settings[UpdateSettings.checksDaily] = true
        // Waits for the first check.
        #expect(updates.isWaiting)
        // Off again.
        settings[UpdateSettings.checksDaily] = false
        // Nothing waits.
        #expect(!updates.isWaiting)
        // A build without a key.
        updater.isSetUp = false
        // On.
        settings[UpdateSettings.checksDaily] = true
        // Its controller.
        let other = UpdateController(settings: settings, updater: updater)
        // As at launch.
        other.start()
        // By hand.
        other.checkNow()
        // Nothing at all.
        #expect(!other.isWaiting && updater.starts.isEmpty)
        // Over.
        updates.stop()
    }

    /// The next check is a day after the last one, and a check that's overdue doesn't wait for a day.
    @Test func nextCheckIsPlanned() throws {
        // A day.
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // The last check, and how long the next one is away.
        for (last, wait) in [(nil, 60), (-3600, 82_800), (-200_000, 60), (5000, 60)] as [(Double?, Double)] {
            // Turned on.
            let settings = SettingsStore(defaults: try makeTestDefaults())
            // Daily.
            settings[UpdateSettings.checksDaily] = true
            // As Sparkle writes it.
            if let last { settings.defaults.set(now + last, forKey: UpdateController.lastCheckKey) }
            // Its controller.
            let updates = UpdateController(settings: settings, updater: FakeUpdater(), now: { now })
            // The same.
            #expect(updates.wait(until: now) == wait)
        }
    }
}
