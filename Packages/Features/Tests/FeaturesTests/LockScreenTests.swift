// Foundation provides dates.
import Foundation
// NotchKit provides the services.
import NotchKit
// SystemBridge provides the login session's double.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The features under test.
@testable import LockScreen
@testable import NowPlaying
@testable import Timers
@testable import Weather

/// Remembers what would have been heard.
@MainActor
private final class SilentPlayer: LockSoundPlaying {
    /// The notes of each sound.
    private(set) var played: [[LockSoundSynth.Note]] = []
    /// How often it was stopped.
    private(set) var stops = 0

    /// Remembers a sound.
    func play(_ notes: [LockSoundSynth.Note], volume: Double) {
        // Only the notes.
        played.append(notes)
    }

    /// Counts.
    func stop() {
        // Once more.
        stops += 1
    }
}

/// The padlock, its sounds and the island on the lock screen. Nothing here locks the Mac.
@MainActor
@Suite("Lock screen feature")
struct LockScreenTests {
    /// Tells the harness's lock state that the Mac was locked or unlocked.
    /// - Parameters:
    ///   - harness: The harness.
    ///   - locked: Which of the two.
    private func set(_ harness: FeatureHarness, locked: Bool) {
        // The window server first.
        harness.session.set(LoginSessionState(isLocked: locked))
        // Then the announcement.
        harness.screenLock.receive(locked ? .locked : .unlocked)
    }

