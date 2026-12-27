// CoreGraphics provides CGPoint and CGRect.
import CoreGraphics
// Foundation provides dates and URLs.
import Foundation
// NotchUI provides the island's motion.
import NotchUI
// SystemBridge provides the banners and the messages.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides a lock for the made-up clock and pointer.
import os

// The features under test.
@testable import BannerPosition
@testable import Calls
@testable import MessageReply
// The islands, and where popups go.
@testable import NotchKit
@testable import Notifications
@testable import QuietPopups

/// While no island can show something, macOS shows its own banner for it; and when one can, macOS doesn't (NOTI-01,
/// NOTI-03, NOTI-04). What a feature leaves out has its banner too.
@MainActor
@Suite("Banners while the island is hidden")
struct HiddenIslandTests {
    /// Runs what's planned for later once the test's clock is there.
    private final class Timers: IslandScheduler {
        /// Something that's planned.
        final class Timer: ScheduledWork {
            /// When it runs.
            let due: ContinuousClock.Instant
            /// What it does; nil once it's over.
            var action: (@MainActor () -> Void)?

            /// Plans something.
            init(_ due: ContinuousClock.Instant, _ action: @escaping @MainActor () -> Void) {
                // Both.
                (self.due, self.action) = (due, action)
            }

            /// Never runs.
            func cancel() { action = nil }
        }

        /// The test's clock.
        private let now: () -> ContinuousClock.Instant
        /// What's planned.
        private var timers: [Timer] = []

        /// Follows a clock.
        init(now: @escaping () -> ContinuousClock.Instant) { self.now = now }

        /// Plans it.
        func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ScheduledWork {
            // By the test's clock.
            let timer = Timer(now() + .seconds(delay), action)
            // Noted.
            timers.append(timer)
            // To cancel it.
            return timer
        }

        /// The next one.
        /// - Parameter end: When the test's wait is over.
        func next(until end: ContinuousClock.Instant) -> Timer? {
            // Without the ones that are over.
            timers.removeAll { $0.action == nil }
            // The first that's due.
            return timers.filter { $0.due <= end }.min { $0.due < $1.due }
        }

        /// Whether nothing is planned.
        var isEmpty: Bool { timers.allSatisfy { $0.action == nil } }
    }

    /// Two displays with real islands but no windows, macOS's banners, and the features that hide those.
    @MainActor private final class Mac {
        /// The displays, side by side.
        private static let screens: [(id: DisplayID?, frame: CGRect)] = [
            (1, CGRect(x: 0, y: 0, width: 1512, height: 982)), (2, CGRect(x: 1512, y: 0, width: 1920, height: 1080)),
        ]

        /// Settings, tabs and the rest; its activities aren't used.
        let harness = FeatureHarness("test")
        /// The activities and popups all features share.
        let activities: ActivityCenter
        /// One island for each display.
        let islands: [IslandController]
        /// macOS's banners.
        let banners = MemoryNotificationBanners()
        /// Messages' database.
        private let store = MemoryMessagesStore([])
        /// What's in it.
        private var messages: [IncomingMessage] = []
        /// The numbers of the reactions in it.
        private var reactions: [Int64] = []
        /// Who shows which banners.
        private let claims = BannerClaims()
        /// Two apps and Messages.
        private let apps = MemoryAppDirectory([
            MessageReplyFeature.messagesApp: "Messages", "com.apple.mail": "Mail", "com.apple.FaceTime": "FaceTime",
        ])
        /// Everything allowed.
        private let permissions: PermissionsCenter
        /// The display the pointer is on.
        private let pointer = OSAllocatedUnfairLock<Int>(initialState: 1)
        /// The time for the banners, which only the test moves.
        private let clock = OSAllocatedUnfairLock(initialState: ContinuousClock.now)
        /// What waits for that time.
        let timers: Timers
        /// When the test began, by the clock and by the calendar.
        private let began = (clock: ContinuousClock.now, date: Date())
        /// Whether a Focus is on.
        let focus = SystemFocus()
        /// macOS's own list.
        private let list = MemoryNotificationStore([])
        /// The app in front, by bundle ID.
        var frontApp: String?
        /// What runs.
        private var features: [any Feature] = []

        /// Starts with both islands on screen and the pointer on the first display.
        init() async {
            // Allowed.
            permissions = await TestPermissions(granted: [.accessibility, .fullDiskAccess]).center(
                knowing: [.accessibility, .fullDiskAccess])
            // By the test's clock.
            timers = Timers { [clock] in clock.withLock { $0 } }
            // In the middle of the pointer's display.
            activities = ActivityCenter(
                islandReach: IslandReach(pointer: { [pointer] in
                    // The first one or the second.
                    CGPoint(x: pointer.withLock { $0 } == 1 ? 700 : 2500, y: 500)
                }), now: { [clock] in clock.withLock { $0 } })
            // The islands.
            islands = [1, 2].map { [settings = harness.settings] id in
                // Without a window.
                IslandController(
                    displayID: id,
                    layout: IslandLayout(
                        geometry: NotchGeometry(
                            screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                            notchRect: CGRect(x: 663, y: 950, width: 186, height: 32), hasHardwareNotch: true)),
                    settings: settings, motion: MotionSystem(readSystemReduceMotion: { true }),
                    scheduler: TaskIslandScheduler(), input: SystemIslandInputMonitor())
            }
            // Popups go where the coordinator sends them.
            activities.popupHandler = { [weak self] popup in
                // One or all.
                for island in self?.targets ?? [] { island.showPopup(popup) }
            }
            // And away.
            activities.dismissPopupHandler = { [islands] id in for island in islands { island.dismissPopup(id: id) } }
            // On screen.
            for display in [1, 2] { hide([], on: display) }
        }

        /// The islands a popup goes to.
        private var targets: [IslandController] {
            // One or all.
            harness.settings[DisplaySettings.popupsFollowPointer]
                ? [islands[pointer.withLock { $0 } - 1]] : islands
        }

        /// The services of a feature.
        private func context(_ id: FeatureID) -> FeatureContext {
            // All share the islands.
            FeatureContext(
                featureID: id, settings: harness.settings, permissions: permissions, tabs: harness.tabs,
                buttons: harness.buttons, status: harness.status, activities: activities, homeCards: harness.cards,
                commands: harness.commands, screenLock: harness.screenLock, glances: harness.glances)
        }

