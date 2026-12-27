// Foundation provides dates.
import Foundation
// NotchKit provides the settings, popups and permissions.
import NotchKit
// SystemBridge provides the banner double.
import SystemBridge
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import Notifications

/// NOTI-01: every app's notifications on the island.
@MainActor
struct NotificationsTests {
    /// Everything a test looks at.
    private struct Rig {
        /// The feature.
        let feature: NotificationsFeature
        /// Its services.
        let harness: FeatureHarness
        /// macOS's banners.
        let banners: MemoryNotificationBanners
        /// macOS's list.
        let store: MemoryNotificationStore
        /// The apps.
        let apps: MemoryAppDirectory
        /// Whether a Focus is on.
        let focus: SystemFocus
        /// Banners of other features.
        let claims: BannerClaims
        /// The permission answers.
        let answers: TestPermissions
        /// The center that asks them.
        let permissions: PermissionsCenter

        /// How many watch macOS's banners, and how many rules there are.
        var watching: [Int] {
            // Both from the double.
            get async {
                // One after the other.
                let watchers = await banners.watcherCount
                // Together.
                return [watchers, await banners.rules.count]
            }
        }
    }

    /// A started feature.
    /// - Parameters:
    ///   - granted: What's allowed.
    ///   - stored: What macOS's list has.
    ///   - setUp: Changes settings before the start.
    private func makeRig(
        granted: Set<Permission> = [.accessibility], stored: [StoredNotification] = [],
        setUp: (SettingsStore) -> Void = { _ in }
    ) async throws -> Rig {
        // Answers.
        let answers = TestPermissions(granted: granted)
        // The center.
        let permissions = await answers.center(knowing: [.accessibility, .fullDiskAccess])
        // Fresh services.
        let harness = FeatureHarness(NotificationsFeature.id, permissions: permissions)
        // The settings.
        setUp(harness.settings)
        // The doubles.
        let banners = MemoryNotificationBanners()
        // The list.
        let store = MemoryNotificationStore(stored)
        // Two apps.
        let apps = MemoryAppDirectory(["com.apple.mail": "Mail", "com.example.chat": "Chat"])
        // A Focus nobody knows about.
        let focus = SystemFocus()
        // Nobody else's banners.
        let claims = BannerClaims()
        // The feature.
        let feature = NotificationsFeature(
            context: harness.context,
            environment: NotificationsEnvironment(
                banners: banners, store: store, apps: apps, focus: focus,
                focusDirectory: URL(fileURLWithPath: "/nonexistent"), claims: claims, answerDelay: .milliseconds(5)))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(
            feature: feature, harness: harness, banners: banners, store: store, apps: apps, focus: focus,
            claims: claims,
            answers: answers, permissions: permissions)
    }

    /// A banner from Mail.
    private func mail(_ id: String = "1", title: String = "Anna", alert: Bool = false, actions: [BannerAction] = [])
        -> ScreenBanner
    {
        // With a text.
        ScreenBanner(
            id: id, appName: "Mail", title: title, body: "Lunch?", staysUntilAnswered: alert, actions: actions)
    }

    /// An entry in macOS's list.
    private func entry(
        _ id: Int64, _ title: String, banner: String = "", at seconds: Double = 0, request: String = "",
        wantsBanner: Bool = true
    ) -> StoredNotification {
        // From Mail.
        StoredNotification(
            id: id, bannerID: banner, bundleID: "com.apple.mail", title: title, body: "Lunch?",
            date: Date().addingTimeInterval(seconds), requestID: request, wantsBanner: wantsBanner)
    }

    /// A banner pops up once, is listed and counted, and macOS's own is hidden.
    @Test func mirrorsABanner() async throws {
        // Started.
        let rig = try await makeRig()
        // Watched and hidden.
        #expect(await rig.harness.eventually { await rig.watching == [1, 1] })
        // It slides in.
        await rig.banners.show([mail()])
        // One popup, with a card.
        #expect(rig.harness.said == ["Anna"] && rig.harness.popups.popups.first?.card != nil)
        // It changes a little.
        await rig.banners.show([mail(), mail("2", title: "Ben")])
        // Only the new one pops up.
        #expect(rig.harness.said == ["Anna", "Ben"])
        // Both are listed, newest first.
        #expect(rig.feature.model.items.map(\.title) == ["Ben", "Anna"])
        // With their app.
        #expect(rig.feature.model.items.first?.bundleID == "com.apple.mail")
        // Counted beside the notch.
        #expect(rig.harness.status.items.first?.badge == "2")
        // Looked at.
        rig.feature.model.listAppeared()
        // No number.
        #expect(rig.harness.status.items.isEmpty)
        // The rule fits any banner.
        #expect(await rig.banners.rules["notifications"]?.applies(mail()) == true)
        // Stopped.
        await rig.feature.stop()
        // macOS has its banners back, and nothing is kept.
        #expect(await rig.watching == [0, 0])
        // Nor the list.
        #expect(rig.feature.model.items.isEmpty && rig.harness.context.resources.isEmpty)
        // Nothing left behind.
        #expect(rig.harness.tabs.tabs.isEmpty && rig.harness.cards.cards.isEmpty)
    }

