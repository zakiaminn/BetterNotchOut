// Foundation provides dates and UUID.
import Foundation
// NotchKit provides the Feature protocol, popups and activities.
import NotchKit
// NotchUI provides RGBAColor.
import NotchUI
// SwiftUI provides AnyView.
import SwiftUI
// SystemBridge reads the banners and macOS's list.
import SystemBridge

/// What mirroring notifications needs from the outside world.
struct NotificationsEnvironment {
    /// The banners macOS shows.
    var banners: any NotificationBannerWatching
    /// The list macOS keeps.
    var store: any NotificationStoreReading
    /// Names and icons.
    var apps: any AppDirectory
    /// Whether a Focus is on.
    var focus: SystemFocus
    /// Where the Focus database is.
    var focusDirectory: URL
    /// Banners other features show.
    var claims: BannerClaims
    /// How long a banner may take to leave after one of its buttons was used.
    var answerDelay: Duration

    /// The real world.
    @MainActor static var live: NotificationsEnvironment {
        // Real banners.
        NotificationsEnvironment(
            banners: NotificationBannerBridge.shared, store: NotificationStoreBridge.shared,
            apps: SystemAppDirectory.shared, focus: .shared, focusDirectory: FocusDatabase.directory, claims: .shared,
            answerDelay: .milliseconds(700))
    }
}

