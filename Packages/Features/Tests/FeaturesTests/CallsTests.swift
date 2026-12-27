// Foundation provides dates and data.
import Foundation
// NotchKit provides the settings, activities and call pieces.
import NotchKit
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import Calls

/// NOTI-03: calls on the island.
@MainActor
struct CallsTests {
    /// Everything a test looks at.
    @MainActor private struct Rig {
        /// The feature.
        let feature: CallsFeature
        /// Its services.
        let harness: FeatureHarness
        /// macOS's banners.
        let banners: MemoryNotificationBanners
        /// Who records.
        let microphones: MemoryMicrophoneUse
        /// The call buttons.
        let control: MemoryCallControl
        /// The microphones.
        let audio: MemoryAudioHardware
        /// The apps.
        let apps: MemoryAppDirectory
        /// Claimed banners.
        let claims: BannerClaims

        /// The IDs of the activities on the island.
        var shown: [String] {
            // In order.
            harness.activities.activities.map(\.id)
        }
    }

    /// A FaceTime banner that rings.
    private static let ringing = ScreenBanner(
        id: "call", appName: "FaceTime", title: "+1 555 010 0199", subtitle: "", body: "FaceTime Video",
        staysUntilAnswered: true,
        actions: [BannerAction(id: "a", title: "Accept"), BannerAction(id: "d", title: "Decline")])

    /// A started feature.
    /// - Parameters:
    ///   - works: Whether apps have a button to hang up.
    ///   - connecting: How long an answered call may take.
    ///   - people: The contacts; Anna unless a test says otherwise.
    private func makeRig(
        works: Bool = true, connecting: Duration = .seconds(60),
        people: any PersonFinding = MemoryPersonFinder(["+1 555 010 0199": Person(name: "Anna Example")])
    ) async throws -> Rig {
        // Allowed.
        let permissions = await TestPermissions(granted: [.accessibility]).center(knowing: [.accessibility])
        // Services.
        let harness = FeatureHarness(CallsFeature.id, permissions: permissions)
        // The doubles.
        let banners = MemoryNotificationBanners()
        // Nobody records.
        let microphones = MemoryMicrophoneUse()
        // A button or none.
        let control = MemoryCallControl(works: works)
        // One microphone with a mute switch.
        let audio = MemoryAudioHardware(devices: [
            AudioDevice(id: 1, uid: "mic", name: "Mic", hasOutput: false, hasInput: true, transport: .builtIn)
        ])
        // On.
        audio.mutes[.init(1, .input)] = false
        // Apps.
        let apps = MemoryAppDirectory(["com.apple.FaceTime": "FaceTime", "com.apple.finder": "Finder"])
        // Runs.
        apps.processes["com.apple.FaceTime"] = 70
        // Nobody else's.
        let claims = BannerClaims()
        // The feature.
        let feature = CallsFeature(
            context: harness.context,
            environment: CallsEnvironment(
                banners: banners, microphones: microphones, control: control, audio: audio,
                people: people, apps: apps, claims: claims, connecting: connecting, hangingUp: .milliseconds(30)))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(
            feature: feature, harness: harness, banners: banners, microphones: microphones, control: control,
            audio: audio, apps: apps, claims: claims)
    }

    /// Only call apps with both answers ring: AirDrop asks alike.
    @Test func readsCalls() {
        // The apps here.
        let reader = CallBanners(apps: MemoryAppDirectory(["net.whatsapp.WhatsApp": "Anrufe"]))
        // The call.
        let call = reader.call(in: Self.ringing, bundleID: "com.apple.FaceTime")
        // Read.
        #expect(call?.caller == "+1 555 010 0199" && call?.kind == "FaceTime Video")
        // Its buttons.
        #expect(call?.accept.id == "a" && call?.decline.id == "d")
        // The same answers from AirDrop.
        let airDrop = ScreenBanner(id: "1", appName: "AirDrop", title: "Photo", actions: Self.ringing.actions)
        // Not a call.
        #expect(!reader.isCall(airDrop))
        // A missed call has other buttons.
        let missed = ScreenBanner(
            id: "2", appName: "FaceTime", title: "Anna", actions: [BannerAction(id: "c", title: "Call Back")])
        // Not a call.
        #expect(!reader.isCall(missed))
        // The user's language, by the app's own name.
        let german = ScreenBanner(
            id: "3", appName: "Anrufe", title: "Anna",
            actions: [BannerAction(id: "x", title: "Ablehnen"), BannerAction(id: "y", title: "Annehmen")])
        // A call.
        #expect(reader.call(in: german)?.accept.id == "y")
    }

