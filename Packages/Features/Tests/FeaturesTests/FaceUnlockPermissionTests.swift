// Foundation provides URL.
import Foundation
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the motion the island's services carry.
import NotchUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides the lock.
import os

// The feature under test.
@testable import FaceUnlock
// The umbrella, which knows every feature.
@testable import Features
// The registry, the permissions and the pages.
@testable import NotchKit

/// Stands in for macOS: it knows what's allowed and counts how often it was asked. The real one is never asked.
private final class MadeUpMac: @unchecked Sendable {
    /// What's allowed, and what somebody asked for.
    private let state: OSAllocatedUnfairLock<(allowed: Set<Permission>, asked: [Permission])>

    /// A Mac where some things are allowed already.
    /// - Parameter allowed: Those.
    init(allowed: Set<Permission> = []) {
        // Nobody asked yet.
        state = OSAllocatedUnfairLock(initialState: (allowed, []))
    }

    /// What it was asked for, in order.
    var asked: [Permission] { state.withLock { $0.asked } }

    /// Answers for the permissions a center knows, and only for those: whatever isn't known stays unknown.
    /// - Parameter center: The center.
    @MainActor
    func answers(for center: PermissionsCenter) {
        // Each one it knows.
        for known in center.descriptors {
            // Its name.
            let permission = known.permission
            // The same, except for who's asked.
            center.register(
                PermissionDescriptor(
                    permission: permission, title: known.title, reason: known.reason, settingsURL: known.settingsURL,
                    suggestsRestartAfterGrant: known.suggestsRestartAfterGrant,
                    check: { [self] in state.withLock { $0.allowed.contains(permission) ? .granted : .unknown } },
                    request: { [self] in
                        // The user says yes.
                        state.withLock { state in
                            // Counted.
                            state.asked.append(permission)
                            // Allowed from now on.
                            state.allowed.insert(permission)
                        }
                    }))
        }
    }
}

/// What features need from macOS is known before anybody decides whether they may run, starting from a
/// permission center that knows nothing.
@MainActor
@Suite("Needed permissions", .serialized)
struct FaceUnlockPermissionTests {
    /// The app right after its start, with some features on.
    @MainActor
    private struct Launch {
        /// The settings.
        let settings = SettingsStore(defaults: MemoryDefaults())
        /// The permissions; empty until `begin()`.
        let permissions = PermissionsCenter()
        /// The features.
        let registry: FeatureRegistry

        /// Prepares a start.
        /// - Parameters:
        ///   - types: The features this app has.
        ///   - isOn: Whether they're switched on.
        init(_ types: [any Feature.Type], isOn: Bool = true) {
            // Only these.
            registry = FeatureRegistry(
                featureTypes: types, settings: settings, permissions: permissions, tabs: TabRegistry())
            // Switched on in an earlier run of the app.
            if isOn { for type in types { settings[FeatureRegistry.enabledKey(for: type)] = true } }
        }

        /// Everything the app does at its start until the first check of the permissions, in the same order.
        func begin() {
            // Accessibility and friends.
            permissions.registerCoreDescriptors()
            // And what the features that are on need.
            registry.registerPermissions()
        }

        /// The first check, then the features.
        /// - Parameter mac: Who answers.
        func finish(on mac: MadeUpMac) async {
            // Never the real one.
            mac.answers(for: permissions)
            // The first check.
            await permissions.refresh()
            // Whatever is on and may run.
            await registry.start()
        }

        /// The features' pages in Settings.
        var pages: [SettingsPage] {
            // The island's services.
            let island = IslandServices(
                settings: settings, motion: MotionSystem(), tabs: TabRegistry(), buttons: HeaderButtonRegistry(),
                status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
            // Built like the app does it.
            return FeatureSettingsPages.pages(
                registry: registry, settings: settings, permissions: permissions, island: island)
        }
    }

    /// Whatever a feature can't run without is known before the first check. Otherwise the feature would wait
    /// for it forever, and Settings couldn't ask for it.
    @Test func everyNeededPermissionIsKnown() {
        // Each feature alone, so that none is helped by another.
        for type in BuiltInFeatures.all() {
            // Only this one is on.
            let launch = Launch([type])
            // Up to the first check.
            launch.begin()
            // What the center couldn't check.
            let unknown = type.requiredPermissions.filter { launch.permissions.descriptor(for: $0) == nil }
            // Nothing.
            #expect(unknown.isEmpty, "\(type.id) needs \(unknown), which nobody can check or ask for")
        }
    }

    /// With everything allowed already, Face Unlock starts with the app. Nobody opens Settings or the mirror.
    @Test func startsWithTheApp() async throws {
        // Only Face Unlock.
        let launch = Launch([FaceUnlockFeature.self])
        // Both were allowed long ago.
        let mac = MadeUpMac(allowed: [.camera, .accessibility])
        // The app starts.
        launch.begin()
        // Checked, then started.
        await launch.finish(on: mac)
        // It runs.
        #expect(launch.registry.status(of: FaceUnlockFeature.id) == .running)
        // macOS wasn't asked for anything.
        #expect(mac.asked.isEmpty)
        // Done.
        await launch.registry.stopAll()
    }

    /// On a Mac that never asked for the camera, the page has a row that asks for it, and then Face Unlock can
    /// be set up. Camera Mirror has no part in it.
    @Test func pageAsksForTheCamera() async throws {
        // Only Face Unlock.
        let launch = Launch([FaceUnlockFeature.self])
        // Accessibility is allowed, the camera was never asked for.
        let mac = MadeUpMac(allowed: [.accessibility])
        // The app starts.
        launch.begin()
        // Settings.
        let page = try #require(launch.pages.first)
        // Checked, then started, as far as possible.
        await launch.finish(on: mac)
        // Both are there.
        #expect(
            page.rows.map(\.id).filter { $0.hasPrefix("permission.") }
                == ["permission.camera", "permission.accessibility"])
        // It waits for the camera, and nobody was asked.
        #expect(launch.registry.status(of: FaceUnlockFeature.id) == .needsPermission([.camera]))
        // Not once.
        #expect(mac.asked.isEmpty)
        // The row's button.
        await launch.permissions.request(.camera)
        // Now macOS was asked, for the camera only.
        #expect(mac.asked == [.camera])
        // The registry hears about it by itself; this only waits for it.
        await launch.registry.reconcile()
        // It runs.
        let feature = try #require(launch.registry.instance(of: FaceUnlockFeature.id) as? FaceUnlockFeature)
        // Ready to be set up.
        #expect(feature.model.state == .notSetUp)
        // Done.
        await launch.registry.stopAll()
    }
}
