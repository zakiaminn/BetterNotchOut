// Foundation provides files and dates.
import Foundation
// NotchKit provides popups, settings and the Focus state.
import NotchKit
// SystemBridge provides the banner double.
import SystemBridge
// Swift Testing provides @Test and #expect.
import Testing

// The features under test.
@testable import AlertSounds
@testable import BannerPosition
@testable import QuietPopups

/// Remembers which sounds would have played.
@MainActor
final class SoundRecorder: AlertSoundPlaying {
    /// The sounds, oldest first.
    var sounds: [AlertSound] = []

    /// Remembers it.
    func play(_ sound: AlertSound, volume: Double) {
        // Noted.
        sounds.append(sound)
    }

    /// Nothing to stop.
    func stop() {}
}

/// NOTI-02, NOTI-07 and NOTI-10: where banners go, what news sounds like, and when it waits.
@MainActor
struct QuietAndSoundsTests {
    /// A Focus database a test writes.
    private struct FocusFile {
        /// Its folder.
        let folder: URL

        /// Makes one that says no Focus is on.
        init() throws {
            // A folder of its own.
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("focus-\(UUID().uuidString)")
            // Made.
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // Off.
            try set(false)
        }

        /// Turns the Focus on or off.
        func set(_ isOn: Bool) throws {
            // A record with or without an assertion.
            let record =
                isOn ? #""storeAssertionRecords":[{"assertionDetails":{"assertionDetailsModeIdentifier":"a"}}]"# : ""
            // Written.
            try Data("{\"data\":[{\(record)}]}".utf8).write(
                to: folder.appendingPathComponent(FocusDatabase.assertionsFile))
        }
    }

    /// News waits during a Focus; everything else shows, and afterwards there's a summary.
    @Test func holdsNews() async throws {
        // No Focus yet.
        let file = try FocusFile()
        // Removed afterwards.
        defer { try? FileManager.default.removeItem(at: file.folder) }
        // Its state.
        let focus = SystemFocus()
        // Services.
        let harness = FeatureHarness(QuietPopupsFeature.id)
        // The feature.
        let feature = QuietPopupsFeature(context: harness.context, focus: focus, directory: file.folder)
        // Started.
        try await feature.start()
        // Known.
        #expect(focus.isOn == false)
        // News.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale 1", alert: .money))
        // A Focus comes on.
        focus.isOn = true
        // News, twice in one group.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale 2", alert: .money))
        // An answer, a call and a timer.
        harness.context.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // Someone calls.
        harness.context.showPopup(IslandPopup(systemImage: "phone", title: "Anna", alert: .calls))
        // USB.
        for title in ["Plugged in", "Pulled out"] {
            // One group.
            harness.context.showPopup(IslandPopup(systemImage: "cable", title: title, group: "usb", alert: .devices))
        }
        // The news waits.
        #expect(harness.said == ["Sale 1", "Volume", "Anna"])
        // The last of the group counts.
        #expect(feature.held.map(\.title) == ["Sale 2", "Pulled out"])
        // The Focus ends.
        focus.isOn = false
        // A summary.
        #expect(harness.said.last == "2 alerts during your Focus" && harness.popups.popups.last?.card != nil)
        // Nothing left.
        #expect(feature.held.isEmpty)
        // Just one the next time.
        focus.isOn = true
        // News.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale 3", alert: .money))
        // Over.
        focus.isOn = false
        // As it was.
        #expect(harness.said.last == "Sale 3")
        // Stopped.
        await feature.stop()
        // Nobody follows the Focus any more.
        #expect(focus.isOn == nil && harness.context.resources.isEmpty)
        // Nothing is held any more.
        focus.isOn = true
        // News.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale 4", alert: .money))
        // Shown.
        #expect(harness.said.last == "Sale 4")
    }

    /// Held popups don't pile up, and the summary can be off.
    @Test func forgetsTheOldest() async throws {
        // A Focus.
        let focus = SystemFocus()
        // Services.
        let harness = FeatureHarness(QuietPopupsFeature.id)
        // No summary.
        harness.settings[QuietPopupsSettings.summary] = false
        // The feature, without a readable database.
        let feature = QuietPopupsFeature(
            context: harness.context, focus: focus, directory: URL(fileURLWithPath: "/nonexistent"))
        // Started.
        try await feature.start()
        // On.
        focus.isOn = true
        // Many.
        for number in 0..<30 {
            // One by one.
            harness.context.showPopup(IslandPopup(systemImage: "cart", title: "\(number)", alert: .money))
        }
        // The newest.
        #expect(feature.held.count == QuietPopupsFeature.limit && feature.held.last?.title == "29")
        // Over.
        focus.isOn = false
        // Not a word.
        #expect(harness.said.isEmpty && feature.held.isEmpty)
        // Stopped.
        await feature.stop()
    }

