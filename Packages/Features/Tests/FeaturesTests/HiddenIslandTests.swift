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

/// While no island can show something, macOS shows its own banner for it; and when one can, macOS doesn't (NOTI-01,
/// NOTI-03, NOTI-04).
@MainActor
@Suite("Banners while the island is hidden")
struct HiddenIslandTests {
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
        /// What runs.
        private var features: [any Feature] = []

        /// Starts with both islands on screen and the pointer on the first display.
        init() async {
            // Allowed.
            permissions = await TestPermissions(granted: [.accessibility, .fullDiskAccess]).center(
                knowing: [.accessibility, .fullDiskAccess])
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
                        runner: ScriptRecorder(), focus: SystemFocus(),
                        focusDirectory: URL(fileURLWithPath: "/nonexistent"), frontmost: { nil }, copy: { _ in },
                        now: { Date() })))
        }

        /// Notifications, without macOS's list.
        func startNotifications() async throws -> NotificationsFeature {
            // Only banners.
            try await start(
                NotificationsFeature(
                    context: context(NotificationsFeature.id),
                    environment: NotificationsEnvironment(
                        banners: banners, store: MemoryNotificationStore([]), apps: apps, focus: SystemFocus(),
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
        func wait(_ time: Duration = .seconds(10)) { clock.withLock { $0 += time } }

        /// Has a message come into the database.
        /// - Parameters:
        ///   - text: What it says; its conversation has the same name.
        ///   - feature: Who reads it.
        func receive(_ text: String, with feature: MessageReplyFeature) async {
            // One more.
            messages.append(
                IncomingMessage(
                    id: Int64(messages.count + 1), handle: "+15550100", text: text, chatID: text, date: Date()))
            // In the database.
            await store.set(messages)
            // It changed.
            feature.look()
            // Read, and shown or not.
            await feature.work.finish()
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
}
