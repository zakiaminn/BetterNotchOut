// AppKit provides the pasteboard and running apps.
import AppKit
// NotchKit provides the Feature protocol, popups and lookups.
import NotchKit
// QuickMessage runs scripts for Messages.
import QuickMessage
// SwiftUI provides the settings rows.
import SwiftUI
// SystemBridge provides the messages and banners.
import SystemBridge

/// The settings for answering messages (NOTI-04).
enum MessageReplySettings {
    /// How long a message shows.
    static let seconds = SettingKey<Double>("messageReply.seconds", default: 8)
    /// Hide the banner macOS shows for the same message (needs Accessibility).
    static let hidesBanner = SettingKey<Bool>("messageReply.hidesBanner", default: true)
    /// Show messages while a Focus is on.
    static let duringFocus = SettingKey<Bool>("messageReply.duringFocus", default: false)
}

/// What answering messages needs from the outside world.
struct MessageReplyEnvironment {
    /// The messages.
    var store: any MessagesStoreReading
    /// The banners macOS shows.
    var banners: any NotificationBannerWatching
    /// Banners shown here, so mirroring leaves them out.
    var claims: BannerClaims
    /// Finds who wrote.
    var people: any PersonFinding
    /// Names of apps.
    var apps: any AppDirectory
    /// Sends answers.
    var runner: any AppleScriptRunning
    /// Whether a Focus is on.
    var focus: SystemFocus
    /// Where the Focus database is.
    var focusDirectory: URL
    /// The app in front, by bundle ID.
    var frontmost: @MainActor () -> String?
    /// Copies a code.
    var copy: @MainActor (String) -> Void
    /// The time.
    var now: @MainActor () -> Date
    /// Runs something a little later.
    var scheduler: any IslandScheduler

    /// The real world.
    @MainActor static var live: MessageReplyEnvironment {
        // Real everything.
        MessageReplyEnvironment(
            store: MessagesStoreBridge.shared, banners: NotificationBannerBridge.shared, claims: .shared,
            people: SystemPersonFinder(), apps: SystemAppDirectory.shared, runner: OSAScriptRunner(), focus: .shared,
            focusDirectory: FocusDatabase.directory,
            frontmost: { NSWorkspace.shared.frontmostApplication?.bundleIdentifier },
            copy: { code in
                // The one everyone uses.
                let pasteboard = NSPasteboard.general
                // Emptied.
                pasteboard.clearContents()
                // Clipboard managers are asked not to keep it: it's good once.
                pasteboard.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
                // The digits.
                pasteboard.setString(code, forType: .string)
            }, now: { Date() }, scheduler: TaskIslandScheduler())
    }
}