    /// Locking shuts the padlock with a sound; unlocking opens it and takes it away.
    @Test func padlockShutsAndOpens() async throws {
        // The feature.
        let harness = FeatureHarness(LockScreenFeature.id)
        // Its sounds.
        let player = SilentPlayer()
        // Running.
        let feature = LockScreenFeature(context: harness.context, player: player)
        // Started.
        try await feature.start()
        // The island is wanted on the lock screen.
        #expect(harness.screenLock.wantsIsland)
        // Locked.
        set(harness, locked: true)
        // Heard, and up in front of everything, made for the lock screen.
        let activity = try #require(harness.activities.activity(id: LockScreenFeature.activityID))
        // Marked.
        #expect(activity.showsWhenLocked && activity.priority == .faceUnlock)
        // The latch.
        #expect(player.played == [LockSoundSynth.notes(for: LockSound.latch)])
        // It shuts a moment later.
        #expect(await harness.eventually { !feature.padlock.isOpen })
        // And then makes room for music and timers.
        #expect(
            await harness.eventually {
                harness.activities.activity(id: LockScreenFeature.activityID)?.priority
                    == LockScreenFeature.restingPriority
            })
        // Unlocked.
        set(harness, locked: false)
        // Heard.
        #expect(player.played.last == LockSoundSynth.notes(for: UnlockSound.release))
        // It opens.
        #expect(await harness.eventually { feature.padlock.isOpen })
        // And goes.
        #expect(await harness.eventually { harness.activities.activity(id: LockScreenFeature.activityID) == nil })
        // Stopped.
        await feature.stop()
        // Nothing is left, and the island isn't wanted any more.
        #expect(harness.context.resources.isEmpty && !harness.screenLock.wantsIsland && player.stops > 0)
    }

    /// The island goes above the lock screen a moment after the lock, so the padlock shuts only then. The sound comes
    /// at once.
    @Test func padlockWaitsForTheIsland() async throws {
        // Windows wait.
        let harness = FeatureHarness(LockScreenFeature.id, settleLength: .milliseconds(700))
        // Its sounds.
        let player = SilentPlayer()
        // Running.
        let feature = LockScreenFeature(context: harness.context, player: player)
        // Started.
        try await feature.start()
        // Locked.
        set(harness, locked: true)
        // Heard, and still open.
        #expect(player.played.count == 1 && feature.padlock.isOpen && harness.screenLock.timeToSettle > .zero)
        // It shuts.
        #expect(await harness.eventually { !feature.padlock.isOpen })
        // Not before the island is there.
        #expect(harness.screenLock.timeToSettle == .zero)
        // It rests as early as without a wait, so there has to be some time left with the real one.
        #expect(LockScreenFeature.lockedMoment - ScreenLock.settleLength >= .seconds(1))
        // Stopped.
        await feature.stop()
    }

    /// The shut padlock is there, without a sound, when the app starts on a locked Mac.
    @Test func padlockRestsWithoutAMoment() async throws {
        // The feature.
        let harness = FeatureHarness(LockScreenFeature.id)
        // Its sounds.
        let player = SilentPlayer()
        // Locked before the start.
        set(harness, locked: true)
        // Running.
        let feature = LockScreenFeature(context: harness.context, player: player)
        // Started.
        try await feature.start()
        // At rest right away, and shut.
        #expect(
            harness.activities.activity(id: LockScreenFeature.activityID)?.priority
                == LockScreenFeature.restingPriority && !feature.padlock.isOpen)
        // Unlocked.
        set(harness, locked: false)
        // It opens and goes.
        #expect(await harness.eventually { harness.activities.activity(id: LockScreenFeature.activityID) == nil })
        // Only the unlock was heard.
        #expect(player.played == [LockSoundSynth.notes(for: UnlockSound.release)])
        // Off.
        await feature.stop()
    }

    /// Without the pill the island is on the lock screen only for the padlock's moments.
    @Test func padlockAlone() async throws {
        // The feature.
        let harness = FeatureHarness(LockScreenFeature.id)
        // No pill.
        harness.settings[LockScreenSettings.pill] = false
        // Running.
        let feature = LockScreenFeature(context: harness.context, player: SilentPlayer())
        // Started.
        try await feature.start()
        // Not wanted.
        #expect(!harness.screenLock.wantsIsland)
        // Locked.
        set(harness, locked: true)
        // Wanted for a moment.
        #expect(harness.screenLock.wantsIsland)
        // Then it goes, padlock and all.
        #expect(
            await harness.eventually {
                !harness.screenLock.wantsIsland
                    && harness.activities.activity(id: LockScreenFeature.activityID) == nil
            })
        // The pill is switched on while it runs.
        harness.settings[LockScreenSettings.pill] = true
        // Wanted.
        #expect(harness.screenLock.wantsIsland)
        // Stopped.
        await feature.stop()
        // Clean.
        #expect(harness.context.resources.isEmpty)
    }

    /// A Mac that locks because it went to sleep stays quiet.
    @Test func asleepMeansQuiet() async throws {
        // The feature.
        let harness = FeatureHarness(LockScreenFeature.id)
        // Its sounds.
        let player = SilentPlayer()
        // Running.
        let feature = LockScreenFeature(context: harness.context, player: player)
        // Started.
        try await feature.start()
        // The lid closes.
        harness.screenLock.receive(.displaysSlept)
        // Then it locks.
        set(harness, locked: true)
        // Not heard, and no moment of its own: the shut padlock just waits for the display to wake up.
        #expect(
            player.played.isEmpty
                && harness.activities.activity(id: LockScreenFeature.activityID)?.priority
                    == LockScreenFeature.restingPriority
        )
        // Stopped.
        await feature.stop()
    }

    /// Every sound is short, never clips, and starts and ends in silence.
    @Test func soundsAreClean() throws {
        // All of them.
        let sounds =
            LockSound.allCases.map(LockSoundSynth.notes(for:)) + UnlockSound.allCases.map(LockSoundSynth.notes(for:))
        // Each one that isn't silence.
        for notes in sounds where !notes.isEmpty {
            // Computed.
            let samples = LockSoundSynth.samples(of: notes)
            // Under a second.
            #expect(samples.count > 1000 && samples.count < Int(LockSoundSynth.rate))
            // Heard, with room to spare.
            let peak = samples.map(abs).max() ?? 0
            // Between the two.
            #expect(peak > 0.15 && peak < 1)
            // No click at either end.
            #expect(abs(samples.first ?? 1) < 0.01 && abs(samples.last ?? 1) < 0.01)
            // The same every time.
            #expect(samples == LockSoundSynth.samples(of: notes))
            // The file has its header and every sample.
            let wave = LockSoundSynth.wave(samples)
            // Two bytes each.
            #expect(wave.count == 44 + samples.count * 2 && wave.prefix(4) == Data("RIFF".utf8))
        }
        // Two silences.
        #expect(sounds.count { $0.isEmpty } == 2)
    }

    /// What's playing, the timers and the weather can be read the way widgets read them.
    @Test func featuresOfferTheirData() async throws {
        // Timers.
        let timers = TimersModel()
        // None.
        #expect(timers.glances() == nil)
        // Ten minutes.
        timers.startTimer(length: .minutes(10))
        // One, counting down.
        let countdown = try #require(timers.glances()?.first)
        // Almost all of it is left.
        #expect(!countdown.countsUp && !countdown.isPaused && countdown.seconds(Date()) > 590)
        // Paused.
        timers.pauseTimer()
        // It says so.
        #expect(timers.glances()?.first?.isPaused == true)
        // Nothing plays.
        #expect(NowPlayingModel().glance(lyricsOffset: 0) == nil)
        // The weather in two units.
        let model = WeatherModel()
        // No report yet.
        #expect(model.glance(place: nil, unit: .celsius) == nil)
        // Clear and 20 °C.
        model.report = WeatherReport(
            temperature: 20, code: 0, isDay: true,
            days: [
                WeatherDay(
                    date: Date(timeIntervalSinceReferenceDate: 0), code: 61, high: 25, low: 10,
                    sunrise: Date(timeIntervalSinceReferenceDate: 100),
                    sunset: Date(timeIntervalSinceReferenceDate: 200))
            ], timeZone: .gmt, airQuality: nil, fetched: Date())
        // A made-up town.
        let place = WeatherPlace(name: "Testville", detail: "", latitude: 0, longitude: 0)
        // In Fahrenheit.
        let glance = try #require(model.glance(place: place, unit: .fahrenheit))
        // Converted, with the sun's times.
        #expect(glance.temperature == "68°" && glance.high == "77°" && glance.sunrises.count == 1)
    }

    /// A feature's data is there while it runs and gone afterwards.
    @Test func offersEndWithTheFeature() async throws {
        // The timers.
        let harness = FeatureHarness(TimerFeature.id)
        // Running.
        let feature = TimerFeature(context: harness.context)
        // Started.
        try await feature.start()
        // Offered.
        #expect(harness.glances.timers != nil)
        // Stopped.
        await feature.stop()
        // Gone.
        #expect(harness.glances.timers == nil && harness.context.resources.isEmpty)
    }
}