/// Shows every app's notifications on the island: as a popup, in a tab, on Home and as a number
/// beside the notch (NOTI-01). Alerts with buttons, like an AirDrop request, stay until answered.
@MainActor
final class NotificationsFeature: Feature {
    /// Stable key; also names its settings (`notifications.*`) and its tab.
    static let id: FeatureID = "notifications"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Notifications", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Shows every app's notifications on the island and lists them in a tab.", bundle: .texts)
    }
    /// The number beside the notch.
    static let badgeID = "notifications.unread"
    /// The alert that waits for an answer.
    static let alertID = "notifications.alert"
    /// Above music and downloads, below calls and timers.
    static let alertPriority = ActivityPriority(rawValue: 850)
    /// Red, like macOS's badges.
    static let badgeColor = RGBAColor(red: 1, green: 0.27, blue: 0.23)
    /// How many of macOS's own list are read at the start.
    static let historyLimit = 30

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The outside world.
    private let environment: NotificationsEnvironment
    /// What the views show.
    let model: NotificationsModel
    /// Turns the bridge on and off in order.
    private let work = WorkQueue()
    /// The banners on screen, as last told.
    private var banners: [ScreenBanner] = []
    /// Notifications already shown as a popup.
    private var shown: Set<String> = []
    /// Banners brought back on screen, because one of their buttons asks for more.
    private var revealed: Set<String> = []
    /// The popups for the banners on screen, by the banner's ID.
    private var cards: [String: UUID] = [:]
    /// The number beside the notch, while shown.
    private var badge: ResourceLedger.Token?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // Real banners.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: NotificationsEnvironment) {
        // Kept.
        self.context = context
        // Kept.
        self.environment = environment
        // An empty list.
        model = NotificationsModel(apps: environment.apps)
    }

    /// Adds the tab and card, and mirrors banners once Accessibility is granted.
    func start() async throws {
        // What the views ask for.
        connectModel()
        // What was removed before stays away.
        model.begin(removed: context.settings[NotificationsSettings.removed])
        // The tab.
        context.addTab(
            IslandTab(id: "notifications", title: Self.displayName, systemImage: "bell.badge", preferredHeight: 260) {
                [model] in NotificationsTabView(model: model)
            })
        // The card.
        context.addHomeCard(
            HomeCard(
                id: "notifications", title: Self.displayName, systemImage: "bell.badge", order: 70,
                showsByDefault: false
            ) { [model] span in NotificationsHomeView(model: model, span: span) })
        // The number follows its setting.
        context.onSettingChange(NotificationsSettings.showsBadge) { [weak self] _ in self?.updateBadge() }
        // Whether macOS's banners are hidden follows these two.
        context.onSettingChange(NotificationsSettings.hidesBanners) { [weak self] _ in self?.updateRule() }
        // Muted apps keep theirs.
        context.onSettingChange(NotificationsSettings.mutedApps) { [weak self] _ in self?.updateRule() }
        // Installed apps' names, for icons.
        context.resources.task { [apps = environment.apps] in await apps.prepare() }
        // Banners.
        context.whileGranted(
            [.accessibility], begin: { [weak self] in self?.beginMirroring() ?? [] },
            end: { [weak self] in self?.show([]) })
        // macOS's own list, which also has what came quietly.
        context.whileGranted([.fullDiskAccess], begin: { [weak self] in self?.beginReading() ?? [] })
        // Noted.
        context.logger.info("notifications started")
    }

    /// Lets go of everything and forgets the notifications.
    func stop() async {
        // The tab, the watchers and the rule.
        context.resources.releaseAll()
        // The bridge is off when this returns.
        await work.finish()
        // Nothing is kept.
        model.end()
        // Nor here.
        banners = []
        // Nor here.
        shown = []
        // Nor here.
        revealed = []
        // Nor here.
        cards = [:]
        // Taken down with the rest.
        badge = nil
        // Noted.
        context.logger.info("notifications stopped")
    }

    // MARK: - Banners

    /// Starts reading and hiding banners.
    /// - Returns: What to release when Accessibility goes away.
    private func beginMirroring() -> [ResourceLedger.Token] {
        // The bridge.
        let bridge = environment.banners
        // What it needs to stop.
        var watch: UUID?
        // Start watching.
        work.add { [weak self] in watch = await bridge.watch { banners in self?.show(banners) } }
        // And hiding.
        updateRule()
        // Both end together.
        return [
            // An island went away or came back: the bridge looks again.
            context.onBannerHandoverChange { [weak self] in self?.updateRule() },
            context.resources.track(.observer) { [work] in
                // After whatever is under way.
                work.add {
                    // No more news.
                    if let watch { await bridge.unwatch(watch) }
                    // macOS shows its banners again.
                    await bridge.setRule(nil, for: Self.id.rawValue)
                }
            },
        ]
    }

    /// Hides macOS's banners, or leaves them alone, as the settings say.
    private func updateRule() {
        // Only with permission; without it the bridge couldn't move them anyway.
        guard context.permissions.state(of: .accessibility) == .granted else { return }
        // The bridge.
        let bridge = environment.banners
        // Nothing hidden.
        guard context.settings[NotificationsSettings.hidesBanners] else {
            // The rule goes.
            work.add { await bridge.setRule(nil, for: Self.id.rawValue) }
            // Done.
            return
        }
        // Names, because banners don't say more.
        let muted = Set(
            context.settings[NotificationsSettings.mutedApps].compactMap { environment.apps.name(of: $0)?.lowercased() }
        )
        // Brought back for an answer.
        let revealed = revealed
        // What an island has, macOS doesn't have to show.
        let rule = BannerRule(
            .hide,
            fits: { [handover = context.bannerHandover, claims = environment.claims, id = Self.id] banners in
                // How each is shown.
                handover.hides(banners) { banner in
                    // As the feature does it that claims it.
                    if let form = claims.form(of: banner) { return form }
                    // Not at all: muted, or brought back.
                    if muted.contains(banner.appName.lowercased()) || revealed.contains(banner.id) { return nil }
                    // Under the notch until it's answered, or as a popup.
                    return banner.staysUntilAnswered ? .activity : .card(id)
                }
            })
        // Set.
        work.add { [weak self] in
            // Also moves what's on screen.
            await bridge.setRule(rule, for: Self.id.rawValue)
            // What macOS shows now isn't shown here as well.
            self?.putCardsAway()
        }
    }

    /// Takes down the popups of banners that macOS shows, because their island was hidden. They'd come back with it.
    private func putCardsAway() {
        // Banners that aren't hidden show in any case, as the user wants.
        guard context.settings[NotificationsSettings.hidesBanners] else { return }
        // Each that's the banner's now.
        for (bannerID, popupID) in cards where context.bannerHandover.isLeftToMacOS(bannerID) {
            // Once.
            cards[bannerID] = nil
            // Wherever it is.
            context.dismissPopup(id: popupID)
        }
    }

    /// Follows the banners on screen.
    /// - Parameter banners: All of them.
    func show(_ banners: [ScreenBanner]) {
        // Kept.
        self.banners = banners
        // Their buttons work now.
        model.onScreen = Set(banners.map(\.id))
        // A popup whose banner has left just runs out.
        cards = cards.filter { model.onScreen.contains($0.key) }
        // Ones brought back that have left.
        if !revealed.isSubset(of: model.onScreen) {
            // Forgotten.
            revealed.formIntersection(model.onScreen)
            // Hidden from now on again.
            updateRule()
        }
        // Each that is ours.
        for banner in banners where isOurs(banner) {
            // In the list.
            let item = item(for: banner)
            // Added, or filled in.
            model.add(item)
            // Alerts stay under the notch instead; everything else pops up once.
            if !banner.staysUntilAnswered { cards[banner.id] = pop(item, hasBanner: true) ?? cards[banner.id] }
        }
        // The newest alert, if any.
        updateAlert()
        // A banner that came after the island was hidden brings the ones before it back.
        putCardsAway()
    }

    /// Whether a banner is shown here: not for muted apps, nor when another feature shows it.
    /// - Parameter banner: The banner.
    private func isOurs(_ banner: ScreenBanner) -> Bool {
        // Not a call or a message with its own island, and not muted.
        !environment.claims.isClaimed(banner) && !isMuted(environment.apps.bundleID(named: banner.appName))
    }

    /// Whether an app is muted.
    /// - Parameter bundleID: The app, if known.
    private func isMuted(_ bundleID: String?) -> Bool {
        // Unknown apps never are.
        bundleID.map(context.settings[NotificationsSettings.mutedApps].contains) ?? false
    }

    /// A banner as a notification.
    /// - Parameter banner: The banner.
    private func item(for banner: ScreenBanner) -> MirroredNotification {
        // Its words, now.
        MirroredNotification(
            id: banner.id, appName: banner.appName, bundleID: environment.apps.bundleID(named: banner.appName),
            title: banner.title, subtitle: banner.subtitle, body: banner.body, date: Date(), actions: banner.actions)
    }

    /// Shows a notification as a popup, once, unless macOS shows it because no island can.
    /// - Parameters:
    ///   - item: The notification.
    ///   - hasBanner: Whether macOS has a banner for it.
    /// - Returns: The popup, if there is one.
    @discardableResult
    private func pop(_ item: MirroredNotification, hasBanner: Bool) -> UUID? {
        // Once, also when it comes from both sides.
        guard shown.insert(item.id).inserted else { return nil }
        // Hidden there or shown there, never both. Banners that aren't hidden show in any case, as the user wants.
        if hasBanner, context.settings[NotificationsSettings.hidesBanners],
            !context.bannerHandover.takesCard(of: Self.id)
        {
            // macOS's banner is enough. It's in the list, and it counts.
            return nil
        }
        // To take it down.
        let id = UUID()
        // Its view.
        let card = IslandPopupCard(
            size: NotificationCardView.size(for: item),
            expandsOnHover: context.settings[NotificationsSettings.size] == .compact,
            leading: { [model] in AnyView(NotificationIcon(model: model, item: item, size: 18)) },
            content: { [model, weak context] in
                // The card.
                NotificationCardView(model: model, item: item) { context?.dismissPopup(id: id) }
            })
        // One line while small; macOS has decided already that it may interrupt.
        context.showPopup(
            IslandPopup(
                systemImage: "bell.badge.fill", title: item.title.isEmpty ? item.appName : item.title,
                duration: context.settings[NotificationsSettings.seconds], importance: .urgent, card: card, id: id))
        // To take it down when macOS shows it after all.
        return id
    }

    /// Shows the newest alert that waits for an answer, or none.
    private func updateAlert() {
        // Ours, waiting, and not brought back on screen already.
        let waiting = banners.filter { $0.staysUntilAnswered && isOurs($0) && !revealed.contains($0.id) }
        // None.
        guard let alert = waiting.first else {
            // Gone.
            context.hideActivity(id: Self.alertID)
            // Done.
            return
        }
        // As in the list.
        let item = item(for: alert)
        // How many more.
        let more = waiting.count - 1
        // Under the closed notch, with its buttons.
        context.showActivity(
            LiveActivity(
                id: Self.alertID, priority: Self.alertPriority, tabID: "notifications", wingWidth: 96,
                leading: { [model] in NotificationIcon(model: model, item: item, size: 20) },
                trailing: {
                    // Others behind it.
                    Text(verbatim: more > 0 ? "+\(more)" : "").font(.caption.weight(.semibold)).monospacedDigit()
                }, minimal: { [model] in NotificationIcon(model: model, item: item, size: 18) },
                belowHeight: NotificationAlertView.height,
                below: { [model] in AnyView(NotificationAlertView(model: model, item: item)) }, takesClicks: true))
    }

    // MARK: - macOS's list

    /// Starts reading macOS's list and following it.
    /// - Returns: What to release when Full Disk Access goes away.
    private func beginReading() -> [ResourceLedger.Token] {
        // How things stand.
        read()
        // On every new one.
        let watcher = FileWatcher(environment.store.files) { [weak self] in self?.read() }
        // Both, and whether a Focus is on.
        return [
            context.resources.track(.observer) { watcher.cancel() },
            context.resources.own(environment.focus.follow(directory: environment.focusDirectory)),
        ]
    }

    /// Reads the newest entries.
    private func read() {
        // The list.
        let store = environment.store
        // One at a time.
        work.add { [weak self] in
            // Whatever comes from now on may be missing in the answer.
            let start = Date()
            // Unreadable, or stopped meanwhile.
            guard let entries = await store.recent(Self.historyLimit), let self else { return }
            // Taken in.
            take(entries, readAt: start)
        }
    }

    /// Takes in what macOS's list has.
    /// - Parameters:
    ///   - entries: The newest, newest first.
    ///   - date: When macOS was asked for them.
    func take(_ entries: [StoredNotification], readAt date: Date = Date()) {
        // Everything is old the first time.
        let lastLook = model.lastLook
        // The first look says whether macOS's list has what this relies on; numbers only.
        if lastLook == nil {
            // Whose renewals can be told.
            let named = entries.count { !$0.requestID.isEmpty }
            // The ones that never count.
            let quiet = entries.count { !$0.wantsBanner }
            // Noted.
            context.logger.notice(
                "macOS lists \(entries.count) entries, \(named) with a name, \(quiet) without a banner")
        }
        // Remembered for next time. An empty list has no newest entry, but what came before it stays old.
        model.lastLook = NotificationLook(
            number: entries.first?.id ?? lastLook?.number ?? 0, listID: entries.first?.listID ?? lastLook?.listID ?? "",
            date: date)
        // Oldest first, so the newest pops up last.
        for entry in entries.reversed() where !isMuted(entry.bundleID) {
            // With the app's real name.
            let item = MirroredNotification(
                id: entry.listID, appName: environment.apps.name(of: entry.bundleID) ?? entry.bundleID,
                bundleID: entry.bundleID, title: entry.title, subtitle: entry.subtitle, body: entry.body,
                date: entry.date, listID: entry.listID, number: entry.id,
                requestID: entry.requestID.isEmpty ? nil : entry.requestID, isQuiet: !entry.wantsBanner)
            // Whether it was there at the last look.
            let isOld = lastLook?.had(item) ?? true
            // Known ones only learn what the list knows, and one that wanted no banner wasn't silenced.
            guard model.add(item, isOld: isOld), !isOld, !item.isQuiet else { continue }
            // Quiet because of a Focus, and wanted anyway.
            if context.settings[NotificationsSettings.duringFocus], environment.focus.wantsQuiet {
                // macOS shows nothing for it, unless the Focus lets it through. Its banner may be there already, or it
                // comes and the popup goes: a message that Message Replies leaves out stays in macOS's banner.
                cards[item.id] = pop(item, hasBanner: model.onScreen.contains(item.id)) ?? cards[item.id]
            }
        }
        // What macOS took out can't come back.
        model.tidyRemoved(entries)
    }

    // MARK: - Answers

    /// Connects the views' buttons.
    private func connectModel() {
        // The number.
        model.onUnreadChange = { [weak self] in self?.updateBadge() }
        // What was removed.
        model.onRemovedChange = { [weak self] in self?.store(removed: $0) }
        // Opening.
        model.onOpen = { [weak self] item in self?.open(item) }
        // A button of its own.
        model.onAction = { [weak self] item, action in self?.answer(item, with: action) }
        // Closing.
        model.onClose = { [banners = environment.banners] item in Task { await banners.close(item.id) } }
    }

    /// Writes down what was removed; nothing is written when nothing changed.
    /// - Parameter removed: The text to store, or nil when there's nothing.
    private func store(removed: String?) {
        // Something to remember.
        if let removed {
            // For the next start.
            context.settings[NotificationsSettings.removed] = removed
        } else {
            // Nothing is left behind.
            context.settings.reset(NotificationsSettings.removed)
        }
    }

    /// Opens a notification: through its banner when it's still there, which leads to the right
    /// place in the app, else just the app.
    /// - Parameter item: The notification.
    private func open(_ item: MirroredNotification) {
        // The open panel would be in the way.
        context.closeIsland()
        // The bridge and the apps.
        let (bridge, apps) = (environment.banners, environment.apps)
        // Whether macOS still shows it.
        let isOnScreen = model.onScreen.contains(item.id)
        // Ask, then fall back.
        Task {
            // Through the banner.
            if isOnScreen, await bridge.open(item.id) { return }
            // The app.
            if let bundleID = item.bundleID { apps.open(bundleID) }
        }
    }

    /// Uses one of a notification's buttons. One that asks for more, like a reply, keeps the banner
    /// open; it comes back on screen then.
    /// - Parameters:
    ///   - item: The notification.
    ///   - action: The button.
    private func answer(_ item: MirroredNotification, with action: String) {
        // The bridge and the wait.
        let (bridge, delay) = (environment.banners, environment.answerDelay)
        // Press, then look.
        context.resources.task { [weak self] in
            // Pressed.
            guard await bridge.perform(action, on: item.id) else { return }
            // Most leave right away.
            try? await Task.sleep(for: delay)
            // Gone, or we are.
            guard let self, !Task.isCancelled, model.onScreen.contains(item.id) else { return }
            // Brought back.
            revealed.insert(item.id)
            // By not hiding it.
            updateRule()
            // The island makes room for it.
            updateAlert()
        }
    }

    /// Shows, changes or removes the number beside the notch.
    private func updateBadge() {
        // Nothing to show.
        guard context.settings[NotificationsSettings.showsBadge], model.unread > 0 else {
            // Taken down.
            if let badge { context.resources.release(badge) }
            // Forgotten.
            badge = nil
            // Done.
            return
        }
        // The number, in red.
        let item = IslandStatusItem(
            id: Self.badgeID, systemImage: "bell.fill", tint: Self.badgeColor,
            badge: model.unread > 99 ? "99+" : "\(model.unread)", priority: 5,
            accessibilityLabel: String(localized: "\(model.unread) new notifications", bundle: .texts))
        // Changed in place, or shown.
        if badge != nil { context.updateStatus(item) } else { badge = context.showStatus(item) }
    }
}
