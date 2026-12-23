// Foundation provides dates.
import Foundation
// NotchKit provides the settings, activities and call pieces.
import NotchKit
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing provides @Test and #expect.
import Testing

// The features under test.
@testable import CameraGuard
@testable import MeetingCalls

/// A meter a test turns.
@MainActor
final class MemoryMeter: MicrophoneMetering {
    /// Receives the level while it runs.
    var onLevel: (@MainActor (Double) -> Void)?

    /// Runs.
    func start(_ onLevel: @escaping @MainActor (Double) -> Void) {
        // Kept.
        self.onLevel = onLevel
    }

    /// Stops.
    func stop() {
        // Forgotten.
        onLevel = nil
    }
}

/// NOTI-05 and NOTI-06: meetings, cameras and microphones in use.
@MainActor
struct MeetingAndCameraTests {
    /// Zoom, recording.
    private static let zoom = MicrophoneUser(processID: 1, bundleID: "us.zoom.xos", name: "zoom.us")

    /// Everything a meeting test looks at.
    @MainActor private struct Rig {
        /// The feature.
        let feature: MeetingCallsFeature
        /// Its services.
        let harness: FeatureHarness
        /// Who records.
        let microphones: MemoryMicrophoneUse
        /// The call buttons.
        let control: MemoryCallControl
        /// The apps.
        let apps: MemoryAppDirectory
        /// The meter.
        let meter: MemoryMeter

        /// Whether the meeting is on the island.
        var isShown: Bool {
            // By ID.
            harness.context.isActivityPosted(id: MeetingCallsFeature.activityID)
        }
    }

    /// A started feature.
    /// - Parameters:
    ///   - granted: What's allowed.
    ///   - works: Whether apps have a button to leave.
    private func makeRig(granted: Set<Permission> = [], works: Bool = true) async throws -> Rig {
        // Answers.
        let permissions = await TestPermissions(granted: granted).center(knowing: [.microphone])
        // Services.
        let harness = FeatureHarness(MeetingCallsFeature.id, permissions: permissions)
        // Nobody records.
        let microphones = MemoryMicrophoneUse()
        // A button or none.
        let control = MemoryCallControl(works: works)
        // Apps.
        let apps = MemoryAppDirectory(["us.zoom.xos": "Zoom", "com.google.Chrome": "Chrome"])
        // Silent.
        let meter = MemoryMeter()
        // The feature.
        let feature = MeetingCallsFeature(
            context: harness.context,
            environment: MeetingCallsEnvironment(
                microphones: microphones, control: control, audio: MemoryAudioHardware(), apps: apps, meter: meter,
                windowTitles: { _ in ["Inbox", "Meet - abc-defg-hij"] }, settling: .milliseconds(20),
                leaving: .milliseconds(20), returning: 60))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(
            feature: feature, harness: harness, microphones: microphones, control: control, apps: apps, meter: meter)
    }

    /// A Zoom meeting comes, goes and comes back with the same clock.
    @Test func followsAMeeting() async throws {
        // Started.
        let rig = try await makeRig()
        // Zoom records.
        rig.microphones.list = [Self.zoom]
        // Shown.
        #expect(await rig.harness.eventually { rig.isShown })
        // Its app.
        #expect(rig.feature.meeting?.detail == "Zoom")
        // When it began.
        let start = rig.feature.meeting?.start
        // Muted in Zoom, which lets go of the microphone.
        rig.microphones.list = []
        // Gone.
        #expect(await rig.harness.eventually { !rig.isShown })
        // Back.
        rig.microphones.list = [Self.zoom]
        // Shown.
        #expect(await rig.harness.eventually { rig.isShown })
        // The same meeting.
        #expect(rig.feature.meeting?.start == start)
        // Left.
        rig.feature.meeting?.onHangUp()
        // In the app.
        #expect(await rig.harness.eventually { await rig.control.ended == [1] })
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(!rig.isShown && rig.harness.context.resources.isEmpty && rig.microphones.observerCount == 0)
    }

    /// A browser counts only while it plays too, and only if wanted; its window names the service.
    @Test func readsBrowsers() async throws {
        // Started.
        let rig = try await makeRig(works: false)
        // Dictation in a page.
        rig.microphones.list = [MicrophoneUser(processID: 2, bundleID: "com.google.Chrome")]
        // Long enough.
        try await Task.sleep(for: .milliseconds(80))
        // Not a meeting.
        #expect(!rig.isShown)
        // A meeting plays too.
        rig.microphones.list = [MicrophoneUser(processID: 2, bundleID: "com.google.Chrome", isPlaying: true)]
        // Shown.
        #expect(await rig.harness.eventually { rig.isShown })
        // By name.
        #expect(rig.feature.meeting?.title == "Google Meet" && rig.feature.meeting?.detail == "Chrome")
        // Nobody talks for a while: still one.
        rig.microphones.list = [MicrophoneUser(processID: 2, bundleID: "com.google.Chrome")]
        // Long enough.
        try await Task.sleep(for: .milliseconds(80))
        // Still there.
        #expect(rig.isShown)
        // No button in a page: the browser opens.
        rig.feature.meeting?.onHangUp()
        // Opened.
        #expect(await rig.harness.eventually { rig.apps.opened == ["com.google.Chrome"] })
        // No browsers.
        rig.harness.settings[MeetingCallsSettings.browsers] = false
        // Gone.
        #expect(await rig.harness.eventually { !rig.isShown })
        // Stopped.
        await rig.feature.stop()
    }

