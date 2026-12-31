// AppKit provides pictures.
import AppKit
// NotchKit provides the services.
import NotchKit
// SwiftUI draws views into pictures.
import SwiftUI
// SystemBridge provides the login session's double.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// All features, to compare IDs.
@testable import Features
// The feature under test.
@testable import LockWidgets

/// The widgets and lyrics on the lock screen. Nothing here locks the Mac, and no window goes above
/// anything: the lock state is a double.
@MainActor
@Suite("Lock screen widgets", .serialized)
struct LockWidgetsTests {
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

    /// A song with two lines of lyrics.
    private func song(lyrics: Bool = true) -> MusicGlance {
        // Made up.
        MusicGlance(
            title: "Secret Song", subtitle: "Nobody", isPlaying: true, duration: 100,
            lyrics: lyrics ? [GlanceLyric(time: 0, text: "One"), GlanceLyric(time: 5, text: "Two")] : [],
            position: { _ in 10 }, lyricIndex: { _ in 1 }, lyricDates: { _ in [] }, control: { _ in })
    }

    /// Windows exist only while the Mac is locked with its display on, and nothing is left after stop.
    @Test func windowsFollowTheLock() async throws {
        // The feature.
        let harness = FeatureHarness(LockWidgetsFeature.id)
        // With a cover and lyrics, so every window and request is there.
        harness.settings[LockWidgetsSettings.artwork] = .colors
        // Words too.
        harness.settings[LockWidgetsSettings.lyrics] = true
        // Running.
        let feature = LockWidgetsFeature(context: harness.context)
        // Started.
        try await feature.start()
        // Nothing yet.
        #expect(!feature.isShowing && !harness.glances.wantsLyrics && !harness.glances.isShown(\.music))
        // Locked.
        set(harness, locked: true)
        // Up, and the features know.
        #expect(feature.isShowing && harness.glances.wantsLyrics && harness.glances.isShown(\.music))
        // The cover's window and the widgets'.
        #expect(feature.lastShowing?.windows == 2)
        // Both go over the lock screen.
        #expect(await harness.eventually { await harness.lockSpace.raised.count == 2 })
        // The display goes dark.
        harness.screenLock.receive(.displaysSlept)
        // Nothing runs.
        #expect(!feature.isShowing && !harness.glances.isShown(\.music))
        // It's back.
        harness.screenLock.receive(.displaysWoke)
        // So are they.
        #expect(feature.isShowing)
        // A screen saver comes up.
        harness.screenLock.receive(.saverStarted)
        // It has the screen to itself.
        #expect(!feature.isShowing)
        // And ends.
        harness.screenLock.receive(.saverStopped)
        // Back.
        #expect(feature.isShowing)
        // Unlocked.
        set(harness, locked: false)
        // Gone.
        #expect(!feature.isShowing && !harness.glances.wantsLyrics)
        // Out of the lock screen's Space too.
        await harness.screenLock.finishMoves()
        // None.
        #expect(await harness.lockSpace.raised.isEmpty)
        // Stopped.
        await feature.stop()
        // Clean.
        #expect(harness.context.resources.isEmpty)
    }

    /// The screen saver locked the Mac. The cards are there as long as the password field is, and stay until the Mac is
    /// unlocked. macOS 26 says only then that the saver has ended.
    @Test func windowsFollowThePasswordField() async throws {
        // The feature.
        let harness = FeatureHarness(LockWidgetsFeature.id)
        // Running.
        let feature = LockWidgetsFeature(context: harness.context)
        // Started.
        try await feature.start()
        // The saver.
        harness.screenLock.receive(.saverStarted)
        // Some program says that the field is there, but the Mac isn't locked.
        harness.screenLock.receive(fieldShown: true)
        // Nothing on the desktop.
        #expect(!feature.isShowing)
        // Locked.
        set(harness, locked: true)
        // The saver has the screen to itself.
        #expect(!feature.isShowing)
        // Twice.
        for _ in 0..<2 {
            // Somebody presses a key.
            harness.screenLock.receive(fieldShown: true)
            // The cards are there, above the lock screen.
            #expect(feature.isShowing)
            // Really.
            #expect(await harness.eventually { await harness.lockSpace.raised.count == 1 })
            // Nobody types, and the field goes.
            harness.screenLock.receive(fieldShown: false)
            // So do they, with the saver coming back.
            #expect(await harness.eventually { !feature.isShowing })
        }
        // Another key.
        harness.screenLock.receive(fieldShown: true)
        // The Mac is being unlocked: the field goes first.
        harness.screenLock.receive(fieldShown: false)
        // They stay until it is.
        #expect(feature.isShowing)
        // Unlocked.
        set(harness, locked: false)
        // Gone.
        #expect(!feature.isShowing)
        // The saver ends last.
        harness.screenLock.receive(.saverStopped)
        // Nothing comes back.
        #expect(!feature.isShowing)
        // Out of the lock screen's Space too.
        await harness.screenLock.finishMoves()
        // None.
        #expect(await harness.lockSpace.raised.isEmpty)
        // Stopped.
        await feature.stop()
        // Clean.
        #expect(harness.context.resources.isEmpty)
    }

