// AppKit provides a window that's never shown.
import AppKit
// Foundation provides NotificationCenter and URL.
import Foundation
// NotchUI provides the motion system.
import NotchUI
// Observation provides withObservationTracking.
import Observation
// SwiftUI provides Text for the test tab.
import SwiftUI
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides the lock.
import os

// The module under test.
@testable import NotchKit

/// A permission only the tests use.
extension Permission {
    /// Stands in for any permission a real feature might need.
    static let testOnly = Permission("test-only")
}

/// A permission state the tests can change while the center checks it off the main actor.
actor FakePermissionState {
    /// The state the fake check reports.
    var state: PermissionState = .denied

    /// Changes the reported state.
    /// - Parameter newState: The state to report from now on.
    func set(_ newState: PermissionState) {
        // Store it.
        state = newState
    }
}

/// A well-behaved feature that holds one of every common resource while running.
@MainActor
final class CleanTestFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "test.clean"
    /// Anywhere.
    static let group: FeatureGroup = .code
    /// A one-row Settings page, to check feature pages get registered.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The switch and nothing else.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: "Clean", systemImage: "checkmark",
            order: FeatureSettingsPages.order, rows: [context.enabledRow()])
    }
    /// Display name.
    static let displayName = "Clean"
    /// The context the registry gave us.
    let context: FeatureContext

    /// Stores the context.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Adds an observer, a timer, a task and a tab.
    func start() async throws {
        // An observer on a private center, so nothing else can trigger it.
        context.resources.observe(Notification.Name("test.clean.ping"), in: testCenter) {}
        // A slow timer; it never fires during the test.
        context.resources.repeating(every: 3600) {}
        // A long-running task that waits until cancelled.
        context.resources.task {
            // Sleep "forever"; cancellation ends it.
            try? await Task.sleep(for: .seconds(3600))
        }
        // A tab in the island.
        context.addTab(IslandTab(id: "test.clean", title: "Clean", systemImage: "checkmark") { Text("Clean") })
    }

    /// Releases everything it acquired.
    func stop() async {
        // The ledger knows how to release each resource.
        context.resources.releaseAll()
    }
}

/// A buggy feature whose stop() forgets its observer.
@MainActor
final class LeakyTestFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "test.leaky"
    /// Anywhere.
    static let group: FeatureGroup = .code
    /// Display name.
    static let displayName = "Leaky"
    /// The context the registry gave us.
    let context: FeatureContext

    /// Stores the context.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Adds an observer.
    func start() async throws {
        // An observer that stop() will forget.
        context.resources.observe(Notification.Name("test.leaky.ping"), in: testCenter) {}
    }

    /// Forgets to release the observer.
    func stop() async {}
}

/// A feature that needs the test-only permission.
@MainActor
final class GatedTestFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "test.gated"
    /// Anywhere.
    static let group: FeatureGroup = .code
    /// Display name.
    static let displayName = "Gated"
    /// Needs the test-only permission.
    static let requiredPermissions: Set<Permission> = [.testOnly]

    /// Nothing to store.
    init(context: FeatureContext) {}

    /// Nothing to start.
    func start() async throws {}

    /// Nothing to stop.
    func stop() async {}
}

/// A feature that needs something the core doesn't know and says itself how to check it.
@MainActor
final class SelfReliantTestFeature: Feature {
    /// Stable key.
    static let id: FeatureID = "test.selfReliant"
    /// Anywhere.
    static let group: FeatureGroup = .code
    /// Display name.
    static let displayName = "Self-reliant"
    /// Its permission.
    static let own = Permission("test-own")
    /// How often somebody asked macOS for it.
    nonisolated static let asked = OSAllocatedUnfairLock(initialState: 0)
    /// Can't run without it.
    static let requiredPermissions: Set<Permission> = [own]
    /// It's always granted, once somebody checks.
    static let permissionDescriptors = [
        PermissionDescriptor(
            permission: own, title: "Own", reason: "Testing.", settingsURL: URL(fileURLWithPath: "/"),
            suggestsRestartAfterGrant: false, check: { .granted }, request: { asked.withLock { $0 += 1 } })
    ]
    /// The switch and the permission.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Two rows.
        SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "checkmark",
            order: FeatureSettingsPages.order,
            rows: [context.enabledRow()] + context.permissionRows([own], section: "Permission"))
    }

    /// Nothing to store.
    init(context: FeatureContext) {}

    /// Nothing to start.
    func start() async throws {}

    /// Nothing to stop.
    func stop() async {}
}

