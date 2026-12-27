// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import FaceUnlock
// The umbrella, which knows every feature.
@testable import Features
// The registry, the permissions and the pages.
@testable import NotchKit

/// What features need from macOS is known before anybody decides whether they may run, starting from a
/// permission center that knows nothing.
@MainActor
@Suite("Needed permissions", .serialized)
struct FaceUnlockPermissionTests {
    /// Whatever a feature can't run without is known before the first check. Otherwise the feature would wait
    /// for it forever, and Settings couldn't ask for it.
    @Test func everyNeededPermissionIsKnown() {
        // Each feature alone, so that none is helped by another.
        for type in BuiltInFeatures.all() {
            // Only this one is on.
            let launch = MadeUpLaunch([type])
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
        let launch = MadeUpLaunch([FaceUnlockFeature.self])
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
        let launch = MadeUpLaunch([FaceUnlockFeature.self])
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