    /// Each kind has its sound; bursts, a Focus and "None" are quiet.
    @Test func playsSounds() async throws {
        // Services.
        let harness = FeatureHarness(AlertSoundsFeature.id)
        // What would be heard.
        let recorder = SoundRecorder()
        // A Focus nobody knows about.
        let focus = SystemFocus()
        // A clock.
        var time = Date(timeIntervalSince1970: 0)
        // The feature.
        let feature = AlertSoundsFeature(
            context: harness.context, player: recorder, focus: focus, directory: URL(fileURLWithPath: "/nonexistent"),
            now: { time })
        // Off: silent.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale", alert: .money))
        // Nothing.
        #expect(recorder.sounds.isEmpty)
        // Started.
        try await feature.start()
        // Another choice for messages.
        harness.settings[AlertSoundsSettings.sound(for: .messages)] = .file("/tmp/hello.wav")
        // Three kinds of popups and an answer.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale", alert: .money))
        // A message.
        harness.context.showPopup(IslandPopup(systemImage: "message", title: "Hi", alert: .messages))
        // An answer has no sound here.
        harness.context.showPopup(IslandPopup(systemImage: "speaker", title: "Volume"))
        // A call isn't a popup.
        harness.context.playAlertSound(.calls)
        // Each its own.
        #expect(recorder.sounds == [.system("Ping"), .file("/tmp/hello.wav"), AlertSound.none])
        // Right after another sale.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale", alert: .money))
        // Heard once.
        #expect(recorder.sounds.count == 3)
        // Later.
        time += 5
        // During a Focus.
        focus.isOn = true
        // News.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale", alert: .money))
        // Quiet.
        #expect(recorder.sounds.count == 3)
        // Unless not wanted.
        harness.settings[AlertSoundsSettings.quietInFocus] = false
        // News.
        harness.context.showPopup(IslandPopup(systemImage: "cart", title: "Sale", alert: .money))
        // Heard.
        #expect(recorder.sounds.count == 4)
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
        // News.
        harness.context.playAlertSound(.money)
        // Silent.
        #expect(recorder.sounds.count == 4)
    }

    /// Sounds survive being stored, and nonsense doesn't.
    @Test func storesSounds() {
        // Each kind.
        for sound in [AlertSound.none, .system("Glass"), .file("/Library/Audio/My Sound.aiff")] {
            // There and back.
            #expect(AlertSound(text: sound.text) == sound)
        }
        // Not a name.
        #expect(AlertSound(text: "system:../../secret") == nil && AlertSound(text: "what") == nil)
        // Every standard sound comes with macOS.
        for kind in AlertKind.allCases {
            // By name.
            guard case .system(let name) = AlertSoundsSettings.standard(for: kind) else { continue }
            // There.
            #expect(AlertSound.systemNames.contains(name))
        }
    }

    /// The rule follows the setting and goes away with the feature.
    @Test func movesBanners() async throws {
        // Allowed.
        let answers = TestPermissions(granted: [.accessibility])
        // Services.
        let harness = FeatureHarness(
            BannerPositionFeature.id, permissions: await answers.center(knowing: [.accessibility]))
        // The double.
        let banners = MemoryNotificationBanners()
        // Above a Dock.
        let feature = BannerPositionFeature(context: harness.context, banners: banners, dockHeight: { 70 })
        // Another place.
        harness.settings[BannerPositionSettings.place] = .bottomRight
        // Started.
        try await feature.start()
        // The rule.
        #expect(
            await harness.eventually {
                // Above the Dock.
                await banners.rules["bannerPosition"]?.action == .move(to: .bottomRight, bottomInset: 70)
            })
        // Changed.
        harness.settings[BannerPositionSettings.place] = .left
        // Follows.
        #expect(
            await harness.eventually {
                // At the side.
                await banners.rules["bannerPosition"]?.action == .move(to: .left, bottomInset: 70)
            })
        // Stopped.
        await feature.stop()
        // macOS decides again.
        #expect(await banners.rules.isEmpty)
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }
}