/// A private notification center so test observers never see real notifications.
@MainActor let testCenter = NotificationCenter()

/// Tests for the resource ledger and the registry's lifecycle checks.
@MainActor
@Suite("Feature lifecycle")
struct FeatureLifecycleTests {
    /// Releasing an observer really removes it from its center.
    @Test func ledgerRemovesObservers() {
        // An empty ledger.
        let ledger = ResourceLedger()
        // How many times the handler ran.
        var hits = 0
        // Observe a private notification.
        let token = ledger.observe(Notification.Name("ledger.ping"), in: testCenter) { hits += 1 }
        // Post it once.
        testCenter.post(name: Notification.Name("ledger.ping"), object: nil)
        // The handler ran.
        #expect(hits == 1)
        // The ledger counts one observer.
        #expect(ledger.count(of: .observer) == 1)
        // Release it.
        ledger.release(token)
        // Post again.
        testCenter.post(name: Notification.Name("ledger.ping"), object: nil)
        // The handler didn't run again.
        #expect(hits == 1)
        // Nothing is held.
        #expect(ledger.isEmpty)
    }

    /// Released tasks are cancelled; tasks that finish on their own drop out of the ledger.
    @Test func ledgerCancelsAndForgetsTasks() async {
        // An empty ledger.
        let ledger = ResourceLedger()
        // A task that finishes immediately.
        ledger.task {}
        // Give it a moment to run.
        try? await Task.sleep(for: .milliseconds(50))
        // It removed itself.
        #expect(ledger.count(of: .task) == 0)
        // A task that would run for an hour.
        ledger.task {
            // Sleep until cancelled.
            try? await Task.sleep(for: .seconds(3600))
        }
        // It's held.
        #expect(ledger.count(of: .task) == 1)
        // Release everything.
        ledger.releaseAll()
        // Nothing is held.
        #expect(ledger.isEmpty)
    }

    /// Release order is newest first.
    @Test func ledgerReleasesNewestFirst() {
        // An empty ledger.
        let ledger = ResourceLedger()
        // The order releases ran in.
        var order: [Int] = []
        // Track three resources.
        for number in 1...3 {
            // Each records its number when released.
            ledger.track(.registration) { order.append(number) }
        }
        // Release all.
        ledger.releaseAll()
        // Newest first.
        #expect(order == [3, 2, 1])
    }

