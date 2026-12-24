import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import QuartzCore
import Testing

@testable import CameraMirror

/// The mirror's camera runs only while the tab shows, and only when allowed.
@MainActor
@Suite("Camera mirror")
struct CameraMirrorTests {
    /// The camera follows the tab and stops with the feature.
    @Test func runsOnlyWhileShown() async throws {
        // A stand-in camera.
        let camera = FakeCamera()
        // The feature.
        let feature = make(camera: camera)
        // Started.
        try await feature.start()
        // Allowed.
        fakePermission(feature, granted: true)
        // Off until the tab shows.
        #expect(camera.starts == 0 && !feature.model.isRunning)
        // Shown.
        feature.tabShown()
        // Wait for the start.
        for _ in 0..<100 where !feature.model.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        // On.
        #expect(camera.starts == 1 && feature.model.isRunning)
        // Hidden.
        feature.tabHidden()
        // Off.
        #expect(camera.stops == 1 && !feature.model.isRunning)
        // Shown again, then the feature stops.
        feature.tabShown()
        // Wait for the start.
        for _ in 0..<100 where !feature.model.isRunning { try await Task.sleep(for: .milliseconds(5)) }
        // Stopped.
        await feature.stop()
        // Off again.
        #expect(camera.stops == 2 && !feature.model.isRunning)
    }

    /// Without permission the camera never starts.
    @Test func needsPermission() async throws {
        // A stand-in camera.
        let camera = FakeCamera()
        // The feature.
        let feature = make(camera: camera)
        // Started.
        try await feature.start()
        // Not allowed.
        fakePermission(feature, granted: false)
        // Shown.
        feature.tabShown()
        // A moment.
        try await Task.sleep(for: .milliseconds(20))
        // Never started.
        #expect(camera.starts == 0 && feature.model.permission != .granted)
        // Stopped.
        await feature.stop()
    }

    /// Builds the feature.
    /// - Parameter camera: The camera.
    private func make(camera: FakeCamera) -> CameraMirrorFeature {
        // A permissions center.
        let permissions = PermissionsCenter()
        // Settings of their own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // The context.
        let context = FeatureContext(
            featureID: CameraMirrorFeature.id, settings: settings, permissions: permissions, tabs: TabRegistry())
        // Built.
        return CameraMirrorFeature(context: context, camera: camera)
    }

    /// Replaces the camera permission (after `start` registers the real one) with one that never prompts.
    /// - Parameters:
    ///   - feature: The started feature.
    ///   - granted: Whether the camera counts as allowed.
    private func fakePermission(_ feature: CameraMirrorFeature, granted: Bool) {
        // Answers as told.
        feature.context.permissions.register(
            PermissionDescriptor(
                permission: .camera, title: "Camera", reason: "Test", settingsURL: URL(fileURLWithPath: "/"),
                suggestsRestartAfterGrant: false, check: { granted ? .granted : .denied }, request: {}))
    }
}

/// A camera that counts starts and stops.
@MainActor
private final class FakeCamera: MirrorCamera {
    /// A plain layer.
    let previewLayer = CALayer()
    /// Starts so far.
    var starts = 0
    /// Stops so far.
    var stops = 0

    /// Counts a start.
    func start() async -> Bool {
        // Counted.
        starts += 1
        // On.
        return true
    }

    /// Counts a stop.
    func stop() {
        // Counted.
        stops += 1
    }
}