    /// Ring, answer, mute, hang up.
    @Test func followsACall() async throws {
        // Started.
        let rig = try await makeRig()
        // Watching.
        #expect(await rig.harness.eventually { await rig.banners.rules.count == 1 })
        // Mirroring leaves it to us.
        #expect(rig.claims.isClaimed(Self.ringing))
        // It rings.
        await rig.banners.show([Self.ringing])
        // On top, with buttons.
        #expect(rig.shown == [CallsFeature.ringingID])
        // Above everything.
        let activity = rig.harness.activities.activity(id: CallsFeature.ringingID)
        // Clickable.
        #expect(activity?.takesClicks == true && activity?.priority == .incomingCall)
        // The call.
        let call = try #require(rig.feature.ringing)
        // Contacts answers a moment later.
        #expect(
            await rig.harness.eventually {
                // Answered with the name.
                rig.feature.callerName == "Anna Example"
            })
        // Answered.
        rig.feature.answer(call, accepting: true)
        // Shown as going on.
        #expect(rig.shown == [OngoingCall.callActivityID] && rig.feature.ongoing?.title == "Anna Example")
        // Pressed.
        #expect(await rig.harness.eventually { await rig.banners.done.contains("perform a on call") })
        // Its banner lingers: no second ring.
        await rig.banners.show([Self.ringing])
        // Only the call.
        #expect(rig.shown == [OngoingCall.callActivityID])
        // Gone.
        await rig.banners.show([])
        // It connects, through Apple's background process.
        rig.microphones.list = [MicrophoneUser(processID: 9, bundleID: "com.apple.avconferenced", isPlaying: true)]
        // Muted.
        rig.feature.ongoing?.onMute()
        // Every microphone.
        #expect(rig.audio.mutes[.init(1, .input)] == true && rig.feature.ongoing?.isMuted == true)
        // Connected by now.
        try await Task.sleep(for: .milliseconds(400))
        // Hung up.
        rig.feature.ongoing?.onHangUp()
        // Gone.
        #expect(await rig.harness.eventually { rig.shown.isEmpty })
        // In the app.
        #expect(await rig.control.ended == [70])
        // The microphone works again.
        #expect(rig.audio.mutes[.init(1, .input)] == false)
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.harness.context.resources.isEmpty && !rig.claims.isClaimed(Self.ringing))
        // Nor in the bridge.
        #expect(await rig.banners.rules.isEmpty)
        // Nobody watches.
        #expect(await rig.banners.watcherCount == 0)
        // Nor the microphones.
        #expect(rig.microphones.observerCount == 0)
    }

    /// Declining takes it down and starts nothing.
    @Test func declines() async throws {
        // Started.
        let rig = try await makeRig()
        // Watching.
        #expect(await rig.harness.eventually { await rig.banners.rules.count == 1 })
        // It rings.
        await rig.banners.show([Self.ringing])
        // Declined.
        rig.feature.answer(try #require(rig.feature.ringing), accepting: false)
        // Pressed.
        #expect(await rig.harness.eventually { await rig.banners.done.contains("perform d on call") })
        // Something else records.
        rig.microphones.list = [MicrophoneUser(processID: 5, bundleID: "com.apple.FaceTime")]
        // Long enough.
        try await Task.sleep(for: .milliseconds(400))
        // Nothing.
        #expect(rig.shown.isEmpty && rig.feature.ongoing == nil)
        // Stopped.
        await rig.feature.stop()
    }

    /// Without Contacts a call works with the number, and once Contacts is allowed the next one has the name. The
    /// feature runs all the time.
    @Test func namesComeWithContacts() async throws {
        // Not allowed yet.
        let people = MadeUpContacts(["+1 555 010 0199": Person(name: "Anna Example")])
        // Started.
        let rig = try await makeRig(people: people)
        // Watching.
        #expect(await rig.harness.eventually { await rig.banners.rules.count == 1 })
        // It rings.
        await rig.banners.show([Self.ringing])
        // Answered.
        rig.feature.answer(try #require(rig.feature.ringing), accepting: true)
        // The number.
        #expect(rig.feature.ongoing?.title == "+1 555 010 0199")
        // Hung up.
        rig.feature.ongoing?.onHangUp()
        // Its banner is gone, too.
        await rig.banners.show([])
        // The user allows it.
        await people.allow()
        // They call again.
        await rig.banners.show([Self.ringing])
        // Now with the name.
        #expect(await rig.harness.eventually { rig.feature.callerName == "Anna Example" })
        // Stopped.
        await rig.feature.stop()
    }

    /// Answered in its own app: the call shows once it uses the microphone, and leaves with it.
    @Test func noticesOtherAnswers() async throws {
        // Started.
        let rig = try await makeRig(works: false)
        // Watching.
        #expect(await rig.harness.eventually { await rig.banners.rules.count == 1 })
        // It rings, then stops.
        await rig.banners.show([Self.ringing])
        // Gone.
        await rig.banners.show([])
        // Dictation isn't the call.
        rig.microphones.list = [MicrophoneUser(processID: 5, bundleID: "com.example.dictation")]
        // Long enough.
        try await Task.sleep(for: .milliseconds(400))
        // Nothing.
        #expect(rig.feature.ongoing == nil)
        // FaceTime.
        rig.microphones.list = [MicrophoneUser(processID: 70, bundleID: "com.apple.FaceTime")]
        // Shown.
        #expect(await rig.harness.eventually { rig.shown == [OngoingCall.callActivityID] })
        // No button to press: the app opens.
        rig.feature.ongoing?.onHangUp()
        // Opened.
        #expect(await rig.harness.eventually { rig.apps.opened == ["com.apple.FaceTime"] })
        // Hung up there.
        rig.microphones.list = []
        // Gone.
        #expect(await rig.harness.eventually { rig.shown.isEmpty })
        // Stopped.
        await rig.feature.stop()
    }

    /// An answered call that never connects goes away, and the island can stay out of calls.
    @Test func givesUp() async throws {
        // Impatient.
        let rig = try await makeRig(connecting: .milliseconds(50))
        // Watching.
        #expect(await rig.harness.eventually { await rig.banners.rules.count == 1 })
        // It rings.
        await rig.banners.show([Self.ringing])
        // Answered.
        rig.feature.answer(try #require(rig.feature.ringing), accepting: true)
        // Shown.
        #expect(rig.feature.ongoing != nil)
        // Nothing records.
        #expect(await rig.harness.eventually { rig.feature.ongoing == nil })
        // Gone.
        await rig.banners.show([])
        // Not wanted.
        rig.harness.settings[CallsSettings.showsOngoing] = false
        // Another one.
        await rig.banners.show([Self.ringing])
        // Answered.
        rig.feature.answer(try #require(rig.feature.ringing), accepting: true)
        // Not shown.
        #expect(rig.feature.ongoing == nil && rig.shown.isEmpty)
        // Stopped.
        await rig.feature.stop()
    }

    /// Microphones a crash left muted work again.
    @Test func restoresAfterACrash() async throws {
        // One microphone, muted for a call.
        let rig = try await makeRig()
        // It rings.
        rig.feature.show([Self.ringing])
        // Answered.
        rig.feature.answer(try #require(rig.feature.ringing), accepting: true)
        // Muted.
        rig.feature.ongoing?.onMute()
        // A second copy, as after a relaunch.
        let microphone = CallMicrophone(audio: rig.audio, settings: rig.harness.settings)
        // Restored.
        microphone.restore()
        // On.
        #expect(rig.audio.mutes[.init(1, .input)] == false)
        // Muted by the user this time.
        rig.audio.mutes[.init(1, .input)] = true
        // Nothing to restore.
        microphone.restore()
        // Still muted.
        #expect(rig.audio.mutes[.init(1, .input)] == true)
        // Stopped.
        await rig.feature.stop()
    }
}