        /// Starts a feature and waits until it has told the banners what it wants.
        private func start<F: Feature>(_ feature: F) async throws -> F {
            // How many had a rule.
            let before = await banners.rules.count
            // Started.
            try await feature.start()
            // Stopped later.
            features.append(feature)
            // One more.
            #expect(await harness.eventually { await self.banners.rules.count == before + 1 })
            // Running.
            return feature
        }

        /// Message Replies.
        func startMessages() async throws -> MessageReplyFeature {
            // With the made-up messages.
            try await start(
                MessageReplyFeature(
                    context: context(MessageReplyFeature.id),
                    environment: MessageReplyEnvironment(
                        store: store, banners: banners, claims: claims, people: MemoryPersonFinder([:]), apps: apps,
                        runner: ScriptRecorder(), focus: focus,
                        focusDirectory: URL(fileURLWithPath: "/nonexistent"),
                        frontmost: { [weak self] in self?.frontApp }, copy: { _ in },
                        now: { [weak self] in self?.now ?? Date() }, scheduler: timers)))
        }

        /// Quiet Popups, which has no rule for the banners.
        func startQuiet() async throws -> QuietPopupsFeature {
            // With the Focus of the test.
            let feature = QuietPopupsFeature(
                context: context(QuietPopupsFeature.id), focus: focus, directory: URL(fileURLWithPath: "/nonexistent"))
            // Started.
            try await feature.start()
            // Stopped later.
            features.append(feature)
            // Running.
            return feature
        }

        /// Notifications, with an empty list from macOS.
        func startNotifications() async throws -> NotificationsFeature {
            // On the same Mac.
            try await start(
                NotificationsFeature(
                    context: context(NotificationsFeature.id),
                    environment: NotificationsEnvironment(
                        banners: banners, store: list, apps: apps, focus: focus,
                        focusDirectory: URL(fileURLWithPath: "/nonexistent"), claims: claims,
                        answerDelay: .milliseconds(5))))
        }

        /// Calls.
        func startCalls() async throws -> CallsFeature {
            // Nobody records.
            try await start(
                CallsFeature(
                    context: context(CallsFeature.id),
                    environment: CallsEnvironment(
                        banners: banners, microphones: MemoryMicrophoneUse(), control: MemoryCallControl(works: true),
                        audio: MemoryAudioHardware(devices: []), people: MemoryPersonFinder([:]), apps: apps,
                        claims: claims, connecting: .seconds(60), hangingUp: .milliseconds(30))))
        }

        /// Banner Position, with a corner.
        func startPosition(_ place: BannerPlace) async throws {
            // Where they go.
            harness.settings[BannerPositionSettings.place] = place
            // No Dock.
            _ = try await start(
                BannerPositionFeature(
                    context: context(BannerPositionFeature.id), banners: banners, dockHeight: { 0 }))
        }

        /// Hides an island, or shows it, and notes it as the coordinator does.
        /// - Parameters:
        ///   - reasons: Why; none shows it.
        ///   - display: Which one.
        func hide(_ reasons: Set<IslandHideReason>, on display: Int = 1) {
            // The island.
            islands[display - 1].setHideReasons(reasons)
            // The note.
            activities.islandReach.update(
                DisplayCoordinator.reach(
                    of: Self.screens, islands: islands,
                    followsPointer: harness.settings[DisplaySettings.popupsFollowPointer]))
        }

        /// Puts the pointer on a display.
        func point(at display: Int) { pointer.withLock { $0 = display } }

        /// Lets time pass for the banners; everything that came before has settled then.
        func wait(_ time: Duration = .seconds(10)) {
            // Until then.
            let end = clock.withLock { $0 } + time
            // What's planned before that, each at its time.
            while let timer = timers.next(until: end) {
                // It's that late.
                clock.withLock { $0 = timer.due }
                // What it does.
                let action = timer.action
                // Once.
                timer.cancel()
                // Now.
                action?()
            }
            // The rest.
            clock.withLock { $0 = end }
        }

        /// The date by the test's clock.
        var now: Date { began.date + (clock.withLock { $0 } - began.clock) / .seconds(1) }

        /// Has a message come into the database.
        /// - Parameters:
        ///   - text: What it says; its conversation has the same name.
        ///   - feature: Who reads it.
        ///   - age: How long it was on its way, in seconds.
        func receive(_ text: String, with feature: MessageReplyFeature, age: TimeInterval = 0) async {
            // One more.
            messages.append(
                IncomingMessage(id: nextID, handle: "+15550100", text: text, chatID: text, date: now - age))
            // In the database.
            await store.set(messages, notices: reactions)
            // It changed.
            feature.look()
            // Read, and shown or not.
            await feature.work.finish()
        }

        /// Has a reaction to a message come into the database.
        /// - Parameter feature: Who reads it.
        func react(with feature: MessageReplyFeature) async {
            // One more.
            reactions.append(nextID)
            // In the database.
            await store.set(messages, notices: reactions)
            // It changed.
            feature.look()
            // Read.
            await feature.work.finish()
        }

        /// The number of what comes next into the database.
        private var nextID: Int64 {
            // Counted together.
            Int64(messages.count + reactions.count + 1)
        }

        /// Has macOS's own list name a message.
        /// - Parameters:
        ///   - text: What it says.
        ///   - id: The banner it has, if macOS shows one.
        ///   - feature: Who reads the list.
        func list(_ text: String, as id: String, with feature: NotificationsFeature) {
            // The only entry.
            feature.take(
                [
                    StoredNotification(
                        id: Int64(messages.count), bannerID: id, bundleID: MessageReplyFeature.messagesApp,
                        title: "+15550100", body: text, date: now)
                ], readAt: now)
        }

        /// The banners on screen, all from Messages.
        /// - Parameter ids: Their names.
        func slideIn(_ ids: String...) async {
            // By the app's name.
            await banners.show(ids.map { ScreenBanner(id: $0, appName: "Messages", title: "+15550100", body: $0) })
        }