    /// Other apps and a call that's shown already don't count.
    @Test func leavesOthersAlone() async throws {
        // Started.
        let rig = try await makeRig()
        // A recorder.
        rig.microphones.list = [MicrophoneUser(processID: 3, bundleID: "com.apple.VoiceMemos", isPlaying: true)]
        // Long enough.
        try await Task.sleep(for: .milliseconds(80))
        // No meeting.
        #expect(!rig.isShown)
        // A call that rang is on the island.
        rig.harness.context.showActivity(
            OngoingCall(title: "Anna", detail: "Zoom", start: Date()).activity(id: OngoingCall.callActivityID))
        // In Zoom.
        rig.microphones.list = [Self.zoom]
        // Long enough.
        try await Task.sleep(for: .milliseconds(80))
        // Not twice.
        #expect(!rig.isShown)
        // Stopped.
        await rig.feature.stop()
    }

    /// The level is measured only when wanted and allowed.
    @Test func measuresTheLevel() async throws {
        // Allowed.
        let rig = try await makeRig(granted: [.microphone])
        // A meeting.
        rig.microphones.list = [Self.zoom]
        // Shown.
        #expect(await rig.harness.eventually { rig.isShown })
        // Not wanted.
        #expect(rig.meter.onLevel == nil)
        // Wanted.
        rig.harness.settings[MeetingCallsSettings.showsLevel] = true
        // A loud moment.
        rig.meter.onLevel?(0.6)
        // In steps.
        #expect(rig.feature.meeting?.level == 0.5)
        // Over.
        rig.microphones.list = []
        // The microphone is free.
        #expect(await rig.harness.eventually { rig.meter.onLevel == nil })
        // Stopped.
        await rig.feature.stop()
        // Loudness.
        #expect(RecorderMeter.level(-160) == 0 && RecorderMeter.level(-25) == 0.5 && RecorderMeter.level(0) == 1)
    }

    /// Window titles name the service.
    @Test func namesServices() {
        // Each one.
        for (title, service) in [
            // Meet.
            ("Meet - abc-defg-hij", MeetingService.meet), ("Team sync | Microsoft Teams", .teams),
            // Others.
            ("Zoom Meeting", .zoom), ("Huddle - Slack", .slack),
        ] {
            // Found.
            #expect(MeetingService(windowTitle: title) == service)
        }
        // Not one.
        #expect(MeetingService(windowTitle: "Meet the team") == nil)
    }

    /// A camera that turns on is said once and shown while it's on; ours isn't.
    @Test func guardsTheCamera() async throws {
        // Services.
        let harness = FeatureHarness(CameraGuardFeature.id)
        // One is on already.
        let cameras = MemoryCameraUse(["Display Camera"])
        // Nobody records.
        let microphones = MemoryMicrophoneUse()
        // Ours.
        let own = OwnCameraUse(grace: .milliseconds(30))
        // The feature.
        let feature = CameraGuardFeature(
            context: harness.context,
            environment: CameraGuardEnvironment(
                cameras: cameras, microphones: microphones, ownCamera: own, frontmost: { "Chat" },
                settling: .milliseconds(20)))
        // Both icons.
        harness.settings[CameraGuardSettings.showsMicrophone] = true
        // Started.
        try await feature.start()
        // No news, but shown.
        #expect(harness.said.isEmpty && harness.status.items.map(\.id) == [CameraGuardFeature.cameraID])
        // Off.
        cameras.list = []
        // Gone.
        #expect(await harness.eventually { harness.status.items.isEmpty })
        // On.
        cameras.list = ["FaceTime HD Camera"]
        // Said.
        #expect(await harness.eventually { harness.said == ["FaceTime HD Camera turned on · Chat is in front"] })
        // It must be seen.
        #expect(harness.popups.popups.last?.importance == .urgent)
        // Our mirror opens and closes meanwhile.
        own.begin()
        // Let go.
        own.end()
        // Long enough.
        try await Task.sleep(for: .milliseconds(100))
        // No second warning.
        #expect(harness.said.count == 1)
        // Off again.
        cameras.list = []
        // Gone.
        #expect(await harness.eventually { harness.status.items.isEmpty })
        // Only ours.
        own.begin()
        // On.
        cameras.list = ["FaceTime HD Camera"]
        // Long enough.
        try await Task.sleep(for: .milliseconds(60))
        // Neither said nor shown.
        #expect(harness.said.count == 1 && harness.status.items.isEmpty)
        // Someone records.
        microphones.list = [MicrophoneUser(processID: 4, bundleID: "com.example.memo", name: "Memo")]
        // Shown.
        #expect(await harness.eventually { harness.status.items.map(\.id) == [CameraGuardFeature.microphoneID] })
        // Not wanted.
        harness.settings[CameraGuardSettings.showsMicrophone] = false
        // Gone.
        #expect(harness.status.items.isEmpty)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
        // Nobody watches.
        #expect(cameras.observerCount == 0 && microphones.observerCount == 0)
    }
}