    /// Without Accessibility nothing is watched; granting it later is enough.
    @Test func waitsForPermission() async throws {
        // Not allowed.
        let rig = try await makeRig(granted: [])
        // The tab is there all the same.
        #expect(rig.harness.tabs.tab(id: "notifications") != nil)
        // Nothing watched.
        #expect(await rig.banners.watcherCount == 0)
        // Allowed.
        rig.answers.set(.accessibility, granted: true)
        // Noticed.
        await rig.permissions.refresh()
        // Watched.
        #expect(await rig.harness.eventually { await rig.banners.watcherCount == 1 })
        // Taken back.
        rig.answers.set(.accessibility, granted: false)
        // Noticed.
        await rig.permissions.refresh()
        // Not watched, not hidden.
        #expect(await rig.harness.eventually { await rig.watching == [0, 0] })
        // Stopped.
        await rig.feature.stop()
    }

    /// Muted apps and banners with an island of their own are left alone.
    @Test func leavesOthersAlone() async throws {
        // Mail is muted.
        let rig = try await makeRig { $0[NotificationsSettings.mutedApps] = ["com.apple.mail"] }
        // Calls belong to another feature.
        rig.claims.claim(for: "calls", as: .activity) { $0.appName == "FaceTime" }
        // Three banners.
        await rig.banners.show([])
        // All at once.
        rig.feature.show([
            mail(), ScreenBanner(id: "2", appName: "FaceTime", title: "Ben"),
            ScreenBanner(id: "3", appName: "Chat", title: "Cleo"),
        ])
        // Only the last.
        #expect(rig.harness.said == ["Cleo"] && rig.feature.model.items.map(\.title) == ["Cleo"])
        // Mail keeps its banner.
        #expect(await rig.harness.eventually { await rig.banners.rules["notifications"]?.applies(mail()) == false })
        // Unmuted.
        rig.harness.settings[NotificationsSettings.mutedApps] = []
        // Hidden from now on.
        #expect(await rig.harness.eventually { await rig.banners.rules["notifications"]?.applies(mail()) == true })
        // Everything stays with macOS.
        rig.harness.settings[NotificationsSettings.hidesBanners] = false
        // No rule.
        #expect(await rig.harness.eventually { await rig.banners.rules.isEmpty })
        // Stopped.
        await rig.feature.stop()
    }

    /// An alert waits under the notch with its buttons until it's answered.
    @Test func alertsStay() async throws {
        // Started.
        let rig = try await makeRig()
        // An AirDrop request.
        let alert = mail(alert: true, actions: [BannerAction(id: "accept", title: "Accept")])
        // On screen.
        rig.feature.show([alert])
        // No popup that goes away.
        #expect(rig.harness.said.isEmpty)
        // An activity.
        #expect(rig.harness.context.isShowingActivity(id: NotificationsFeature.alertID))
        // Its item.
        let item = try #require(rig.feature.model.items.first)
        // Accepted.
        rig.feature.model.onAction(item, "accept")
        // Through the banner.
        #expect(await rig.harness.eventually { await rig.banners.done == ["perform accept on 1"] })
        // It leaves.
        rig.feature.show([])
        // So does ours.
        #expect(!rig.harness.context.isShowingActivity(id: NotificationsFeature.alertID))
        // Stopped.
        await rig.feature.stop()
    }