        /// Whether macOS shows its banners.
        var showsBanners: Bool {
            // Not moved away.
            get async { await !banners.isHidden }
        }

        /// Whether nothing hides, moves or follows the banners.
        var isLeftAlone: Bool {
            get async {
                // Who listens.
                let watchers = await banners.watcherCount
                // Nobody, and no rules.
                return await banners.rules.isEmpty && watchers == 0
            }
        }

        /// What a card says that can be seen on a display.
        /// - Parameter display: The display.
        func card(on display: Int = 1) -> String? {
            // Shorthand.
            let island = islands[display - 1]
            // Not one that waits or is hidden.
            return island.presentation == .popup && island.popup?.card != nil ? island.popup?.title : nil
        }

        /// Everything off again.
        func stop() async {
            // Each feature.
            for feature in features { await feature.stop() }
            // macOS has its banners back, and nobody listens.
            #expect(await isLeftAlone)
            // The islands' timers.
            for island in islands { island.tearDown() }
        }
    }

    /// Whatever hides the island, a message is seen: in macOS's banner, and only there. Once the island is back the next
    /// one is on the island, and only there.
    @Test(arguments: IslandHideReason.allCases) func messagesWhileHidden(_ reason: IslandHideReason) async throws {
        // Two displays; the second one doesn't matter to a popup.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // Hidden.
        mac.hide([reason])
        // The message is read.
        await mac.receive("One", with: feature)
        // Its banner slides in.
        await mac.slideIn("1")
        // Seen there.
        #expect(await mac.showsBanners && mac.card() == nil)
        // It has left, and the island is back.
        await mac.banners.show([])
        // A while later.
        mac.wait()
        // Back.
        mac.hide([])
        // Nothing comes late.
        #expect(mac.card() == nil)
        // The next one.
        await mac.receive("Two", with: feature)
        // Its banner.
        await mac.slideIn("2")
        // Only on the island.
        #expect(await !mac.showsBanners && mac.card() == "+15550100: Two")
        // Stopped.
        await mac.stop()
    }

    /// The island comes back between a message and its banner, in either order: it's seen once, and the banner isn't
    /// taken away while it's read.
    @Test(arguments: [true, false]) func comesBackInBetween(isReadFirst: Bool) async throws {
        // Two displays.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // A video.
        mac.hide([.fullScreen])
        // One half.
        if isReadFirst { await mac.receive("One", with: feature) } else { await mac.slideIn("1") }
        // The video is over a second later.
        mac.wait(.seconds(1))
        // Back, and the bridge has looked again.
        mac.hide([])
        // The other half.
        if isReadFirst { await mac.slideIn("1") } else { await mac.receive("One", with: feature) }
        // Only the banner.
        #expect(await mac.showsBanners && mac.card() == nil)
        // The next one comes while it's there: macOS has one window for both.
        await mac.receive("Two", with: feature)
        // Both.
        await mac.slideIn("1", "2")
        // Only the banners.
        #expect(await mac.showsBanners && mac.card() == nil)
        // Stopped.
        await mac.stop()
    }