/// Shows new messages from Messages on the island, with a field to answer right there and a button
/// for one-time codes (NOTI-04).
@MainActor
final class MessageReplyFeature: Feature {
    /// Stable key; also names its settings (`messageReply.*`).
    static let id: FeatureID = "messageReply"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// The messages are behind Full Disk Access.
    static var requiredPermissions: Set<Permission> {
        // Reading ~/Library/Messages needs it.
        [.fullDiskAccess]
    }
    /// Names and pictures come from Contacts, where that's allowed.
    static var permissionDescriptors: [PermissionDescriptor] {
        // Known before the feature runs, or its page couldn't show the row. This asks for nothing.
        [.contacts]
    }
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Message Replies", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Read and answer new messages on the island.", bundle: .texts)
    }
    /// Messages.
    static let messagesApp = "com.apple.MobileSMS"
    /// How old a message may be to show: what came while the Mac slept is no news.
    static let freshness: TimeInterval = 120
    /// How much a message matters: Quiet Popups may keep it for later.
    private static let importance = PopupImportance.notice
    /// How far apart a message and its banner come at most, in seconds.
    private static let apart = BannerHandover.patience / .seconds(1)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The outside world.
    private let environment: MessageReplyEnvironment
    /// Reads, and turns the bridge on and off, in order; tests wait for it.
    let work = WorkQueue()
    /// The newest message already seen; nil until the first look.
    private var newest: Int64?
    /// The newest reaction or other notice already seen. It doesn't count as a message: what has no text yet may get one.
    private var newestNotice: Int64 = 0
    /// The cards by conversation. The islands keep them alive: one that's gone there is gone here too.
    private let cards = NSMapTable<NSString, MessageCardModel>.strongToWeakObjects()
    /// What hides Messages' banners; nil while macOS shows them all.
    private var rule: BannerRule?
    /// To stop following the banners.
    private var watch: UUID?
    /// Messages' banners on screen, by ID, and when each came.
    private var bannerTimes: [String: Date] = [:]
    /// Which of them have a message.
    private var matching = BannerMatching()
    /// The next look at the ones without; nil while none waits.
    private var nextLook: ResourceLedger.Token?

    /// Creates the feature with the real world.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // Real everything.
        self.init(context: context, environment: .live)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - environment: The outside world.
    init(context: FeatureContext, environment: MessageReplyEnvironment) {
        // Kept.
        self.context = context
        // Kept.
        self.environment = environment
    }

    /// Follows Messages' database.
    func start() async throws {
        // Everything there is now was seen.
        newest = await environment.store.latestID()
        // New ones.
        let watcher = FileWatcher(environment.store.files) { [weak self] in self?.look() }
        // Released with the feature.
        context.resources.track(.observer) { watcher.cancel() }
        // Quiet during a Focus.
        context.resources.own(environment.focus.follow(directory: environment.focusDirectory))
        // The banner for the same message.
        context.whileGranted([.accessibility], begin: { [weak self] in self?.beginHiding() ?? [] })
        // Noted.
        context.logger.info("message replies started, readable: \(self.newest != nil)")
    }

    /// Lets go of everything and forgets the messages.
    func stop() async {
        // The watcher and the rule.
        context.resources.releaseAll()
        // They're gone when this returns.
        await work.finish()
        // Nothing is remembered.
        newest = nil
        // Nor here.
        newestNotice = 0
        // Nor who wrote.
        cards.removeAllObjects()
        // Nor their banners.
        bannerTimes = [:]
        // Noted.
        context.logger.info("message replies stopped")
    }

    // MARK: The banner

    /// Hides Messages' own banners while they're shown here.
    /// - Returns: What to release when Accessibility goes away.
    private func beginHiding() -> [ResourceLedger.Token] {
        // As wanted now.
        updateHiding()
        // Undone together.
        return [
            // Changed.
            context.onSettingChange(MessageReplySettings.hidesBanner) { [weak self] _ in self?.updateHiding() },
            // An island went away or came back: the bridge looks again.
            context.onBannerHandoverChange { [weak self] in self?.lookAgain() },
            // The claim and the rule.
            context.resources.track(.registration) { [weak self] in self?.endHiding() },
        ]
    }

    /// Claims and hides Messages' banners, or leaves them alone.
    private func updateHiding() {
        // Not wanted, or the messages can't be read: then macOS's banner is all there is.
        guard context.settings[MessageReplySettings.hidesBanner], newest != nil else { return endHiding() }
        // What Messages is called here.
        let name = (environment.apps.name(of: Self.messagesApp) ?? "Messages").lowercased()
        // Its banners.
        let isMessage: @Sendable (ScreenBanner) -> Bool = { $0.appName.lowercased() == name }
        // Mirroring leaves them to us.
        environment.claims.claim(for: Self.id, as: .card(Self.id), isMessage)
        // Off screen while an island has the card.
        rule = BannerRule(
            .hide,
            fits: { [handover = context.bannerHandover, id = Self.id] banners in
                // Only Messages'.
                handover.hides(banners) { isMessage($0) ? .card(id) : nil }
            })
        // In order with what comes later.
        work.add { [weak self, banners = environment.banners] in
            // Followed once.
            guard let self, watch == nil else { return }
            // To put a card away when macOS shows its banner.
            watch = await banners.watch { [weak self] in self?.follow($0.filter(isMessage)) }
        }
        // Then the rule.
        lookAgain()
    }

    /// Leaves Messages' banners to macOS and to mirroring.
    private func endHiding() {
        // Mirroring may have them.
        environment.claims.release(Self.id)
        // Cards don't depend on them any more.
        rule = nil
        // Nobody asks about them.
        bannerTimes = [:]
        // Nor what they're for.
        matching = BannerMatching()
        // Nor later.
        forgetNextLook()
        // In order, also after the feature is gone.
        work.add { [self, banners = environment.banners] in
            // No longer followed.
            if let watch { await banners.unwatch(watch) }
            // Forgotten.
            watch = nil
            // They show again.
            await banners.setRule(nil, for: Self.id.rawValue)
        }
    }

    /// Has the bridge look at what's on screen once more, because an island went away or came back.
    private func lookAgain() {
        // In order.
        work.add { [weak self] in
            // Not hidden any more.
            guard let self, let rule else { return }
            // Moves the banners off screen or back.
            await environment.banners.setRule(rule, for: Self.id.rawValue)
            // What macOS shows now isn't shown here as well.
            putCardsAway()
        }
    }

    /// Follows Messages' banners.
    /// - Parameter banners: The ones on screen.
    private func follow(_ banners: [ScreenBanner]) {
        // Not hidden any more: both show, as the user wants.
        guard rule != nil else { return }
        // Whether one has just come.
        let isNew = banners.contains { bannerTimes[$0.id] == nil }
        // Only their names and times.
        bannerTimes = banners.reduce(into: [:]) { $0[$1.id] = bannerTimes[$1.id] ?? environment.now() }
        // To find the ones without a message.
        matching.follow(banners, at: environment.now())
        // Its message wouldn't be on the island, so the banner comes back right away, not once the message is read.
        if isNew, isQuiet || isHeld { context.bannerHandover.leaveToMacOS(by: Self.id) }
        // One may have come after its card's island was hidden.
        putCardsAway()
        // Or it has no message at all.
        giveBackStrangers()
    }

    /// Gives macOS the banners back that no message was read for: they're all there is about it. Then waits for the
    /// next one.
    private func giveBackStrangers() {
        // One look at a time.
        forgetNextLook()
        // The time.
        let now = environment.now()
        // One that isn't on screen already.
        if matching.strangers(at: now).contains(where: { !context.bannerHandover.isLeftToMacOS($0) }) {
            // Back.
            context.bannerHandover.leaveToMacOS(by: Self.id)
            // Noted, without what it says.
            context.logger.info("banner without a message left to macOS")
        }
        // Whether another one still waits for its message.
        guard let delay = matching.nextLook(after: now) else { return }
        // Until its time is up.
        let look = environment.scheduler.schedule(after: delay) { [weak self] in self?.giveBackStrangers() }
        // Ends with the feature.
        nextLook = context.resources.track(.timer) { look.cancel() }
    }

    /// Doesn't look at the banners again later.
    private func forgetNextLook() {
        // Its timer, if there's one.
        if let nextLook { context.resources.release(nextLook) }
        // Gone.
        nextLook = nil
    }

    /// Has macOS keep its banner for something that isn't a message, such as a reaction.
    private func leaveNotice() {
        // It isn't hidden anyway.
        guard rule != nil else { return }
        // Its banner may be there already, and hidden.
        if matching.doubtful(at: environment.now()).contains(where: { !context.bannerHandover.isLeftToMacOS($0) }) {
            // Back.
            context.bannerHandover.leaveToMacOS(by: Self.id)
        } else {
            // It still comes, or there's none.
            context.bannerHandover.leaveNextToMacOS(by: Self.id)
        }
        // Noted, without who or what.
        context.logger.info("notice left to macOS")
    }

    /// Takes the cards down whose banner macOS shows, because their island was hidden or they're kept for later.
    /// Otherwise the message would be there twice.
    private func putCardsAway() {
        // When the ones that macOS shows came.
        let times = bannerTimes.filter { context.bannerHandover.isLeftToMacOS($0.key) }.values
        // Banners don't say which message they're for, but both come at about the same time. An answer stays.
        for case let card as MessageCardModel in cards.objectEnumerator() ?? NSEnumerator()
        where !card.isBeingAnswered && times.contains(where: { abs($0.timeIntervalSince(card.cameAt)) < Self.apart }) {
            // Wherever it is.
            context.dismissPopup(id: card.id)
        }
    }

    /// Asks for an island right before a card is shown. If there's none, macOS keeps its banner.
    /// - Returns: Whether the card is for the island.
    private func findsIsland() -> Bool {
        // A banner that isn't hidden shows in any case, as the user wants. Otherwise it's one or the other.
        guard rule != nil else { return true }
        // Quiet Popups keeps the card until the Focus is over. During a Focus macOS only has a banner for somebody the
        // user lets through, who isn't meant to wait: that one stays, and takes the card along.
        if isHeld {
            // Whether it's there already or comes in a moment.
            leaveToMacOS()
            // Kept, for a message without a banner.
            return true
        }
        // On the island.
        if context.bannerHandover.takesCard(of: Self.id) { return true }
        // Noted, without who or what.
        context.logger.info("message left to macOS")
        // No card.
        return false
    }

    /// Has macOS keep its banner for a message that isn't on the island, whether it's there already or still comes.
    private func leaveToMacOS() {
        // It isn't hidden anyway.
        guard rule != nil else { return }
        // Only Messages' banners; what other apps say isn't touched.
        context.bannerHandover.leaveToMacOS(by: Self.id)
        // Noted, without who or what.
        context.logger.info("message left to macOS")
    }

    // MARK: New messages

    /// Looks for messages newer than the last one seen.
    func look() {
        // In order, so none shows twice.
        work.add { [weak self] in await self?.showNew() }
    }

    /// Shows what came since the last look.
    private func showNew() async {
        // Never read: from here on.
        guard let last = newest else {
            // The newest now.
            newest = await environment.store.latestID()
            // Nothing to show.
            return
        }
        // What came.
        guard let news = await environment.store.news(after: last) else { return }
        // Shorthand.
        let messages = news.messages
        // Their banners aren't for something else.
        matching.read(messages.map(\.text), at: environment.now())
        // A reaction or the like, once.
        if let notice = news.notices.last, notice > newestNotice {
            // Seen.
            newestNotice = notice
            // It has no card.
            leaveNotice()
        }
        // What's left may be for something else after all.
        giveBackStrangers()
        // The new ones.
        guard let latest = messages.last else { return }
        // Seen.
        newest = max(last, latest.id)
        // The last one of each conversation: three quick ones are one island.
        let shown = messages.reversed().reduce(into: [IncomingMessage]()) { list, message in
            // Only the newest.
            if !list.contains(where: { $0.chatID == message.chatID }) { list.append(message) }
        }
        // Oldest first.
        for message in shown.reversed() {
            // Not for the island: macOS's banner is all there is.
            guard wants(message) else {
                // Not hidden.
                leaveToMacOS()
                // The next one.
                continue
            }
            // Asked right away: its banner is on its way, or there already.
            guard findsIsland() else { continue }
            // Who.
            let person = await environment.people.person(for: message.handle)
            // The island may have gone in the meantime.
            guard findsIsland() else { continue }
            // On the island.
            show(message, from: person)
        }
    }

    /// Whether a message is shown.
    /// - Parameter message: The message.
    private func wants(_ message: IncomingMessage) -> Bool {
        // Fresh, and at a time for messages.
        environment.now().timeIntervalSince(message.date) < Self.freshness && !isQuiet
    }

    /// Whether messages aren't shown right now, whoever writes: the user has Messages in front, or a Focus is on.
    private var isQuiet: Bool {
        // Not during a Focus, unless the user wants that.
        environment.frontmost() == Self.messagesApp
            || (environment.focus.wantsQuiet && !context.settings[MessageReplySettings.duringFocus])
    }

    /// Whether the cards are kept for later right now.
    private var isHeld: Bool {
        // By Quiet Popups, during a Focus.
        context.holdsPopups(Self.importance)
    }

    /// The card of a conversation, while it's on an island or waits for one.
    /// - Parameter chatID: The conversation.
    func card(for chatID: String) -> MessageCardModel? {
        // Nil once the islands let go of it.
        cards.object(forKey: chatID as NSString)
    }

    /// Shows a message.
    /// - Parameters:
    ///   - message: The message.
    ///   - person: Who wrote it, if they're in Contacts.
    ///   - isNews: Whether it just came, so it has a sound.
    private func show(_ message: IncomingMessage, from person: Person?, isNews: Bool = true) {
        // The conversation's card, if there is one. One whose answer went out is done and about to leave.
        let current = card(for: message.chatID).flatMap { $0.sending == .sent ? nil : $0 }
        // The message goes into it, so an answer that's being typed there stays.
        current?.show(message, from: person)
        // Otherwise it gets a card of its own, with an empty field.
        let model = current ?? makeCard(for: message, from: person)
        // Its banner comes at about the same time.
        model.cameAt = environment.now()
        // One popup per conversation. With the ID it had, a card that's up stays the same view, keyboard and all.
        context.showPopup(
            IslandPopup(
                systemImage: "message.fill", title: "\(model.heading): \(model.text)",
                duration: context.settings[MessageReplySettings.seconds], group: "messageReply.\(message.chatID)",
                alert: isNews ? .messages : nil, importance: Self.importance,
                card: IslandPopupCard(size: MessageCard.size, takesTyping: true) { MessageCard(model: model) },
                id: model.id))
        // Noted, without who or what.
        context.logger.info("message shown")
        // Kept for later, with its banner on screen: that's enough.
        putCardsAway()
    }

    /// Makes a conversation's card.
    /// - Parameters:
    ///   - message: The message.
    ///   - person: Who wrote it, if they're in Contacts.
    private func makeCard(for message: IncomingMessage, from person: Person?) -> MessageCardModel {
        // What the card shows.
        let model = MessageCardModel(message: message, person: person)
        // Found again by the next message.
        cards.setObject(model, forKey: message.chatID as NSString)
        // Its buttons.
        model.onSend = { [weak self, weak model] text in
            // Still there.
            if let self, let model { send(text, from: model) }
        }
        // The conversation.
        model.onOpen = { [weak self, id = model.id] in
            // The card is done.
            self?.context.dismissPopup(id: id)
            // Messages.
            self?.environment.apps.open(Self.messagesApp)
        }
        // The code.
        model.onCopy = environment.copy
        // Ready.
        return model
    }

    /// Sends an answer.
    /// - Parameters:
    ///   - text: The answer.
    ///   - model: The card.
    private func send(_ text: String, from model: MessageCardModel) {
        // What's answered; a newer message may come while the answer is on its way.
        let answered = model.message
        // In the background. A card that was put away meanwhile isn't kept for this.
        context.resources.task { [weak self, weak model, runner = environment.runner] in
            // Either way.
            let failure = await Self.send(text, answering: answered, with: runner)
            // Said on the card.
            model?.sending = failure.map(MessageCardModel.Sending.failed) ?? .sent
            // Noted, without what.
            self?.context.logger.info("message reply sent: \(failure == nil)")
            // Failed: the text stays, to try again.
            guard failure == nil else { return }
            // Long enough to see.
            try? await Task.sleep(for: .seconds(1))
            // Nothing to put away any more.
            guard let self, let model else { return }
            // A message that came in the meantime hasn't had its time: it gets it now, on a card of its own. Not when
            // the feature was turned off.
            if model.isNewerThanAnswer, !Task.isCancelled {
                // Its sound was heard already.
                show(model.message, from: model.person, isNews: false)
            }
            // Done.
            context.dismissPopup(id: model.id)
        }
    }

    /// Sends to the conversation, or to the person when Messages doesn't find the conversation.
    /// - Parameters:
    ///   - text: The answer.
    ///   - message: The message.
    ///   - runner: Runs scripts.
    /// - Returns: Why it didn't work, or nil.
    private static func send(
        _ text: String, answering message: IncomingMessage, with runner: any AppleScriptRunning
    ) async -> String? {
        // The conversation first.
        do {
            // Sent.
            try await runner.run(ReplyScript.toConversation(text, answering: message))
            // It worked.
            return nil
        } catch {
            // Refused by the user: asking again won't help. A group has nobody else to send to.
            guard (error as? AppleScriptError)?.code != AppleScriptError.notAuthorized,
                let script = ReplyScript.toPerson(text, answering: message)
            else { return error.localizedDescription }
            // The person then.
            do {
                // Sent.
                try await runner.run(script)
                // It worked.
                return nil
            } catch {
                // Neither.
                return error.localizedDescription
            }
        }
    }

    /// The page: how long, macOS's banner, Focus and permissions.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The heading.
        let messages = String(localized: "Messages", bundle: .texts)
        // The rows' names.
        let seconds = String(localized: "Show for", bundle: .texts)
        // The banner.
        let banner = String(localized: "Hide the macOS banner", bundle: .texts)
        // Focus.
        let focus = String(localized: "Show messages while a Focus is on", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "message",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // How long.
                SettingsRow(id: "seconds", title: seconds, section: messages, keywords: ["duration", "seconds"]) {
                    // Seconds.
                    SecondsSliderRow(
                        settings: settings, key: MessageReplySettings.seconds, title: seconds, range: 3...20)
                },
                // The banner.
                SettingsRow(id: "hidesBanner", title: banner, section: messages, keywords: ["banner", "hide"]) {
                    // With what it needs.
                    SettingToggleRow(
                        settings: settings, key: MessageReplySettings.hidesBanner, title: banner,
                        detail: String(
                            localized: "Needs Accessibility. Notification Center still lists the message.",
                            bundle: .texts))
                },
                // Focus.
                SettingsRow(id: "duringFocus", title: focus, section: messages, keywords: ["focus", "quiet"]) {
                    // A toggle.
                    SettingToggleRow(settings: settings, key: MessageReplySettings.duringFocus, title: focus)
                },
            ]
                + context.permissionRows(
                    [.fullDiskAccess, .accessibility, .contacts],
                    section: String(localized: "Permission", bundle: .texts)))
    }
}
