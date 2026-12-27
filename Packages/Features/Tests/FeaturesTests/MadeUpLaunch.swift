// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the motion the island's services carry.
import NotchUI
// os provides the lock.
import os

// The registry, the permissions and the pages.
@testable import NotchKit

/// Stands in for macOS: it knows what's allowed and counts how often it was asked. The real one is never asked.
final class MadeUpMac: @unchecked Sendable {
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
                    keepsRefusalUntilRestart: known.keepsRefusalUntilRestart,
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

/// The app right after its start, with some features on.
@MainActor
struct MadeUpLaunch {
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