    /// A button that asks for more brings the banner back on screen.
    @Test func revealsABannerThatNeedsMore() async throws {
        // Started.
        let rig = try await makeRig()
        // With a reply button.
        let alert = mail(alert: true, actions: [BannerAction(id: "reply", title: "Reply")])
        // On screen.
        rig.feature.show([alert])
        // Its item.
        let item = try #require(rig.feature.model.items.first)
        // Reply, which opens a text field in the banner.
        rig.feature.model.onAction(item, "reply")
        // Not hidden any more, and off the island.
        #expect(
            await rig.harness.eventually {
                // Shown by macOS.
                await rig.banners.rules["notifications"]?.applies(alert) == false
            })
        // Not twice.
        #expect(!rig.harness.context.isShowingActivity(id: NotificationsFeature.alertID))
        // It leaves.
        rig.feature.show([])
        // The next one with that name is hidden again.
        #expect(await rig.harness.eventually { await rig.banners.rules["notifications"]?.applies(alert) == true })
        // Stopped.
        await rig.feature.stop()
    }

    /// Opening goes through the banner while it's there, else to the app.
    @Test func opensNotifications() async throws {
        // Started.
        let rig = try await makeRig()
        // On screen.
        rig.feature.show([mail()])
        // Its item.
        let item = try #require(rig.feature.model.items.first)
        // Clicked.
        rig.feature.model.onOpen(item)
        // Through the banner.
        #expect(await rig.harness.eventually { await rig.banners.done == ["open 1"] })
        // Not twice.
        #expect(rig.apps.opened.isEmpty)
        // It has left.
        rig.feature.show([])
        // Clicked in the list.
        rig.feature.model.onOpen(item)
        // The app.
        #expect(await rig.harness.eventually { rig.apps.opened == ["com.apple.mail"] })
        // Stopped.
        await rig.feature.stop()
    }

    /// macOS's list fills ours without popups; what a Focus silences pops up only when asked for.
    @Test func readsTheList() async throws {
        // Two old ones.
        let rig = try await makeRig(
            granted: [.accessibility, .fullDiskAccess], stored: [entry(2, "Old 2"), entry(1, "Old 1", at: -60)])
        // Listed, not counted.
        #expect(await rig.harness.eventually { rig.feature.model.items.count == 2 })
        // Nothing new.
        #expect(rig.feature.model.unread == 0 && rig.harness.said.isEmpty)
        // A banner, then its entry.
        rig.feature.show([mail("A", title: "Live")])
        // The same one.
        rig.feature.take([entry(3, "Live", banner: "A"), entry(2, "Old 2")])
        // Once.
        #expect(rig.feature.model.items.filter { $0.title == "Live" }.count == 1 && rig.harness.said == ["Live"])
        // A Focus.
        rig.focus.isOn = true
        // Silenced: listed and counted only.
        rig.feature.take([entry(4, "Quiet 1")])
        // No popup.
        #expect(rig.harness.said == ["Live"] && rig.feature.model.unread == 2)
        // Wanted anyway.
        rig.harness.settings[NotificationsSettings.duringFocus] = true
        // Another.
        rig.feature.take([entry(5, "Quiet 2"), entry(4, "Quiet 1")])
        // Shown.
        #expect(rig.harness.said == ["Live", "Quiet 2"])
        // Stopped.
        await rig.feature.stop()
    }

    /// A notice macOS renews is listed and counted once, however long that goes on.
    @Test func countsARenewalOnce() async throws {
        // Started.
        let rig = try await makeRig()
        // Nothing in macOS's list yet.
        rig.feature.take([])
        // Renewed every hour: the old entry is gone each time, the new one has its own number and banner.
        for hour in 1...16 {
            // Still the same request.
            rig.feature.take([
                entry(Int64(hour), "Pills", banner: "\(hour)", at: Double(hour - 16) * 3600, request: "pills")
            ])
            // One, and one to read.
            #expect(rig.feature.model.items.count == 1 && rig.feature.model.unread == 1)
        }
        // The latest, so its banner is found.
        #expect(rig.feature.model.items.first?.id == "16")
        // Beside the notch too.
        #expect(rig.harness.status.items.first?.badge == "1")
        // The list is looked at and closed again.
        rig.feature.model.listAppeared()
        // Closed.
        rig.feature.model.listDisappeared()
        // The next one would be a banner again.
        rig.feature.take([entry(17, "Pills", banner: "17", request: "pills")])
        // Something new to see, still in one place.
        #expect(rig.feature.model.items.count == 1 && rig.feature.model.unread == 1)
        // Stopped.
        await rig.feature.stop()
    }

    /// Separate notifications count as such, also with the same words at the same time.
    @Test func countsSeparateOnes() async throws {
        // Started.
        let rig = try await makeRig()
        // Nothing in macOS's list yet.
        rig.feature.take([])
        // Two messages with one word, a second apart.
        rig.feature.take([
            entry(2, "Hi", banner: "B", request: "message 2"),
            entry(1, "Hi", banner: "A", at: -1, request: "message 1"),
        ])
        // Two.
        #expect(rig.feature.model.items.count == 2 && rig.feature.model.unread == 2)
        // An app that uses one name for a whole chat: new words are a new message.
        rig.feature.take([entry(3, "Bye", banner: "C", request: "message 2")])
        // Three.
        #expect(rig.feature.model.items.map(\.title) == ["Bye", "Hi", "Hi"] && rig.feature.model.unread == 3)
        // Another one, whose banner comes first.
        rig.feature.show([mail("D", title: "Bye")])
        // Then its entry.
        rig.feature.take([entry(4, "Bye", banner: "D", request: "message 4")])
        // Four.
        #expect(rig.feature.model.items.count == 4 && rig.feature.model.unread == 4)
        // Two that came an older way, without a name.
        rig.feature.take([entry(6, "Done", banner: "F"), entry(5, "Done", banner: "E", at: -60)])
        // Six.
        #expect(rig.feature.model.items.count == 6 && rig.feature.model.unread == 6)
        // Stopped.
        await rig.feature.stop()
    }

    /// What no app wanted a banner for is only listed; what a Focus silences counts.
    @Test func leavesQuietOnesOutOfTheNumber() async throws {
        // Started, and shows what a Focus silences.
        let rig = try await makeRig { $0[NotificationsSettings.duringFocus] = true }
        // Nothing in macOS's list yet.
        rig.feature.take([])
        // FaceTime's notice about a call nearby, renewed every 12 seconds.
        for number in 1...16 {
            // A Focus is on for some of them.
            rig.focus.isOn = number > 8
            // Only for the lock screen and Notification Center.
            rig.feature.take([
                entry(
                    Int64(number), "Call nearby", banner: "\(number)", at: Double(number - 16) * 12, request: "handoff",
                    wantsBanner: false)
            ])
        }
        // Listed once.
        #expect(rig.feature.model.items.map(\.title) == ["Call nearby"])
        // No number and no popup.
        #expect(rig.feature.model.unread == 0 && rig.harness.status.items.isEmpty && rig.harness.said.isEmpty)
        // A message the Focus silences.
        rig.feature.take([entry(17, "Anna", banner: "17", request: "message")])
        // Counted, and shown as asked for.
        #expect(rig.feature.model.unread == 1 && rig.harness.said == ["Anna"])
        // A real banner with the words of the quiet one.
        rig.feature.show([mail("18", title: "Call nearby")])
        // Its entry.
        rig.feature.take([entry(18, "Call nearby", banner: "18", request: "call")])
        // One more, not two.
        #expect(rig.feature.model.unread == 2 && rig.harness.said == ["Anna", "Call nearby"])
        // Stopped.
        await rig.feature.stop()
    }

    /// A real banner pops up each time, also when macOS renews its notice; the number stays at one.
    @Test func popsUpRenewedBanners() async throws {
        // Started.
        let rig = try await makeRig()
        // Nothing in macOS's list yet.
        rig.feature.take([])
        // Three times.
        for number in 1...3 {
            // Its banner.
            rig.feature.show([mail("\(number)", title: "Pills")])
            // Its entry.
            rig.feature.take([entry(Int64(number), "Pills", banner: "\(number)", request: "pills")])
        }
        // Seen each time.
        #expect(rig.harness.said == ["Pills", "Pills", "Pills"])
        // Listed and counted once.
        #expect(rig.feature.model.items.map(\.id) == ["3"] && rig.feature.model.unread == 1)
        // Stopped.
        await rig.feature.stop()
    }

    /// Banners don't say what they renew. The list does a moment later, and the number is one again.
    @Test func learnsWhatABannerRenews() {
        // Empty.
        let model = NotificationsModel(apps: MemoryAppDirectory())
        // A reminder, from its banner or from macOS's list.
        func pills(_ id: String, at seconds: Double, isListed: Bool, isQuiet: Bool = false) -> MirroredNotification {
            // Only the list knows the request.
            MirroredNotification(
                id: id, appName: "Mail", bundleID: "com.apple.mail", title: "Pills", subtitle: "", body: "",
                date: Date(timeIntervalSince1970: seconds), listID: isListed ? id : nil,
                requestID: isListed ? "pills" : nil, isQuiet: isQuiet)
        }
        // Yesterday's, listed.
        model.add(pills("A", at: 0, isListed: true))
        // Today's banner.
        model.add(pills("B", at: 86_400, isListed: false))
        // Two, as far as anybody knows.
        #expect(model.items.count == 2 && model.unread == 2)
        // Its entry.
        #expect(!model.add(pills("B", at: 86_400, isListed: true)))
        // One, with today's banner.
        #expect(model.items.map(\.id) == ["B"] && model.unread == 1)
        // Looked at.
        model.listAppeared()
        // Closed again.
        model.listDisappeared()
        // Once more, without a banner.
        model.add(pills("C", at: 90_000, isListed: true, isQuiet: true))
        // Seen already.
        #expect(model.items.map(\.id) == ["C"] && model.unread == 0)
        // macOS shows a banner for it after all.
        model.add(pills("C", at: 90_000, isListed: false))
        // That counts.
        #expect(model.items.map(\.id) == ["C"] && model.unread == 1)
        // The same banner a moment later.
        model.add(pills("C", at: 90_001, isListed: false))
        // Not again.
        #expect(model.unread == 1)
        // Removed by hand.
        model.remove(pills("C", at: 90_000, isListed: true))
        // Nothing left.
        #expect(model.items.isEmpty && model.unread == 0)
    }

    /// macOS gives the newest entry's number to the next one when it takes the newest out.
    @Test func noticesAReusedNumber() async throws {
        // Started.
        let rig = try await makeRig()
        // One old entry.
        rig.feature.take([entry(7, "Old", banner: "A")])
        // Not counted.
        #expect(rig.feature.model.unread == 0)
        // Another in its place, with its number.
        rig.feature.take([entry(7, "New", banner: "B")])
        // New.
        #expect(rig.feature.model.items.count == 2 && rig.feature.model.unread == 1)
        // Looked at once more.
        rig.feature.take([entry(7, "New", banner: "B")])
        // Nothing new.
        #expect(rig.feature.model.items.count == 2 && rig.feature.model.unread == 1)
        // Stopped.
        await rig.feature.stop()
    }

    /// What the user removed or cleared stays away, however often macOS's list changes. macOS keeps it.
    @Test func removedOnesStayAway() async throws {
        // Started.
        let rig = try await makeRig()
        // Three old ones; the first two were never seen as a banner.
        let old = [
            entry(3, "Old 3", banner: "C", at: -10), entry(2, "Old 2", banner: "B", at: -20),
            entry(1, "Old 1", banner: "A", at: -30),
        ]
        // Read.
        rig.feature.take(old)
        // One is removed with its ×.
        rig.feature.model.remove(try #require(rig.feature.model.items.first { $0.title == "Old 2" }))
        // Something else comes.
        let fourth = entry(4, "New 4", banner: "D")
        // macOS still has all of them.
        rig.feature.take([fourth] + old)
        // Not the removed one.
        #expect(rig.feature.model.items.map(\.title) == ["New 4", "Old 3", "Old 1"])
        // Only the new one counts.
        #expect(rig.feature.model.unread == 1 && rig.harness.status.items.first?.badge == "1")
        // "Clear list".
        rig.feature.model.clear()
        // No number.
        #expect(rig.feature.model.unread == 0 && rig.harness.status.items.isEmpty)
        // One that macOS had all the time, but too far down to be read. It moves up when others are taken out.
        let hidden = entry(0, "Older", banner: "Z", at: -40)
        // And a new one.
        rig.feature.take([entry(5, "New 5", banner: "E"), fourth] + old + [hidden])
        // Nothing from before.
        #expect(rig.feature.model.items.map(\.title) == ["New 5"] && rig.feature.model.unread == 1)
        // Looked at again and again.
        for _ in 1...5 { rig.feature.take([entry(5, "New 5", banner: "E"), fourth] + old) }
        // Still nothing.
        #expect(rig.feature.model.items.map(\.title) == ["New 5"] && rig.feature.model.unread == 1)
        // macOS was asked for nothing: Notification Center keeps them all.
        #expect(await rig.banners.done.isEmpty && rig.harness.said.isEmpty)
        // Stopped.
        await rig.feature.stop()
    }

    /// After a removal, the next one of the same app with the same words is new, whatever number macOS gives it.
    @Test func newOnesShowAfterARemoval() async throws {
        // Started.
        let rig = try await makeRig()
        // Nothing in macOS's list yet.
        rig.feature.take([])
        // A message.
        rig.feature.take([entry(7, "Hi", banner: "A", request: "message 1")])
        // Removed.
        rig.feature.model.remove(try #require(rig.feature.model.items.first))
        // No number.
        #expect(rig.feature.model.unread == 0)
        // macOS has taken it out and gives its number to the next one, which says the same.
        rig.feature.take([entry(7, "Hi", banner: "B", request: "message 2")])
        // New.
        #expect(rig.feature.model.items.map(\.id) == ["B"] && rig.feature.model.unread == 1)
        // Cleared.
        rig.feature.model.clear()
        // The same once more.
        rig.feature.take([entry(7, "Hi", banner: "C", request: "message 3")])
        // New.
        #expect(rig.feature.model.items.map(\.id) == ["C"] && rig.feature.model.unread == 1)
        // Cleared.
        rig.feature.model.clear()
        // Notification Center was emptied, so macOS begins again with a low number.
        rig.feature.take([entry(1, "Hi", banner: "D", request: "message 4")])
        // New.
        #expect(rig.feature.model.items.map(\.id) == ["D"] && rig.feature.model.unread == 1)
        // Two within a second; the first one's banner is removed before macOS's list has them.
        rig.feature.show([mail("E", title: "Yes")])
        // Removed.
        rig.feature.model.remove(try #require(rig.feature.model.items.first { $0.id == "E" }))
        // The second one's banner.
        rig.feature.show([mail("E", title: "Yes"), mail("F", title: "Yes")])
        // Both entries.
        rig.feature.take([
            entry(3, "Yes", banner: "F", request: "message 6"), entry(2, "Yes", banner: "E", request: "message 5"),
            entry(1, "Hi", banner: "D", request: "message 4"),
        ])
        // Only the second.
        #expect(rig.feature.model.items.map(\.id) == ["F", "D"] && rig.feature.model.unread == 2)
        // The first one's entry wasn't taken for the second one's, so it's remembered.
        #expect(rig.harness.settings[NotificationsSettings.removed].contains("\"E\":2"))
        // Each popped up.
        #expect(rig.harness.said == ["Yes", "Yes"])
        // Stopped.
        await rig.feature.stop()
    }

    /// A removed notice that macOS renews stays away without a banner. With one it's news again.
    @Test(arguments: [false, true]) func removedRenewals(isCleared: Bool) async throws {
        // Started.
        let rig = try await makeRig()
        // Nothing in macOS's list yet.
        rig.feature.take([])
        // FaceTime's notice about a call nearby.
        rig.feature.take([entry(1, "Call nearby", banner: "1", request: "handoff", wantsBanner: false)])
        // Its entry.
        let notice = try #require(rig.feature.model.items.first)
        // Removed, with its × or with the whole list.
        if isCleared { rig.feature.model.clear() } else { rig.feature.model.remove(notice) }
        // Renewed every few seconds, at times with a new number and at times with the old one.
        for number in 2...16 {
            // Without a banner.
            rig.feature.take([
                entry(
                    Int64(number / 2), "Call nearby", banner: "\(number)", request: "handoff", wantsBanner: false)
            ])
            // Not back.
            #expect(rig.feature.model.items.isEmpty && rig.feature.model.unread == 0)
        }
        // One without a banner that says something else.
        rig.feature.take([entry(9, "Call ended", banner: "17", request: "handoff", wantsBanner: false)])
        // Listed.
        #expect(rig.feature.model.items.map(\.title) == ["Call ended"] && rig.feature.model.unread == 0)
        // Renewed with a banner, which comes first.
        rig.feature.show([mail("18", title: "Call nearby")])
        // Then its entry.
        rig.feature.take([entry(10, "Call nearby", banner: "18", request: "handoff")])
        // News, once.
        #expect(rig.feature.model.items.map(\.id) == ["18", "17"] && rig.feature.model.unread == 1)
        // Shown.
        #expect(rig.harness.said == ["Call nearby"])
        // Renewed without one: it's wanted now, so it stays listed.
        rig.feature.take([entry(10, "Call nearby", banner: "19", request: "handoff", wantsBanner: false)])
        // Still one, not looked at yet.
        #expect(rig.feature.model.items.map(\.id) == ["19", "17"] && rig.feature.model.unread == 1)
        // Removed again.
        rig.feature.model.remove(try #require(rig.feature.model.items.first))
        // A Focus silences the next one, so only macOS's list tells of it.
        rig.feature.take([entry(10, "Call nearby", banner: "20", request: "handoff")])
        // News all the same.
        #expect(rig.feature.model.items.map(\.id) == ["20", "17"] && rig.feature.model.unread == 1)
        // Stopped.
        await rig.feature.stop()
    }

    /// What's removed while its banner is still on screen stays away, whatever else comes.
    @Test func removedBannersStayAway() async throws {
        // Started.
        let rig = try await makeRig()
        // Nothing in macOS's list yet.
        rig.feature.take([])
        // An alert that waits for an answer.
        let alert = mail("A", title: "Anna", alert: true)
        // On screen.
        rig.feature.show([alert])
        // Removed from the list.
        rig.feature.model.remove(try #require(rig.feature.model.items.first))
        // Another one comes.
        rig.feature.show([alert, mail("B", title: "Ben")])
        // Only that.
        #expect(rig.feature.model.items.map(\.title) == ["Ben"] && rig.feature.model.unread == 1)
        // The alert still waits for its answer.
        #expect(rig.harness.context.isShowingActivity(id: NotificationsFeature.alertID))
        // Notification Center is opened and closed: the banners go and come back.
        rig.feature.show([])
        // The same ones.
        rig.feature.show([alert, mail("B", title: "Ben")])
        // macOS's list has both by now.
        rig.feature.take([
            entry(2, "Ben", banner: "B", request: "message 2"), entry(1, "Anna", banner: "A", request: "message 1"),
        ])
        // Still one.
        #expect(rig.feature.model.items.map(\.title) == ["Ben"] && rig.feature.model.unread == 1)
        // One that came without a banner.
        rig.feature.take([entry(3, "Cleo", banner: "C", request: "message 3", wantsBanner: false)])
        // Removed.
        rig.feature.model.remove(try #require(rig.feature.model.items.first { $0.title == "Cleo" }))
        // macOS shows its banner after all.
        rig.feature.show([mail("C", title: "Cleo")])
        // Its entry again.
        rig.feature.take([entry(3, "Cleo", banner: "C", request: "message 3", wantsBanner: false)])
        // That's news.
        #expect(rig.feature.model.items.map(\.title) == ["Cleo", "Ben"] && rig.feature.model.unread == 2)
        // Stopped.
        await rig.feature.stop()
    }

    /// Removals outlast a restart, and nothing a notification said is stored for that.
    @Test func removalsOutlastARestart() async throws {
        // The first run.
        let first = try await makeRig()
        // What macOS has; the oldest is too far down to be read.
        let old = [
            entry(5, "Call nearby", banner: "E", at: -10, request: "handoff", wantsBanner: false),
            entry(4, "Secret 4", banner: "D", at: -20, request: "message 4"),
            entry(3, "Secret 3", banner: "C", at: -30, request: "message 3"),
        ]
        // Read.
        first.feature.take(old)
        // Cleared.
        first.feature.model.clear()
        // One more.
        let sixth = entry(6, "Secret 6", banner: "F", request: "message 6")
        // And one that stays.
        let seventh = entry(7, "Kept 7", banner: "G", request: "message 7")
        // Read.
        first.feature.take([seventh, sixth] + old)
        // One of them is removed.
        first.feature.model.remove(try #require(first.feature.model.items.first { $0.title == "Secret 6" }))
        // Quit.
        await first.feature.stop()
        // What's left behind.
        let stored = first.harness.settings[NotificationsSettings.removed]
        // Which entries, and nothing about them.
        #expect(stored.contains("\"F\":6"))
        // No words, no app and no request.
        for word in ["Secret", "Call", "Lunch", "mail", "message", "handoff", "Kept"] {
            // Nowhere.
            #expect(!stored.contains(word), "\(word)")
        }
        // Opened again.
        let second = try await makeRig { $0[NotificationsSettings.removed] = stored }
        // macOS still has everything, and an old one moved up.
        second.feature.take([seventh, sixth] + old + [entry(2, "Older", banner: "B", at: -40)])
        // Only what was there before.
        #expect(second.feature.model.items.map(\.title) == ["Kept 7"] && second.feature.model.unread == 0)
        // The call is renewed without a banner.
        second.feature.take([
            entry(8, "Call nearby", banner: "H", request: "handoff", wantsBanner: false), seventh, sixth,
        ])
        // Still away.
        #expect(second.feature.model.items.map(\.title) == ["Kept 7"] && second.feature.model.unread == 0)
        // One of the removed ones is renewed with a banner.
        second.feature.take([entry(9, "Secret 6", banner: "I", request: "message 6"), seventh])
        // News.
        #expect(second.feature.model.items.map(\.id) == ["I", "G"] && second.feature.model.unread == 1)
        // Cleared once more.
        second.feature.model.clear()
        // Quit.
        await second.feature.stop()
        // Notification Center is emptied while the app isn't running, and macOS counts from the start.
        let third = try await makeRig {
            // As the second run left it.
            $0[NotificationsSettings.removed] = second.harness.settings[NotificationsSettings.removed]
        }
        // Two new ones.
        third.feature.take([entry(2, "New 2", banner: "K"), entry(1, "New 1", banner: "J")])
        // Both listed.
        #expect(Set(third.feature.model.items.map(\.title)) == ["New 1", "New 2"])
        // Notification Center is emptied again.
        third.feature.take([])
        // Nothing left to remember.
        #expect(third.harness.settings[NotificationsSettings.removed].isEmpty)
        // Stopped.
        await third.feature.stop()
    }

    /// Only what could come back is remembered.
    @Test func forgetsWhatMacOSForgot() throws {
        // An entry as the list shows it.
        func item(_ entry: StoredNotification) -> MirroredNotification {
            // With its number.
            MirroredNotification(
                id: entry.listID, appName: "Mail", title: entry.title, subtitle: "", body: "", date: entry.date,
                listID: entry.listID, number: entry.id)
        }
        // Four entries, newest first.
        let entries = (1...4).reversed().map { entry(Int64($0), "\($0)", banner: "\($0)", at: Double($0) - 60) }
        // All removed one by one.
        var removed = RemovedNotifications()
        // Each.
        for entry in entries { removed.insert(item(entry)) }
        // macOS took the third and fourth out and has a new one. The first is too far down to be read.
        removed.tidy([entry(5, "5", banner: "5"), entries[2]])
        // Read after a restart.
        let after = RemovedNotifications(stored: try #require(removed.stored))
        // The second is there, and the first may be.
        #expect(after.has(item(entries[2])) && after.has(item(entries[3])))
        // The others are gone for good.
        #expect(!after.has(item(entries[0])) && !after.has(item(entries[1])))
        // Damaged text.
        #expect(RemovedNotifications(stored: "{").stored == nil && RemovedNotifications(stored: "").stored == nil)
        // Very many.
        for number in 1...300 { removed.insert(item(entry(Int64(number), "\(number)", banner: "\(number)"))) }
        // The latest ones.
        let many = RemovedNotifications(stored: try #require(removed.stored))
        // Not the first hundred.
        #expect(!many.has(item(entry(100, "", banner: "100"))) && many.has(item(entry(101, "", banner: "101"))))
    }

    /// Without Full Disk Access only banners are known. What was cleared then stays away once it's allowed.
    @Test func clearsBannersBeforeTheListIsRead() async throws {
        // Two notifications macOS has.
        let entries = [entry(2, "Ben", banner: "B", at: -5), entry(1, "Anna", banner: "A", at: -10)]
        // Started without it.
        let rig = try await makeRig()
        // One was seen.
        rig.feature.show([mail("B", title: "Ben")])
        // Cleared.
        rig.feature.model.clear()
        // Allowed: macOS's list is read for the first time, with a new one.
        rig.feature.take([entry(3, "Cleo", banner: "C")] + entries)
        // Nothing from before.
        #expect(rig.feature.model.items.map(\.title) == ["Cleo"])
        // Stopped.
        await rig.feature.stop()
    }

    /// A message a Focus silences counts, also when Notification Center was emptied just before.
    @Test func countsAfterNotificationCenterWasEmptied() async throws {
        // Started.
        let rig = try await makeRig()
        // Some old ones.
        rig.feature.take([entry(9, "Old 9", banner: "A", at: -10), entry(8, "Old 8", banner: "B", at: -20)])
        // Emptied; macOS counts from the start again.
        rig.feature.take([entry(1, "Anna", banner: "C")])
        // New.
        #expect(rig.feature.model.items.first?.title == "Anna" && rig.feature.model.unread == 1)
        // Stopped.
        await rig.feature.stop()
    }

    /// The list stays short, in order, and forgets what's removed.
    @Test func listKeepsOrder() {
        // Empty.
        let model = NotificationsModel(apps: MemoryAppDirectory())
        // Many.
        for number in 0..<120 {
            // A second apart, newest last.
            model.add(
                MirroredNotification(
                    id: "\(number)", appName: "Mail", title: "\(number)", subtitle: "", body: "",
                    date: Date(timeIntervalSince1970: Double(number))))
        }
        // The newest hundred.
        #expect(model.items.count == NotificationsModel.limit && model.items.first?.title == "119")
        // An older one arrives late.
        model.add(
            MirroredNotification(
                id: "late", appName: "Mail", title: "Late", subtitle: "", body: "",
                date: Date(timeIntervalSince1970: 100.5)))
        // In its place.
        #expect(model.items.firstIndex { $0.title == "Late" } == 19)
        // Emptied.
        model.clear()
        // Nothing unread.
        #expect(model.items.isEmpty && model.unread == 0)
    }
}
