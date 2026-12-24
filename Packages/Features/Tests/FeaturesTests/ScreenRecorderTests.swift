import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import SystemBridge
import Testing

@testable import ScreenRecorder

/// The recorder's start, stop and saving.
@MainActor
@Suite("Screen recorder")
struct ScreenRecorderTests {
    /// A recording starts on the picked area, stops, and lands in the folder under the pattern's name.
    @Test func recordsAndSaves() async throws {
        // A world.
        let (feature, recorder, folder) = try make()
        // Started.
        try await feature.start()
        // Record an area.
        await feature.startRecording(.area)
        // Running.
        #expect(feature.model.isRecording)
        // The picked area with the default options.
        #expect(recorder.started.first?.0 == CGRect(x: 10, y: 20, width: 300, height: 200))
        // 60 frames a second, no sound.
        #expect(recorder.started.first?.1 == ScreenRecordingOptions(frameRate: 60))
        // Stop.
        await feature.finishRecording()
        // Not running.
        #expect(!feature.model.isRecording)
        // Saved under the pattern.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Clip 1.mov"])
        // Shown in the tab.
        #expect(feature.model.lastFile?.lastPathComponent == "Clip 1.mov")
        // Stopped.
        await feature.stop()
    }

    /// Stopping the feature mid-recording saves the recording.
    @Test func stoppingTheFeatureSaves() async throws {
        // A world.
        let (feature, _, folder) = try make()
        // Started.
        try await feature.start()
        // Recording.
        await feature.startRecording(.screen)
        // Feature off.
        await feature.stop()
        // Saved, not lost.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
        // Everything released.
        #expect(feature.context.resources.isEmpty)
    }

    /// Without Screen Recording nothing starts and the tab says why.
    @Test func withoutPermission() async throws {
        // Not allowed.
        let (feature, recorder, _) = try make(allowed: false)
        // Started.
        try await feature.start()
        // Try.
        await feature.startRecording(.area)
        // Nothing.
        #expect(recorder.started.isEmpty && !feature.model.isRecording)
        // Explained.
        #expect(!feature.model.allowed && feature.model.problem != nil)
        // Stopped.
        await feature.stop()
    }

    /// Builds the feature with stand-ins.
    /// - Parameter allowed: Whether Screen Recording counts as granted.
    private func make(allowed: Bool = true) throws -> (ScreenRecorderFeature, MemoryScreenRecorder, URL) {
        // The saving folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Made.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // The scratch folder.
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent(
            UUID().uuidString, isDirectory: true)
        // Made.
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        // Settings of its own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // Saved there.
        settings.set(folder.path, for: CaptureSettings.folder)
        // A fixed name.
        settings.set("Clip {n}", for: CaptureSettings.recordingPattern)
        // The stand-in recorder.
        let recorder = MemoryScreenRecorder(allowed: allowed)
        // The context.
        let context = FeatureContext(
            featureID: ScreenRecorderFeature.id, settings: settings, permissions: PermissionsCenter(),
            tabs: TabRegistry())
        // The world.
        let environment = ScreenRecorderEnvironment(
            recorder: recorder, pick: { _ in .area(CGRect(x: 10, y: 20, width: 300, height: 200)) },
            now: { Date(timeIntervalSince1970: 0) }, frontApp: { "Test" }, scratchFolder: scratch)
        // Built.
        return (ScreenRecorderFeature(context: context, environment: environment), recorder, folder)
    }
}