    /// The island goes away while a card is up: macOS's banner comes back for the rest of its time, and the card doesn't
    /// come back with the island. An answer somebody has begun does.
    @Test(arguments: [false, true]) func goesWithACard(isAnswering: Bool) async throws {
        // Two displays.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // On the island.
        await mac.receive("One", with: feature)
        // Its banner.
        await mac.slideIn("1")
        // Only there.
        #expect(await !mac.showsBanners && mac.card() == "+15550100: One")
        // Half an answer.
        if isAnswering { feature.card(for: "One")?.reply = "On my w" }
        // A video.
        mac.hide([.fullScreen])
        // Back on screen.
        #expect(await mac.harness.eventually { await mac.showsBanners })
        // The card is put away right after that.
        #expect(await mac.harness.eventually { (mac.islands[0].popup == nil) == !isAnswering })
        // The video was a short one.
        mac.hide([])
        // Not twice, and no answer is lost.
        #expect(mac.card() == (isAnswering ? "+15550100: One" : nil))
        // With what was typed.
        if isAnswering { #expect(feature.card(for: "One")?.reply == "On my w") }
        // Stopped.
        await mac.stop()
    }

    /// The card is up and the island goes before the banner has come: the banner stays, and the card doesn't come back.
    @Test func bannerComesAfterTheIslandWent() async throws {
        // Two displays.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // On the island.
        await mac.receive("One", with: feature)
        // A video.
        mac.hide([.fullScreen])
        // The banner.
        await mac.slideIn("1")
        // Only the banner.
        #expect(await mac.showsBanners && mac.islands[0].popup == nil)
        // Stopped.
        await mac.stop()
    }

    /// The open panel and the lock screen aren't a hidden island: the card waits there, and macOS's banner isn't shown.
    /// An island that's out on request over a video is one, because it hides again when its panel closes.
    @Test func waitingIsNotHidden() async throws {
        // Two displays.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // The panel is open.
        mac.islands[0].send(.toggle)
        // A message.
        await mac.receive("One", with: feature)
        // Its banner.
        await mac.slideIn("1")
        // It waits.
        #expect(await !mac.showsBanners && mac.card() == nil)
        // Closed.
        mac.islands[0].send(.toggle)
        // There it is.
        #expect(mac.card() == "+15550100: One")
        // Read.
        mac.islands[0].dismissPopup()
        // A while later.
        await mac.banners.show([])
        // Settled.
        mac.wait()
        // On the lock screen.
        mac.islands[0].setLocked(true)
        // A message.
        await mac.receive("Two", with: feature)
        // Its banner.
        await mac.slideIn("2")
        // It waits.
        #expect(await !mac.showsBanners && mac.card() == nil)
        // Unlocked.
        mac.islands[0].setLocked(false)
        // There it is.
        #expect(mac.card() == "+15550100: Two")
        // Read.
        mac.islands[0].dismissPopup()
        // A while later.
        await mac.banners.show([])
        // Settled.
        mac.wait()
        // A video, and the shortcut opens the island over it.
        mac.hide([.fullScreen])
        // Open.
        mac.islands[0].send(.toggle)
        // A message.
        await mac.receive("Three", with: feature)
        // Its banner.
        await mac.slideIn("3")
        // Seen beside the panel.
        #expect(await mac.showsBanners)
        // Closed and hidden.
        mac.islands[0].send(.toggle)
        // The video is over.
        mac.hide([])
        // Not twice.
        #expect(mac.card() == nil)
        // Stopped.
        await mac.stop()
    }

    /// With a video on one display, the pointer decides where a message goes. With popups on every display, the other
    /// island is enough.
    @Test func twoDisplays() async throws {
        // Two displays.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // A video on the first one, where the pointer is.
        mac.hide([.fullScreen], on: 1)
        // A message.
        await mac.receive("One", with: feature)
        // Its banner.
        await mac.slideIn("1")
        // macOS shows it.
        #expect(await mac.showsBanners && mac.card(on: 2) == nil)
        // A while later.
        await mac.banners.show([])
        // Settled.
        mac.wait()
        // The pointer is on the second one.
        mac.point(at: 2)
        // A message.
        await mac.receive("Two", with: feature)
        // The pointer goes to the video before its banner comes.
        mac.point(at: 1)
        // The banner.
        await mac.slideIn("2")
        // The card is still there, so that's enough.
        #expect(await !mac.showsBanners && mac.card(on: 2) == "+15550100: Two")
        // A while later.
        await mac.banners.show([])
        // Settled.
        mac.wait()
        // Popups on every display.
        mac.harness.settings[DisplaySettings.popupsFollowPointer] = false
        // Noted.
        mac.hide([.fullScreen], on: 1)
        // A message, with the pointer on the video.
        await mac.receive("Three", with: feature)
        // Its banner.
        await mac.slideIn("3")
        // On the second display only.
        #expect(await !mac.showsBanners && mac.card(on: 2) == "+15550100: Three" && mac.card() == nil)
        // Stopped.
        await mac.stop()
    }

    /// Without "Hide the macOS banner" both show, as the user wants, and nothing is held back.
    @Test func bannersThatAreNotHidden() async throws {
        // Two displays.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // macOS keeps its banners.
        mac.harness.settings[MessageReplySettings.hidesBanner] = false
        // Nothing hides or follows them.
        #expect(await mac.harness.eventually { await mac.isLeftAlone })
        // A video.
        mac.hide([.fullScreen])
        // The banner.
        await mac.slideIn("1")
        // The video is over.
        mac.hide([])
        // The message is read.
        await mac.receive("One", with: feature)
        // Both.
        #expect(await mac.showsBanners && mac.card() == "+15550100: One")
        // Stopped.
        await mac.stop()
    }

    /// With Notifications on as well, a message is still seen while the island is hidden, and only once. Mail's
    /// notifications are listed and counted all the time, whoever shows them.
    @Test func withNotifications() async throws {
        // Two displays.
        let mac = await Mac()
        // Notifications.
        let notifications = try await mac.startNotifications()
        // Message Replies.
        let feature = try await mac.startMessages()
        // Mail's.
        func mail(_ id: String) -> ScreenBanner { ScreenBanner(id: id, appName: "Mail", title: id, body: "Lunch?") }
        // One on the island.
        await mac.banners.show([mail("M1")])
        // Only there.
        #expect(await !mac.showsBanners && mac.card() == "M1")
        // A video.
        mac.hide([.fullScreen])
        // macOS shows it for the rest of its time.
        #expect(await mac.harness.eventually { await mac.showsBanners && mac.islands[0].popup == nil })
        // Another one.
        await mac.banners.show([mail("M1"), mail("M2")])
        // macOS shows both.
        #expect(await mac.showsBanners && mac.islands[0].popup == nil)
        // They've left.
        await mac.banners.show([])
        // Settled.
        mac.wait()
        // A message.
        await mac.receive("One", with: feature)
        // Its banner, with one from Mail.
        await mac.banners.show([
            ScreenBanner(id: "1", appName: "Messages", title: "+15550100", body: "One"), mail("M3"),
        ])
        // macOS shows both: the other feature doesn't hide what this one leaves.
        #expect(await mac.showsBanners && mac.islands[0].popup == nil)
        // The video is over, and nothing comes twice.
        mac.hide([])
        // The banners stay.
        #expect(await mac.showsBanners && mac.card() == nil)
        // They've left.
        await mac.banners.show([])
        // Settled.
        mac.wait()
        // Mail and a message, both on the island.
        await mac.banners.show([mail("M4")])
        // Its card.
        #expect(await !mac.showsBanners && mac.card() == "M4")
        // The message.
        await mac.receive("Two", with: feature)
        // Both banners.
        await mac.banners.show([
            mail("M4"), ScreenBanner(id: "2", appName: "Messages", title: "+15550100", body: "Two"),
        ])
        // Neither is shown by macOS.
        #expect(await !mac.showsBanners && mac.card() == "+15550100: Two")
        // Each of Mail's is listed once.
        #expect(notifications.model.items.map(\.title) == ["M4", "M3", "M2", "M1"])
        // And counted.
        #expect(mac.harness.status.items.first?.badge == "4")
        // Stopped.
        await mac.stop()
    }

    /// A card that finds no island gives the banners on screen back, and with them goes every feature's card that macOS
    /// shows now.
    @Test func oneFeatureTellsTheOther() async throws {
        // Two displays.
        let mac = await Mac()
        // Notifications.
        _ = try await mac.startNotifications()
        // Message Replies.
        let feature = try await mac.startMessages()
        // A video on the first display, the pointer on the second.
        mac.hide([.fullScreen], on: 1)
        // There.
        mac.point(at: 2)
        // One from Mail.
        await mac.banners.show([ScreenBanner(id: "M1", appName: "Mail", title: "M1")])
        // On the second island.
        #expect(await !mac.showsBanners && mac.card(on: 2) == "M1")
        // The pointer goes to the video, and a message is read there.
        mac.point(at: 1)
        // It has no island.
        await mac.receive("One", with: feature)
        // macOS has to show it, and has one window for all.
        #expect(await mac.harness.eventually { await mac.showsBanners && mac.islands[1].popup == nil })
        // Stopped.
        await mac.stop()
    }

    /// A ringing call is always seen: macOS has it while no island is there, and gives it back as often as needed. An
    /// alert that waits for an answer does the same.
    @Test(arguments: [true, false]) func callsAndAlerts(isCall: Bool) async throws {
        // Two displays.
        let mac = await Mac()
        // Calls, or Notifications.
        if isCall { _ = try await mac.startCalls() } else { _ = try await mac.startNotifications() }
        // FaceTime rings, or AirDrop asks.
        let banner = ScreenBanner(
            id: "call", appName: isCall ? "FaceTime" : "AirDrop", title: "+1 555 010 0199", staysUntilAnswered: true,
            actions: [BannerAction(id: "a", title: "Accept"), BannerAction(id: "d", title: "Decline")])
        // A video, on both displays.
        for display in [1, 2] { mac.hide([.fullScreen], on: display) }
        // It comes.
        await mac.banners.show([banner])
        // Seen.
        #expect(await mac.showsBanners)
        // The island is back while it rings.
        mac.hide([], on: 2)
        // Its activity is there too, so macOS doesn't have to.
        #expect(await mac.harness.eventually { await !mac.showsBanners })
        // With its buttons.
        #expect(mac.activities.arrangement.primary?.takesClicks == true)
        // Longer than a card is waited for.
        mac.wait()
        // Gone again.
        mac.hide([.userHidden], on: 2)
        // Seen.
        #expect(await mac.harness.eventually { await mac.showsBanners })
        // Stopped.
        await mac.stop()
    }

    /// A banner that macOS shows goes where Banner Position wants it, and one the island has stays hidden.
    @Test func bannerPositionStillWorks() async throws {
        // Two displays.
        let mac = await Mac()
        // In the lower left corner.
        try await mac.startPosition(.bottomLeft)
        // Message Replies.
        let feature = try await mac.startMessages()
        // A message.
        await mac.receive("One", with: feature)
        // Where macOS puts it.
        let frame = CGRect(x: 1152, y: 49, width: 344, height: 73)
        // Its banner.
        await mac.banners.show([ScreenBanner(id: "1", appName: "Messages", title: "", frame: frame)])
        // Hiding wins.
        #expect(await !mac.showsBanners)
        // A video.
        mac.hide([.fullScreen])
        // In its corner.
        #expect(await mac.harness.eventually { await mac.banners.origin == CGPoint(x: -1136, y: 844) })
        // Stopped.
        await mac.stop()
    }

    // MARK: What Message Replies leaves out

    /// Why Message Replies leaves a message out.
    enum LeftOut: CaseIterable {
        /// Messages is in front, with another conversation open.
        case inFront
        /// A Focus is on that lets this person through, and messages aren't shown during a Focus.
        case focus
        /// The same, but messages are shown then, and Quiet Popups holds the card.
        case held
        /// It was on its way for too long.
        case old
    }

    /// A message that Message Replies leaves out is in macOS's banner, and only there, whichever half of it comes first.
    /// Nothing of it comes later, and the next one that isn't left out is only on the island.
    @Test(arguments: LeftOut.allCases, [true, false]) func leftOut(_ reason: LeftOut, isReadFirst: Bool) async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // The feature that holds cards, and messages that show during a Focus.
        let quiet = reason == .held ? try await mac.startQuiet() : nil
        // As the user wants.
        mac.harness.settings[MessageReplySettings.duringFocus] = reason == .held
        // Writing to somebody else.
        if reason == .inFront { mac.frontApp = MessageReplyFeature.messagesApp }
        // At work.
        if reason == .focus || reason == .held { mac.focus.isOn = true }
        // Ten minutes, or none.
        let age: TimeInterval = reason == .old ? 600 : 0
        // One half.
        if isReadFirst { await mac.receive("One", with: feature, age: age) } else { await mac.slideIn("1") }
        // The banner doesn't wait for the message to be read, except for one that turns out to be old.
        if !isReadFirst, reason != .old { #expect(await mac.harness.eventually { await mac.showsBanners }) }
        // A second and a half later.
        mac.wait(.milliseconds(1500))
        // The other half.
        if isReadFirst { await mac.slideIn("1") } else { await mac.receive("One", with: feature, age: age) }
        // Seen there.
        #expect(await mac.harness.eventually { await mac.showsBanners } && mac.card() == nil)
        // Not kept for later either.
        #expect(quiet?.held.isEmpty ?? true)
        // It has left.
        await mac.banners.show([])
        // A while later.
        mac.wait()
        // Another app is in front.
        mac.frontApp = nil
        // After work.
        mac.focus.isOn = false
        // Nothing comes late.
        #expect(mac.card() == nil)
        // The next one.
        await mac.receive("Two", with: feature)
        // Its banner.
        await mac.slideIn("2")
        // Only on the island.
        #expect(await !mac.showsBanners && mac.card() == "+15550100: Two")
        // Stopped.
        await mac.stop()
    }

    /// The user goes to Messages or leaves it between a message's two halves: it's seen once all the same.
    @Test(arguments: [true, false], [true, false])
    func changesInBetween(startsInFront: Bool, isReadFirst: Bool) async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // In Messages, or not.
        mac.frontApp = startsInFront ? MessageReplyFeature.messagesApp : nil
        // One half.
        if isReadFirst { await mac.receive("One", with: feature) } else { await mac.slideIn("1") }
        // A second later.
        mac.wait(.seconds(1))
        // The other way.
        mac.frontApp = startsInFront ? nil : MessageReplyFeature.messagesApp
        // The other half.
        if isReadFirst { await mac.slideIn("1") } else { await mac.receive("One", with: feature) }
        // Left out by either half: it's in the banner.
        #expect(await mac.harness.eventually { await mac.showsBanners })
        // The card goes right after that.
        await feature.work.finish()
        // Not both.
        #expect(await mac.showsBanners && mac.card() == nil)
        // Stopped.
        await mac.stop()
    }