    /// Features that declare a Settings page get one; the others don't.
    @Test func featurePagesAreRegistered() throws {
        // Shared services over a private defaults suite.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // A registry with a feature that has a page and one that doesn't.
        let registry = FeatureRegistry(
            featureTypes: [CleanTestFeature.self, LeakyTestFeature.self], settings: settings,
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // Island services for the context.
        let island = IslandServices(
            settings: settings, motion: MotionSystem(readSystemReduceMotion: { false }), tabs: TabRegistry(),
            buttons: HeaderButtonRegistry(), status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // Build the pages.
        let pages = FeatureSettingsPages.pages(
            registry: registry, settings: settings, permissions: PermissionsCenter(), island: island)
        // Only the clean feature's.
        #expect(pages.map(\.id) == ["feature.test.clean"])
        // Its switch row comes first.
        #expect(pages.first?.rows.first?.id == "enabled")
    }

    /// A feature page's permission rows list only permissions the app knows how to explain.
    @Test func permissionRowsSkipUnknownPermissions() throws {
        // Shared services over a private defaults suite.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // A center that knows Accessibility, Input Monitoring and Full Disk Access.
        let permissions = PermissionsCenter()
        // Register them.
        permissions.registerCoreDescriptors()
        // A registry for the context.
        let registry = FeatureRegistry(
            featureTypes: [CleanTestFeature.self], settings: settings, permissions: permissions, tabs: TabRegistry())
        // Island services for the context.
        let island = IslandServices(
            settings: settings, motion: MotionSystem(readSystemReduceMotion: { false }), tabs: TabRegistry(),
            buttons: HeaderButtonRegistry(), status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // The page context.
        let context = FeatureSettingsContext(
            settings: settings, permissions: permissions, island: island, registry: registry,
            type: CleanTestFeature.self)
        // Two known permissions and one nobody registered.
        let rows = context.permissionRows(
            [.accessibility, Permission("inputMonitoring"), Permission("test.unknown")], section: "Permission")
        // One row per known permission, in order.
        #expect(rows.map(\.id) == ["permission.accessibility", "permission.inputMonitoring"])
        // All under the given heading.
        #expect(rows.allSatisfy { $0.section == "Permission" })
    }

    /// A clean feature holds resources while running and none after the registry stops it.
    @Test func registryStartsAndStopsCleanly() async throws {
        // Shared services over a private defaults suite.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // An empty permissions center.
        let permissions = PermissionsCenter()
        // An empty tab registry.
        let tabs = TabRegistry()
        // A registry managing only the clean feature.
        let registry = FeatureRegistry(
            featureTypes: [CleanTestFeature.self], settings: settings, permissions: permissions, tabs: tabs)
        // Off by default, so nothing runs yet.
        await registry.start()
        // Not running.
        #expect(registry.status(of: CleanTestFeature.id) == .off)
        // Turn it on.
        await registry.setEnabled(true, for: CleanTestFeature.self)
        // Running.
        #expect(registry.status(of: CleanTestFeature.id) == .running)
        // Its tab is visible.
        #expect(tabs.tabs.map(\.id) == ["test.clean"])
        // Grab its ledger while it runs.
        let feature = try #require(registry.instance(of: CleanTestFeature.id) as? CleanTestFeature)
        // It holds an observer, a timer, a task and a tab registration.
        #expect(feature.context.resources.summary == [.observer: 1, .timer: 1, .task: 1, .registration: 1])
        // Turn it off.
        await registry.setEnabled(false, for: CleanTestFeature.self)
        // Off again.
        #expect(registry.status(of: CleanTestFeature.id) == .off)
        // It holds nothing.
        #expect(feature.context.resources.isEmpty)
        // No leak was reported.
        #expect(registry.leaks[CleanTestFeature.id] == nil)
        // Its tab is gone.
        #expect(tabs.tabs.isEmpty)
        // The instance was released.
        #expect(registry.instance(of: CleanTestFeature.id) == nil)
        // It was switched off, so the app isn't quitting.
        #expect(!feature.context.isQuitting)
        // On once more.
        await registry.setEnabled(true, for: CleanTestFeature.self)
        // The new instance.
        let last = try #require(registry.instance(of: CleanTestFeature.id) as? CleanTestFeature)
        // The app quits.
        await registry.stopAll()
        // This time the feature could tell.
        #expect(last.context.isQuitting && last.context.resources.isEmpty)
    }

    /// A feature that leaks is reported, and the registry releases the leak for it.
    @Test func registryCatchesLeaks() async throws {
        // Shared services over a private defaults suite.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // A registry managing only the leaky feature.
        let registry = FeatureRegistry(
            featureTypes: [LeakyTestFeature.self], settings: settings, permissions: PermissionsCenter(),
            tabs: TabRegistry())
        // Turn it on.
        await registry.setEnabled(true, for: LeakyTestFeature.self)
        // Grab its ledger while it runs.
        let feature = try #require(registry.instance(of: LeakyTestFeature.id) as? LeakyTestFeature)
        // Turn it off; its stop() forgets the observer.
        await registry.setEnabled(false, for: LeakyTestFeature.self)
        // The leak was reported.
        #expect(registry.leaks[LeakyTestFeature.id] == [.observer: 1])
        // And cleaned up anyway.
        #expect(feature.context.resources.isEmpty)
    }

    /// A feature waits for its permission and starts once it's granted.
    @Test func registryWaitsForPermissions() async throws {
        // Shared services over a private defaults suite.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // The fake permission's state, starting denied.
        let fake = FakePermissionState()
        // A center with the fake permission registered.
        let permissions = PermissionsCenter()
        // Register a descriptor whose check reads the fake.
        permissions.register(
            PermissionDescriptor(
                permission: .testOnly, title: "Test", reason: "Testing.",
                settingsURL: URL(fileURLWithPath: "/"), suggestsRestartAfterGrant: false,
                check: { await fake.state }, request: {}))
        // Learn the initial (denied) state.
        await permissions.refresh()
        // A registry managing only the gated feature.
        let registry = FeatureRegistry(
            featureTypes: [GatedTestFeature.self], settings: settings, permissions: permissions, tabs: TabRegistry())
        // Start listening for permission changes.
        await registry.start()
        // Turn it on.
        await registry.setEnabled(true, for: GatedTestFeature.self)
        // It waits for the permission.
        #expect(registry.status(of: GatedTestFeature.id) == .needsPermission([.testOnly]))
        // The user grants it.
        await fake.set(.granted)
        // The center notices on its next check.
        await permissions.refresh()
        // Reconcile directly, so the test doesn't depend on when the change handler's task runs.
        await registry.reconcile()
        // Now it runs.
        #expect(registry.status(of: GatedTestFeature.id) == .running)
        // Clean up.
        await registry.stopAll()
    }

    /// What a feature's page reads and changes.
    /// - Parameters:
    ///   - type: The feature.
    ///   - registry: Starts and stops it.
    ///   - settings: The settings.
    ///   - permissions: The permissions.
    private static func pageContext(
        _ type: any Feature.Type, _ registry: FeatureRegistry, _ settings: SettingsStore,
        _ permissions: PermissionsCenter
    ) -> FeatureSettingsContext {
        // Island services, which these pages don't use.
        let island = IslandServices(
            settings: settings, motion: MotionSystem(readSystemReduceMotion: { false }), tabs: TabRegistry(),
            buttons: HeaderButtonRegistry(), status: StatusRegistry(), actions: IslandActions(openSettings: { _ in }))
        // Together.
        return FeatureSettingsContext(
            settings: settings, permissions: permissions, island: island, registry: registry, type: type)
    }

    /// While a feature is off, its permission is checked once somebody looks at the row for it. Otherwise the row
    /// couldn't say how things stand, and its button would do nothing.
    @Test func permissionRowWorksWhileOff() async throws {
        // Shared services over a private defaults suite.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // A center that knows nothing.
        let permissions = PermissionsCenter()
        // The feature stays off.
        let registry = FeatureRegistry(
            featureTypes: [SelfReliantTestFeature.self], settings: settings, permissions: permissions,
            tabs: TabRegistry())
        // Its page.
        let page = SelfReliantTestFeature.settingsPage(
            Self.pageContext(SelfReliantTestFeature.self, registry, settings, permissions))
        // The permission's row.
        let row = try #require(page?.rows.last)
        // Nobody has looked yet.
        #expect(permissions.descriptors.isEmpty)
        // A window that's never shown.
        let window = NSWindow(
            contentRect: CGRect(x: -20_000, y: -20_000, width: 400, height: 300), styleMask: [.borderless],
            backing: .buffered, defer: false)
        // Ours to release.
        window.isReleasedWhenClosed = false
        // The row in it.
        let host = NSHostingView(rootView: row.content())
        // Now somebody looks.
        window.contentView = host
        // The first look takes a moment, longer on a busy Mac.
        for _ in 0..<500 where permissions.state(of: SelfReliantTestFeature.own) != .granted {
            // Drawn.
            host.layoutSubtreeIfNeeded()
            // And whatever follows.
            try await Task.sleep(for: .milliseconds(10))
        }
        // Known and checked.
        #expect(permissions.state(of: SelfReliantTestFeature.own) == .granted)
        // Done with it.
        window.close()
    }

    /// A permission that only the feature knows is checked before the registry decides, without anybody opening
    /// Settings and without asking macOS. While the feature is off, nobody hears of it.
    @Test func registryLearnsPermissionsFromFeatures() async throws {
        // Shared services over a private defaults suite.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // A center that knows nothing.
        let permissions = PermissionsCenter()
        // The registry.
        let registry = FeatureRegistry(
            featureTypes: [SelfReliantTestFeature.self], settings: settings, permissions: permissions,
            tabs: TabRegistry())
        // The feature is off.
        await registry.start()
        // So nothing was added, and the center has nothing more to check.
        #expect(!registry.registerPermissions() && permissions.descriptors.isEmpty)
        // Its page still says what it will need.
        let context = Self.pageContext(SelfReliantTestFeature.self, registry, settings, permissions)
        // Both rows.
        #expect(
            SelfReliantTestFeature.settingsPage(context)?.rows.map(\.id) == ["enabled", "permission.test-own"])
        // Building the page adds nothing either.
        #expect(permissions.descriptors.isEmpty)
        // Whether the page would be drawn again.
        let isRedrawn = OSAllocatedUnfairLock(initialState: false)
        // It reads whether the feature runs.
        withObservationTracking {
            // Not yet.
            #expect(context.running == nil)
        } onChange: {
            // Something happened.
            isRedrawn.withLock { $0 = true }
        }
        // Switched on.
        await registry.setEnabled(true, for: SelfReliantTestFeature.self)
        // Known, checked and running.
        #expect(permissions.state(of: SelfReliantTestFeature.own) == .granted)
        // The page has it, and noticed by itself.
        #expect(context.running is SelfReliantTestFeature && isRedrawn.withLock { $0 })
        // Nothing is added twice.
        #expect(!registry.registerPermissions() && permissions.descriptors.count == 1)
        // macOS wasn't asked.
        #expect(SelfReliantTestFeature.asked.withLock { $0 } == 0)
        // Clean up.
        await registry.stopAll()
    }
}