    /// Stopping while the Mac is locked closes everything.
    @Test func stopWhileLocked() async throws {
        // The feature.
        let harness = FeatureHarness(LockWidgetsFeature.id)
        // Running.
        let feature = LockWidgetsFeature(context: harness.context)
        // Started.
        try await feature.start()
        // Locked.
        set(harness, locked: true)
        // Up.
        #expect(feature.isShowing)
        // Stopped.
        await feature.stop()
        // Clean.
        #expect(!feature.isShowing && harness.context.resources.isEmpty && !harness.glances.isShown(\.music))
        // Also in the Space.
        await harness.screenLock.finishMoves()
        // None.
        #expect(await harness.lockSpace.raised.isEmpty)
    }

    /// Cards can be turned on and off and moved; unknown and double entries are ignored.
    @Test func cardOrder() {
        // Settings of their own.
        let settings = FeatureHarness(LockWidgetsFeature.id).settings
        // Broken on purpose.
        settings[LockWidgetsSettings.cards] = ["weather", "nonsense", "weather", "system", "music"]
        // Cleaned.
        #expect(LockWidgetsSettings.shownCards(in: settings) == [.weather, .music])
        // A new one goes last.
        LockWidgetsSettings.set(.focus, isOn: true, in: settings)
        // Then up.
        LockWidgetsSettings.move(.focus, by: -1, in: settings)
        // Moved.
        #expect(LockWidgetsSettings.shownCards(in: settings) == [.weather, .focus, .music])
        // Not past the end.
        LockWidgetsSettings.move(.weather, by: -1, in: settings)
        // Off.
        LockWidgetsSettings.set(.music, isOn: false, in: settings)
        // What's left.
        #expect(LockWidgetsSettings.shownCards(in: settings) == [.weather, .focus])
    }

    /// On every screen the widgets stay under the clock and above the password field, and all cards fit.
    @Test(arguments: [
        CGSize(width: 1280, height: 800), CGSize(width: 1512, height: 982), CGSize(width: 1728, height: 1117),
        CGSize(width: 2560, height: 1440), CGSize(width: 3440, height: 1440), CGSize(width: 1080, height: 1920),
    ])
    func geometry(screen: CGSize) {
        // This screen.
        let geometry = LockWidgetsGeometry(screen: screen)
        // Away from the password field, and from the clock.
        #expect(geometry.area.minY >= screen.height * 0.27 && geometry.area.maxY <= screen.height * 0.74)
        // Every arrangement.
        for side in LockWidgetSide.allCases {
            // Both sizes.
            for density in LockWidgetDensity.allCases {
                // All eight cards.
                let count = LockWidgetsSettings.allCards.count
                // Next to each other.
                let columns = geometry.columns(count: count, side: side, density: density)
                // One card.
                let card = LockWidgetsGeometry.cardSize(density)
                // Above each other.
                let rows = LockWidgetsGeometry.rows(Array(0..<count), columns: columns)
                // None is lost.
                #expect(rows.flatMap { $0 } == Array(0..<count))
                // They fit the width.
                #expect(CGFloat(columns) * (card.width + 12) - 12 <= screen.width - 80)
                // And the height, but for the line under the clock.
                #expect(CGFloat(rows.count) * (card.height + 12) - 12 <= geometry.area.height)
            }
        }
    }

    /// The lines around the one that's being sung.
    @Test func lyricWindow() {
        // Before the first line.
        #expect(LockLyricsView.window(around: nil, count: 10) == 0..<4)
        // In the middle.
        #expect(LockLyricsView.window(around: 5, count: 10) == 4..<9)
        // At the end.
        #expect(LockLyricsView.window(around: 9, count: 10) == 8..<10)
        // Nothing.
        #expect(LockLyricsView.window(around: 0, count: 0).isEmpty)
    }

    /// The report says what's on, and nothing private.
    @Test func reportHasNoSecrets() {
        // The feature's services.
        let harness = FeatureHarness(LockWidgetsFeature.id)
        // A song.
        let song = song()
        // Offered.
        harness.glances.music = GlanceSource(read: { song })
        // An event.
        harness.glances.events = GlanceSource(read: {
            // In a minute.
            [EventGlance(id: "1", title: "Secret Meeting", start: Date() + 60, end: Date() + 120)]
        })
        // Written.
        let text = LockWidgetsReport.text(
            settings: harness.settings, glances: harness.glances, availability: .available,
            screens: [CGSize(width: 1512, height: 982)], last: nil, version: "1")
        // The facts are there.
        #expect(text.contains("Card music: on, feature on, has something to show") && text.contains("1512x982"))
        // Nothing else.
        #expect(!text.contains("Secret") && !text.contains("Nobody"))
    }

    /// Titles of events and reminders are hidden until the user wants them.
    @Test func titlesAreHiddenAtFirst() {
        // Fresh settings.
        #expect(!FeatureHarness(LockWidgetsFeature.id).settings[LockWidgetsSettings.showsTitles])
    }

    /// Every kind of data names a feature that exists.
    @Test func kindsNameRealFeatures() {
        // All features in the app.
        let ids = Set(BuiltInFeatures.all().map { $0.id })
        // Each kind's.
        for kind in GlanceKind.allCases { #expect(ids.contains(kind.featureID), "\(kind)") }
    }
}
