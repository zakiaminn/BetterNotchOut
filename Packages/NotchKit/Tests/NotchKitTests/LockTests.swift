// AppKit provides windows.
import AppKit
// NotchUI provides the motion system.
import NotchUI
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the lock screen's test doubles.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The lock state, the island on the lock screen, glances and the only-feature mode. Nothing here
/// locks the screen or shows a window above it.
@MainActor
@Suite("Lock screen")
struct LockTests {
    /// A lock state with its doubles.
    private struct Fixture {
        /// The session.
        let session = MemoryLoginSession()
        /// The windows above the lock screen.
        let space = MemoryLockSpace()
        /// The state.
        let lock: ScreenLock

        /// Creates it.
        @MainActor
        init() {
            // Quick checks, and nothing to wait for; `LockLiftTests` has the wait.
            lock = ScreenLock(
                session: session, space: space, listensToSystem: false, checkInterval: .milliseconds(2),
                settleLength: .zero)
        }
    }

    /// Waits until something is true.
    /// - Parameter condition: What.
    private func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
        // Up to ten seconds.
        for _ in 0..<1000 {
            // Now.
            if condition() { return true }
            // Not yet.
            try? await Task.sleep(for: .milliseconds(10))
        }
        // Never.
        return false
    }

    /// The lock and the screen saver cover the screen; followers hear each change once, in order.
    @Test func followersHearChanges() {
        // The state.
        let fixture = Fixture()
        // What each heard.
        var heard: [String] = []
        // The first follower.
        let first = fixture.lock.follow { heard.append("1 \($0)") }
        // The second.
        let second = fixture.lock.follow { heard.append("2 \($0)") }
        // Locked for real.
        fixture.session.set(LoginSessionState(isLocked: true))
        // Announced, twice.
        fixture.lock.receive(.locked)
        // Again.
        fixture.lock.receive(.locked)
        // Covered.
        #expect(fixture.lock.isLocked && fixture.lock.isCovered)
        // Unlocked for real.
        fixture.session.set(LoginSessionState(isLocked: false))
        // Announced.
        fixture.lock.receive(.unlocked)
        // Not covered.
        #expect(!fixture.lock.isCovered)
        // Once each, the first follower first.
        #expect(heard == ["1 locked", "2 locked", "1 unlocked", "2 unlocked"])
        // The screen saver alone covers it too.
        fixture.lock.receive(.saverStarted)
        // Covered but not locked.
        #expect(fixture.lock.isCovered && !fixture.lock.isLocked)
        // Off again.
        fixture.lock.receive(.saverStopped)
        // The displays.
        fixture.lock.receive(.displaysSlept)
        // Asleep.
        #expect(fixture.lock.isDisplayAsleep)
        // Nobody listens any more.
        first.cancel()
        // Nor here.
        second.cancel()
        // Forgotten, because nobody would hear them wake up.
        #expect(!fixture.lock.isDisplayAsleep)
    }

    /// The app can start while the displays are asleep. It has to know, and to hear them wake up.
    @Test func startsInTheDark() {
        // Asleep before anybody follows.
        let lock = ScreenLock(
            session: MemoryLoginSession(), space: MemoryLockSpace(), listensToSystem: false, isAsleep: { true })
        // What was heard.
        var heard: [ScreenLockEvent] = []
        // Somebody follows.
        let follower = lock.follow { heard.append($0) }
        // Known from the start.
        #expect(lock.isDisplayAsleep)
        // Somebody touches the keyboard.
        lock.receive(.displaysWoke)
        // Told, and awake.
        #expect(heard == [.displaysWoke] && !lock.isDisplayAsleep)
        // Done.
        follower.cancel()
    }

    /// Any program can announce an unlock; it counts only when the window server says the same.
    @Test func falseAnnouncementsDontCount() async {
        // Locked for real.
        let fixture = Fixture()
        // The window server knows.
        fixture.session.set(LoginSessionState(isLocked: true))
        // How often it was said to be unlocked.
        var unlocks = 0
        // Following starts from how it is.
        let follower = fixture.lock.follow { if $0 == .unlocked { unlocks += 1 } }
        // Locked.
        #expect(fixture.lock.isLocked)
        // Somebody says otherwise.
        fixture.lock.receive(.unlocked)
        // Long enough for every check.
        try? await Task.sleep(for: .milliseconds(200))
        // Still locked, and nobody was told.
        #expect(fixture.lock.isLocked && unlocks == 0)
        // The window server is a moment late with a true one.
        fixture.lock.receive(.unlocked)
        // Then it agrees.
        fixture.session.set(LoginSessionState(isLocked: false))
        // Unlocked.
        #expect(await eventually { !fixture.lock.isLocked } && unlocks == 1)
        // Somebody claims a lock.
        fixture.lock.receive(.locked)
        // Careful at once.
        #expect(fixture.lock.isLocked)
        // Whoever goes on claiming it, faster than the checks, doesn't keep it that way.
        let claims = Task {
            // Until the end of the test.
            while !Task.isCancelled {
                // Again.
                fixture.lock.receive(.locked)
                // A moment later.
                try? await Task.sleep(for: .milliseconds(2))
            }
        }
        // Back when it isn't true.
        #expect(await eventually { !fixture.lock.isLocked })
        // Quiet.
        claims.cancel()
        // Done.
        follower.cancel()
    }

    /// Several features can ask for the island; it's wanted until the last one is done.
    @Test func islandRequestsAreCounted() {
        // The state.
        let lock = Fixture().lock
        // How often the coordinator was told.
        var told = 0
        // Counted.
        lock.onIslandRequest = { told += 1 }
        // Two features.
        let first = lock.requestIsland()
        // The second.
        let second = lock.requestIsland()
        // Wanted.
        #expect(lock.wantsIsland)
        // One is done.
        first.cancel()
        // Still wanted.
        #expect(lock.wantsIsland)
        // The other too.
        second.cancel()
        // Not any more, and told only about real changes.
        #expect(!lock.wantsIsland && told == 2)
    }

    /// Going onto the lock screen puts everything away at once, and nothing opens the island there.
    @Test func lockedIslandStaysClosed() throws {
        // An island.
        let fixture = try IslandFixture()
        // Shorthand.
        let island = fixture.island
        // Opened and pinned.
        island.send(.toggle)
        // Pinned.
        island.setPinned(true)
        // Open.
        #expect(island.state == .open && island.isPinned)
        // Onto the lock screen.
        island.setLocked(true)
        // Closed at once, without an animation left, and its monitors stopped.
        #expect(island.state == .closed && !island.isPinned && !island.pose.isMoving && !fixture.input.isRunning)
        // Whatever could open it.
        island.send(.toggle)
        // Opening.
        island.send(.open)
        // Clicks are swallowed.
        #expect(island.handleClick(count: 2))
        // Swipes do nothing.
        #expect(!island.handleSwipe(.down, inHeader: false))
        // The pointer.
        island.pointerMoved(inside: true)
        // Tabs.
        island.openTab("a")
        // Tabs again.
        island.showTab("a")
        // Still closed, with no keyboard.
        #expect(island.state == .closed && !island.allowsTyping)
        // Unlocked.
        island.setLocked(false)
        // Works again, and not on the tab somebody asked for while it was locked.
        island.send(.toggle)
        // Open.
        #expect(island.state == .open && island.selectedTabID != "a")
    }

    /// On the lock screen only popups made for it appear; cards wait for the user.
    @Test func cardsWaitForTheUnlock() throws {
        // An island.
        let island = try IslandFixture().island
        // A popup with a card.
        func card(_ title: String) -> IslandPopup {
            // Small.
            IslandPopup(
                systemImage: "bell", title: title,
                card: IslandPopupCard(size: CGSize(width: 300, height: 60)) { Text(verbatim: title) })
        }
        // One is up.
        island.showPopup(card("before"))
        // Onto the lock screen.
        island.setLocked(true)
        // Gone, the last frame included.
        #expect(island.popup == nil && island.shownPopup == nil)
        // Private news.
        island.showPopup(IslandPopup(systemImage: "bell", title: "private"))
        // Another card.
        island.showPopup(card("during"))
        // Neither shows.
        #expect(island.popup == nil)
        // One made for the lock screen.
        island.showPopup(IslandPopup(systemImage: "lock.fill", title: "Locked", showsWhenLocked: true))
        // It shows.
        #expect(island.popup?.title == "Locked")
        // Over; the cards still wait.
        island.dismissPopup()
        // Nothing.
        #expect(island.popup == nil)
        // Unlocked.
        island.setLocked(false)
        // The first card is back.
        #expect(island.popup?.title == "before")
        // Read.
        island.dismissPopup()
        // The second.
        #expect(island.popup?.title == "during")
    }

    /// On the lock screen the closed island shows only what's made for it, and no status icons.
    @Test func onlyMarkedActivitiesShow() {
        // A center.
        let center = ActivityCenter()
        // One activity.
        func activity(_ id: String, _ priority: ActivityPriority, _ shows: Bool) -> LiveActivity {
            // Empty views.
            LiveActivity(
                id: id, priority: priority, leading: { EmptyView() }, trailing: { EmptyView() },
                minimal: { EmptyView() }, showsWhenLocked: shows)
        }
        // Private and more important.
        center.set(activity("call", .incomingCall, false))
        // Fine to show.
        center.set(activity("music", .nowPlaying, true))
        // The private one is on top.
        #expect(center.arrangement.primary?.id == "call" && center.arrangement.secondary?.id == "music")
        // Locked.
        center.isLocked = true
        // Alone.
        #expect(center.arrangement.primary?.id == "music" && center.arrangement.secondary == nil)
        // The icons.
        let status = StatusRegistry()
        // One with a count.
        status.set(IslandStatusItem(id: "news", badge: "3", accessibilityLabel: "3 new"))
        // Shown.
        #expect(status.hasItems && status.shown(on: .trailing) != nil)
        // Locked.
        status.isLocked = true
        // Not shown.
        #expect(!status.hasItems && status.shown(on: .trailing) == nil)
    }

    /// The island's window goes up without the keyboard or clicks, and comes back.
    @Test func panelMovesUpAndDown() async throws {
        // The lock state.
        let lock = Fixture()
        // An island.
        let fixture = try IslandFixture()
        // Its window.
        let controller = NotchPanelController(
            island: fixture.island,
            services: IslandServices(
                settings: fixture.settings, motion: MotionSystem(readSystemReduceMotion: { false }),
                tabs: TabRegistry(), buttons: HeaderButtonRegistry(), status: StatusRegistry(),
                screenLock: lock.lock, actions: IslandActions(openSettings: { _ in })))
        // Onto the lock screen.
        controller.setRaised(true)
        // It takes no clicks and the island is locked.
        #expect(controller.panel.ignoresMouseEvents && fixture.island.isLocked && controller.isRaised)
        // Back.
        controller.setRaised(false)
        // Usable again.
        #expect(!controller.panel.ignoresMouseEvents && !fixture.island.isLocked)
        // Every move is done.
        await lock.lock.finishMoves()
        // Nothing is left up there.
        #expect(await lock.space.raised.isEmpty)
        // Done.
        controller.tearDown()
    }

    /// A lock screen window can't take the keyboard and leaves nothing behind when it's closed.
    @Test func lockWindowClosesCleanly() async throws {
        // The lock state.
        let fixture = Fixture()
        // Hears the lock.
        let follower = fixture.lock.follow { _ in }
        // Locked for real; a window goes nowhere without that.
        fixture.session.set(LoginSessionState(isLocked: true))
        // Announced.
        fixture.lock.receive(.locked)
        // Private settings.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // Far off every screen, so nobody sees it.
        let window = LockScreenWindow(
            frame: CGRect(x: -9000, y: -9000, width: 20, height: 20), takesClicks: false, screenLock: fixture.lock,
            settings: settings, content: AnyView(EmptyView()))
        // It never types, and clicks go through.
        #expect(!window.window.canBecomeKey && window.window.ignoresMouseEvents)
        // Up, as far as the double is concerned.
        window.showAboveLock()
        // There.
        for _ in 0..<1000 where await fixture.space.raises == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        // Once.
        #expect(await fixture.space.raises == 1)
        // Closed, twice.
        window.close()
        // Harmless.
        window.close()
        // Moved.
        await fixture.lock.finishMoves()
        // Nothing left.
        #expect(await fixture.space.raised.isEmpty && !window.window.isVisible)
        // One with buttons lets clear areas through by itself, as long as nobody touches the property.
        let buttons = LockScreenWindow(
            frame: CGRect(x: -9000, y: -9000, width: 20, height: 20), takesClicks: true, screenLock: fixture.lock,
            settings: settings, content: AnyView(EmptyView()))
        // It takes clicks.
        #expect(!buttons.window.ignoresMouseEvents)
        // Closed without ever being shown.
        buttons.close()
        // Done.
        follower.cancel()
    }

    /// Features offer data while they run, and hear when somebody starts and stops looking.
    @Test func glancesFollowTheirFeature() throws {
        // A feature's context.
        let context = FeatureContext(
            featureID: "test.glance", settings: SettingsStore(defaults: try makeTestDefaults()),
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // What it heard.
        var looks: [Bool] = []
        // A widget is there before the feature.
        context.glances.note(\.focus, isShown: true)
        // The feature starts.
        context.offerGlance(
            \.focus,
            GlanceSource(read: { FocusGlance(name: "Work", systemImage: "briefcase") }) { looks.append($0) })
        // It hears about the widget, and can be read.
        #expect(looks == [true] && context.glances.focus?.read()?.name == "Work")
        // A second widget changes nothing.
        context.glances.note(\.focus, isShown: true)
        // The first goes.
        context.glances.note(\.focus, isShown: false)
        // Still looked at.
        #expect(looks == [true])
        // The last goes.
        context.glances.note(\.focus, isShown: false)
        // Heard.
        #expect(looks == [true, false])
        // The feature stops.
        context.resources.releaseAll()
        // Nothing to read.
        #expect(context.glances.focus == nil && !context.glances.isShown(\.focus))
    }

    /// Song words are wanted until the last one who asked is done.
    @Test func lyricRequestsAreCounted() {
        // A center.
        let glances = GlanceCenter()
        // Nobody asks.
        #expect(!glances.wantsLyrics)
        // Two do.
        let first = glances.requestLyrics()
        // The second.
        let second = glances.requestLyrics()
        // One is done.
        first.cancel()
        // Still wanted.
        #expect(glances.wantsLyrics)
        // The other too.
        second.cancel()
        // Not any more.
        #expect(!glances.wantsLyrics)
    }

    /// The next rise or set, whichever comes first.
    @Test func nextSun() {
        // A moment.
        let now = Date(timeIntervalSinceReferenceDate: 0)
        // Rises and sets around it.
        let weather = WeatherGlance(
            place: "", temperature: "", condition: "", systemImage: "", sunrises: [now - 10, now + 100],
            sunsets: [now + 50, now + 150])
        // Down first.
        #expect(weather.nextSun(after: now)?.isRise == false && weather.nextSun(after: now)?.date == now + 50)
        // Then up.
        #expect(weather.nextSun(after: now + 60)?.isRise == true)
        // Then nothing is known.
        #expect(weather.nextSun(after: now + 200) == nil)
    }

    /// One feature can run alone; the others keep their switches and come back.
    @Test func onlyFeatureRunsAlone() async throws {
        // Private settings.
        let settings = SettingsStore(defaults: try makeTestDefaults())
        // Two features.
        let registry = FeatureRegistry(
            featureTypes: [CleanTestFeature.self, LeakyTestFeature.self], settings: settings,
            permissions: PermissionsCenter(), tabs: TabRegistry())
        // Both on.
        settings[FeatureRegistry.enabledKey(for: CleanTestFeature.self)] = true
        // The other.
        settings[FeatureRegistry.enabledKey(for: LeakyTestFeature.self)] = true
        // Running.
        await registry.start()
        // Both.
        #expect(registry.instance(of: CleanTestFeature.id) != nil && registry.instance(of: LeakyTestFeature.id) != nil)
        // Only the clean one from now on; the registry hears the setting.
        settings[OnlyFeature.key] = CleanTestFeature.id.rawValue
        // The other stops, and keeps its switch.
        #expect(await eventually { registry.instance(of: LeakyTestFeature.id) == nil })
        // Still running, still switched on.
        #expect(registry.instance(of: CleanTestFeature.id) != nil && registry.isEnabled(LeakyTestFeature.self))
        // The only one is switched off: the mode doesn't count, or nothing would run.
        await registry.setEnabled(false, for: CleanTestFeature.self)
        // The other is back.
        #expect(OnlyFeature.id(in: settings) == nil && registry.instance(of: LeakyTestFeature.id) != nil)
        // The mode ends.
        settings[OnlyFeature.key] = ""
        // Everything stops with the app.
        await registry.stopAll()
    }
}