    /// During a Focus, somebody it doesn't let through has no banner, so Quiet Popups keeps that card for afterwards.
    /// Somebody it lets through is in macOS's banner, and isn't said once more.
    @Test func heldWithoutABanner() async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // Quiet Popups.
        let quiet = try await mac.startQuiet()
        // Messages show during a Focus.
        mac.harness.settings[MessageReplySettings.duringFocus] = true
        // At work.
        mac.focus.isOn = true
        // One that macOS keeps quiet.
        await mac.receive("Quiet", with: feature)
        // Kept.
        #expect(quiet.held.map(\.title) == ["+15550100: Quiet"] && mac.card() == nil)
        // A few minutes later.
        mac.wait(.seconds(300))
        // One that's let through.
        await mac.receive("Urgent", with: feature)
        // Its banner.
        await mac.slideIn("1")
        // Seen there, and the first one is still kept.
        #expect(await mac.showsBanners && quiet.held.map(\.title) == ["+15550100: Quiet"])
        // It has left.
        await mac.banners.show([])
        // After work.
        mac.focus.isOn = false
        // Only what nobody has seen.
        #expect(mac.card() == "+15550100: Quiet")
        // Stopped.
        await mac.stop()
    }

    /// While the user writes in Messages, its messages have no banner. What another app says right after one is on the
    /// island as always, and only there.
    @Test func othersAreNotLeftOut() async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Notifications.
        _ = try await mac.startNotifications()
        // Message Replies.
        let feature = try await mac.startMessages()
        // In the conversation.
        mac.frontApp = MessageReplyFeature.messagesApp
        // An answer comes.
        await mac.receive("One", with: feature)
        // One from Mail, a second later.
        mac.wait(.seconds(1))
        // Its banner.
        await mac.banners.show([ScreenBanner(id: "M1", appName: "Mail", title: "M1")])
        // Only on the island.
        #expect(await !mac.showsBanners && mac.card() == "M1")
        // A message from another conversation, which has a banner.
        await mac.receive("Two", with: feature)
        // Both.
        await mac.banners.show([
            ScreenBanner(id: "M1", appName: "Mail", title: "M1"), ScreenBanner(id: "2", appName: "Messages", title: ""),
        ])
        // macOS has one window for both, so Mail's card goes.
        #expect(await mac.showsBanners && mac.card() == nil)
        // Stopped.
        await mac.stop()
    }

    /// A card that waits for the Mac to be unlocked isn't given up for a later message that's left out.
    @Test func waitingCardStays() async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // On the lock screen.
        for island in mac.islands { island.setLocked(true) }
        // A message.
        await mac.receive("One", with: feature)
        // Its banner.
        await mac.slideIn("1")
        // It waits.
        #expect(await !mac.showsBanners && mac.card() == nil)
        // The banner has left.
        await mac.banners.show([])
        // Half an hour later.
        mac.wait(.seconds(1800))
        // A Focus came on by itself.
        mac.focus.isOn = true
        // Somebody it lets through.
        await mac.receive("Two", with: feature)
        // The banner.
        await mac.slideIn("2")
        // macOS has that one.
        #expect(await mac.showsBanners)
        // Unlocked.
        for island in mac.islands { island.setLocked(false) }
        // The first one is still there.
        #expect(mac.card() == "+15550100: One")
        // Stopped.
        await mac.stop()
    }

    /// Notifications can show what a Focus keeps quiet. A message the Focus lets through is in macOS's banner already,
    /// so it isn't on the island as well, whether macOS's list or the banner comes first.
    @Test(arguments: [true, false]) func notificationsDuringAFocus(isListedFirst: Bool) async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Notifications.
        let notifications = try await mac.startNotifications()
        // Also what a Focus keeps quiet.
        mac.harness.settings[NotificationsSettings.duringFocus] = true
        // Message Replies, which leaves messages out then.
        let feature = try await mac.startMessages()
        // What was there before.
        notifications.take([], readAt: mac.now)
        // A while later.
        mac.wait()
        // At work.
        mac.focus.isOn = true
        // The message is read.
        await mac.receive("One", with: feature)
        // macOS's list says so too.
        if isListedFirst { mac.list("One", as: "1", with: notifications) }
        // Its banner.
        await mac.slideIn("1")
        // Afterwards.
        if !isListedFirst { mac.list("One", as: "1", with: notifications) }
        // Only the banner, at once: a card would run out by itself after a while.
        #expect(await mac.showsBanners && mac.card() == nil)
        // Listed once.
        #expect(notifications.model.items.map(\.body) == ["One"])
        // A while later.
        await mac.banners.show([])
        // Settled.
        mac.wait()
        // One that the Focus keeps quiet.
        await mac.receive("Two", with: feature)
        // Only in macOS's list.
        mac.list("Two", as: "2", with: notifications)
        // On the island, as the user wants.
        #expect(mac.card() == "+15550100")
        // Stopped.
        await mac.stop()
    }

    // MARK: What isn't a message

    /// A banner for something that isn't a message is seen, and only there. A reaction is in the database, so its banner
    /// stays from the start, or comes back once that's read. Of anything else, such as "not delivered", only the banner
    /// is known, so it comes back after two seconds. The next message is only on the island again.
    @Test(arguments: [(true, true), (true, false), (false, false)])
    func noticesAreSeen(isInDatabase: Bool, isReadFirst: Bool) async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // The reaction is read first.
        if isReadFirst {
            // Read.
            await mac.react(with: feature)
            // Its banner takes its time.
            mac.wait(.milliseconds(1900))
        }
        // The banner.
        await mac.slideIn("Loved")
        // On screen from the start, or away while it could still be for a message.
        #expect(await mac.showsBanners == isReadFirst)
        // Not quite two seconds.
        mac.wait(.milliseconds(1900))
        // Whatever that did.
        await feature.work.finish()
        // Nothing has changed.
        #expect(await mac.showsBanners == isReadFirst)
        // Read now, or its time is up.
        if isInDatabase, !isReadFirst { await mac.react(with: feature) } else { mac.wait(.milliseconds(100)) }
        // Whatever that did.
        await feature.work.finish()
        // Seen there, and nowhere else.
        #expect(await mac.showsBanners && mac.card() == nil)
        // The rest of its time.
        mac.wait(.milliseconds(2900))
        // Whatever that did.
        await feature.work.finish()
        // It stayed.
        #expect(await mac.showsBanners && mac.card() == nil)
        // It has left.
        await mac.banners.show([])
        // A while later.
        mac.wait()
        // A message.
        await mac.receive("One", with: feature)
        // Its banner.
        await mac.slideIn("One")
        // Longer than a banner waits.
        mac.wait(.seconds(4))
        // Whatever that did.
        await feature.work.finish()
        // Only on the island.
        #expect(await !mac.showsBanners && mac.card() == "+15550100: One")
        // Stopped.
        await mac.stop()
    }

    /// Two normal messages stay on the island for as long as their banners are there, whichever half of them comes first
    /// and however late, also when macOS hides what they say.
    @Test(arguments: [true, false], [true, false])
    func messagesStayOnTheIsland(isReadFirst: Bool, hidesWords: Bool) async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // A message's banner.
        func banner(_ text: String) -> ScreenBanner {
            // With its words or without.
            ScreenBanner(id: text, appName: "Messages", title: "+15550100", body: hidesWords ? "iMessage" : text)
        }
        // One half.
        if isReadFirst { await mac.receive("One", with: feature) } else { await mac.banners.show([banner("One")]) }
        // Nearly two seconds later.
        mac.wait(.milliseconds(1900))
        // The other half.
        if isReadFirst { await mac.banners.show([banner("One")]) } else { await mac.receive("One", with: feature) }
        // The next one, right after that.
        if isReadFirst { await mac.receive("Two", with: feature) }
        // Its banner.
        await mac.banners.show([banner("One"), banner("Two")])
        // Nearly two seconds later.
        mac.wait(.milliseconds(1900))
        // Read.
        if !isReadFirst { await mac.receive("Two", with: feature) }
        // Until the banners leave, and longer.
        for _ in 0..<6 {
            // Half a second.
            mac.wait(.milliseconds(500))
            // Whatever that did.
            await feature.work.finish()
            // Only on the island.
            #expect(await !mac.showsBanners && mac.card() == "+15550100: Two")
        }
        // Stopped.
        await mac.stop()
    }

    /// macOS takes up to three seconds to show a banner for something that's in the database already. A message is only
    /// on the island all the same, also when its banner doesn't have its words, and a reaction's banner is never taken
    /// away.
    @Test(arguments: [2.5, 3], [true, false]) func bannersComeLate(after delay: Double, hidesWords: Bool) async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // A message.
        await mac.receive("One", with: feature)
        // Its banner takes its time.
        mac.wait(.seconds(delay))
        // There it is.
        await mac.banners.show([
            ScreenBanner(id: "1", appName: "Messages", title: "", body: hidesWords ? "iMessage" : "One")
        ])
        // Until it leaves.
        for _ in 0..<10 {
            // Whatever that did.
            await feature.work.finish()
            // Only on the island.
            #expect(await !mac.showsBanners && mac.card() == "+15550100: One")
            // Half a second.
            mac.wait(.milliseconds(500))
        }
        // It has left.
        await mac.banners.show([])
        // Read.
        mac.islands[0].dismissPopup()
        // A while later.
        mac.wait()
        // A reaction.
        await mac.react(with: feature)
        // Its banner takes its time.
        mac.wait(.seconds(delay))
        // There it is.
        await mac.banners.show([
            ScreenBanner(id: "2", appName: "Messages", title: "", body: hidesWords ? "iMessage" : "Loved")
        ])
        // Until it leaves.
        for _ in 0..<10 {
            // From the start.
            #expect(await mac.showsBanners && mac.card() == nil)
            // Half a second.
            mac.wait(.milliseconds(500))
            // Whatever that did.
            await feature.work.finish()
        }
        // Stopped.
        await mac.stop()
    }

    /// Nobody has a banner when banners are off for Messages in macOS. A message right after a reaction is on the island
    /// all the same.
    @Test func reactionWithoutABanner() async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // A reaction.
        await mac.react(with: feature)
        // A message.
        await mac.receive("One", with: feature)
        // There it is.
        #expect(mac.card() == "+15550100: One")
        // Stopped.
        await mac.stop()
    }

    /// Banners that stay until they're closed come again when the user has looked at Notification Center. One whose
    /// message was on the island stays away; one without a message is seen again.
    @Test func comesAgain() async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // A message.
        await mac.receive("One", with: feature)
        // Its banner.
        await mac.slideIn("One")
        // An hour later.
        mac.wait(.seconds(3600))
        // Notification Center is open.
        await mac.banners.show([])
        // Closed.
        await mac.slideIn("One")
        // Longer than a banner waits.
        mac.wait(.seconds(3))
        // Whatever that did.
        await feature.work.finish()
        // That was on the island.
        #expect(await !mac.showsBanners)
        // Closed by the user.
        await mac.banners.show([])
        // A while later.
        mac.wait()
        // Something else.
        await mac.slideIn("Not delivered")
        // Its time is up.
        mac.wait(.seconds(2))
        // An hour later.
        mac.wait(.seconds(3600))
        // Notification Center is open.
        await mac.banners.show([])
        // Closed.
        await mac.slideIn("Not delivered")
        // Whatever that did.
        await feature.work.finish()
        // Still there.
        #expect(await mac.showsBanners)
        // Stopped.
        await mac.stop()
    }

    /// Nothing waits any more once the banners aren't hidden, or the feature is off.
    @Test(arguments: [true, false]) func stopsWaiting(isTurnedOff: Bool) async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // Something that isn't a message.
        await mac.slideIn("Not delivered")
        // It has two seconds.
        #expect(!mac.timers.isEmpty)
        // Off, or macOS keeps its banners.
        if isTurnedOff { await feature.stop() } else { mac.harness.settings[MessageReplySettings.hidesBanner] = false }
        // No longer.
        #expect(mac.timers.isEmpty)
        // Nothing hides it.
        #expect(await mac.harness.eventually { await mac.isLeftAlone })
        // macOS has it.
        #expect(await mac.showsBanners)
        // Stopped.
        await mac.stop()
    }

    /// With Notifications on as well, a reaction's banner is seen once, too: no feature hides what's left to macOS.
    @Test func reactionWithNotifications() async throws {
        // Two displays, both with an island.
        let mac = await Mac()
        // Notifications.
        _ = try await mac.startNotifications()
        // Message Replies.
        let feature = try await mac.startMessages()
        // Mail's banner.
        let mail = ScreenBanner(id: "M1", appName: "Mail", title: "M1")
        // Its card.
        await mac.banners.show([mail])
        // Only there.
        #expect(await !mac.showsBanners && mac.card() == "M1")
        // "Not delivered".
        await mac.banners.show([mail, ScreenBanner(id: "1", appName: "Messages", title: "+15550100", body: "!")])
        // Its time is up.
        mac.wait(.seconds(2))
        // macOS has one window for both, so Mail's card goes.
        #expect(await mac.harness.eventually { await mac.showsBanners && mac.card() == nil })
        // Whatever else that did.
        await feature.work.finish()
        // It stays.
        #expect(await mac.showsBanners && mac.card() == nil)
        // Stopped.
        await mac.stop()
    }

    /// When a message and something else come, and how.
    struct Beside: Sendable, CustomTestStringConvertible {
        /// Whether the other thing is in the database, as a reaction is.
        let isInDatabase: Bool
        /// Whether macOS hides what messages say.
        let hidesWords: Bool

        /// For the list of tests.
        var testDescription: String {
            // Both.
            "\(isInDatabase ? "a reaction" : "not delivered"), \(hidesWords ? "without" : "with") words"
        }
    }

    /// A normal message next to something that isn't one, in every order of their rows and banners: the message is seen
    /// on the island or in its banner, never both and never neither, and the other banner is seen, too.
    @Test(arguments: [
        Beside(isInDatabase: true, hidesWords: false), Beside(isInDatabase: true, hidesWords: true),
        Beside(isInDatabase: false, hidesWords: false), Beside(isInDatabase: false, hidesWords: true),
    ])
    func besideAMessage(_ kind: Beside) async throws {
        // In half seconds: a row and its banner, which comes up to three seconds later or up to two seconds before it.
        let halves = [(0, 0), (0, 1), (0, 4), (0, 5), (0, 6), (1, 0), (4, 0)]
        // The message comes after three seconds.
        for (row, slid) in halves.map({ ($0.0 + 6, $0.1 + 6) }) {
            // The other thing from three seconds before to four seconds after it. Without a row only its banner counts.
            for (otherRow, otherSlid) in (0...14).flatMap({ start in
                // Each order.
                (kind.isInDatabase ? halves : [(0, 0)]).map { ($0.0 + start, $0.1 + start) }
            }) {
                // One case.
                try await besideAMessage(
                    kind, row: row, slid: slid, otherRow: kind.isInDatabase ? otherRow : nil, otherSlid: otherSlid)
            }
        }
    }

    /// One order of a message and something else.
    /// - Parameters:
    ///   - kind: What macOS and the database say.
    ///   - row: When the message is in the database, in half seconds.
    ///   - slid: When its banner comes.
    ///   - otherRow: When the other thing is in the database; nil if never.
    ///   - otherSlid: When the other banner comes.
    private func besideAMessage(_ kind: Beside, row: Int, slid: Int, otherRow: Int?, otherSlid: Int) async throws {
        // The case, for a failure.
        let name = "row \(row), banner \(slid), other row \(otherRow ?? -1), other banner \(otherSlid)"
        // Two displays, both with an island.
        let mac = await Mac()
        // Message Replies.
        let feature = try await mac.startMessages()
        // When the message was seen, and when the other banner was.
        var seen: (message: [Int], other: [Int]) = ([], [])
        // Until everything has left; macOS has a banner for five seconds.
        for time in 0..<max(slid, otherSlid) + 11 {
            // The message.
            if time == row { await mac.receive("One", with: feature) }
            // The other thing.
            if time == otherRow { await mac.react(with: feature) }
            // Which banners are there.
            let hasBanner = (slid..<slid + 10).contains(time)
            // The other one.
            let hasOther = (otherSlid..<otherSlid + 10).contains(time)
            // On screen, the older one first.
            let banners = [
                (
                    slid, hasBanner,
                    ScreenBanner(id: "1", appName: "Messages", title: "", body: kind.hidesWords ? "iMessage" : "One")
                ),
                (
                    otherSlid, hasOther,
                    ScreenBanner(id: "2", appName: "Messages", title: "", body: kind.hidesWords ? "iMessage" : "Loved")
                ),
            ].filter(\.1).sorted { $0.0 < $1.0 }.map(\.2)
            // The bridge tells about changes only.
            if [slid, slid + 10, otherSlid, otherSlid + 10].contains(time) { await mac.banners.show(banners) }
            // Whatever that did.
            await feature.work.finish()
            // What can be seen.
            let shows = await mac.showsBanners
            // The card.
            let hasCard = mac.card() != nil
            // Never both.
            #expect(!(hasCard && shows && hasBanner), "\(name): both at \(time)")
            // One of them.
            if hasCard || (shows && hasBanner) { seen.message.append(time) }
            // The other banner.
            if shows, hasOther { seen.other.append(time) }
            // The clock.
            mac.wait(.milliseconds(500))
            // Whatever that did.
            await feature.work.finish()
        }
        // The message, long enough to read.
        #expect(seen.message.count >= 6, "\(name): the message at \(seen.message)")
        // In the database: from when both halves are there at the latest, until macOS takes the banner away.
        if let otherRow {
            // All of that, without a gap.
            let expected = Array(max(otherRow, otherSlid)..<otherSlid + 10)
            // It can be there before, because of the message.
            #expect(seen.other.suffix(expected.count) == expected[...], "\(name): the other at \(seen.other)")
        } else {
            // The message can be taken for this banner's: it has none yet and was read at about that time.
            let isTaken = slid > otherSlid && (otherSlid - 10...otherSlid + 4).contains(row)
            // Without words nobody can tell the two banners apart, and most are for messages. With words this one is known
            // once the message's own banner is there. At any other time it waits two seconds.
            let start = isTaken ? (kind.hidesWords ? otherSlid + 10 : max(otherSlid + 4, slid)) : otherSlid + 4
            // Until macOS takes it away.
            let expected = Array(start..<max(start, otherSlid + 10))
            // It can be there before.
            #expect(seen.other.suffix(expected.count) == expected[...], "\(name): the other at \(seen.other)")
        }
        // Stopped.
        await mac.stop()
    }
}
