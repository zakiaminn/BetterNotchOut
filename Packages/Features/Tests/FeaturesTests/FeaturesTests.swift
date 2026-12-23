// Foundation provides UserDefaults.
import Foundation
// NotchKit provides the registry, context and services.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The umbrella under test.
@testable import Features

/// Checks that apply to every feature in the app, so a new feature is tested the moment its
/// folder exists.
///
/// One test at a time: both start the real features, and some of those listen at a fixed place.
@MainActor
@Suite("Built-in features", .serialized)
struct FeaturesTests {
    /// Makes the empty home folder that features get outside the app; everyone's Mac has one.
    init() throws {
        // Temporary, never the real one.
        try FileManager.default.createDirectory(at: UserHome.directory, withIntermediateDirectories: true)
    }

    /// A throwaway defaults domain, so tests never touch real settings.
    /// - Parameter name: A per-test suffix.
    func makeDefaults(_ name: String) -> UserDefaults {
        // A unique suite name.
        let suiteName = "FeaturesTests.\(name).\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Hand it back.
        return defaults
    }

    /// The sample feature is found without being listed anywhere.
    @Test func discoversSample() {
        // Every discovered ID.
        let ids = BuiltInFeatures.all().map { $0.id.rawValue }
        // The sample is among them.
        #expect(ids.contains("sample"))
    }

    /// IDs are unique and every feature has a name.
    @Test func featuresAreWellFormed() {
        // Every discovered type.
        let types = BuiltInFeatures.all()
        // No duplicates.
        #expect(Set(types.map { $0.id }).count == types.count)
        // Every feature has a display name.
        #expect(types.allSatisfy { !$0.displayName.isEmpty })
    }

    /// Each feature, started and stopped directly, leaves nothing in its ledger:
    /// no timers, observers, tasks, taps, windows or registrations.
    @Test func everyFeatureCleansUpAfterStop() async throws {
        // Walk every feature.
        for type in BuiltInFeatures.all() {
            // Fresh services for each.
            let context = FeatureContext(
                featureID: type.id, settings: SettingsStore(defaults: makeDefaults(type.id.rawValue)),
                permissions: PermissionsCenter(), tabs: TabRegistry())
            // Make the feature.
            let feature = type.init(context: context)
            // Start it.
            try await feature.start()
            // Stop it.
            await feature.stop()
            // Nothing may remain.
            #expect(context.resources.isEmpty, "\(type.id) leaked \(context.resources.summary)")
        }
    }

    /// Switching each feature on and off through the registry reports no leaks and removes its tabs.
    @Test func registryTogglesEveryFeature() async {
        // Shared services.
        let settings = SettingsStore(defaults: makeDefaults("registry"))
        // An empty tab bar.
        let tabs = TabRegistry()
        // Features that need no permissions (the test can't grant real ones).
        let types = BuiltInFeatures.all().filter { $0.requiredPermissions.isEmpty }
        // The registry under test.
        let registry = FeatureRegistry(
            featureTypes: types, settings: settings, permissions: PermissionsCenter(), tabs: tabs)
        // Walk every feature.
        for type in types {
            // Switch it on.
            await registry.setEnabled(true, for: type)
            // It runs.
            #expect(registry.status(of: type.id) == .running)
            // Switch it off.
            await registry.setEnabled(false, for: type)
            // It's off.
            #expect(registry.status(of: type.id) == .off)
        }
        // Nothing leaked.
        #expect(registry.leaks.isEmpty)
        // Every tab is gone again.
        #expect(tabs.tabs.isEmpty)
    }
}
