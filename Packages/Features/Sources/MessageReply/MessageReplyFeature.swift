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
            }, now: { Date() })
    }
}

/// Shows new messages from Messages on the island, with a field to answer right there and a button
/// for one-time codes (NOTI-04).
@MainActor
final class MessageReplyFeature: Feature {
    /// Stable key; also names its settings (`messageReply.*`).
    static let id: FeatureID = "messageReply"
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

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The outside world.
    private let environment: MessageReplyEnvironment
    /// Reads, and turns the bridge on and off, in order.
    private let work = WorkQueue()
    /// The newest message already seen; nil until the first look.
    private var newest: Int64?
    /// The cards by conversation. The islands keep them alive: one that's gone there is gone here too.
    private let cards = NSMapTable<NSString, MessageCardModel>.strongToWeakObjects()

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
        // Nor who wrote.
        cards.removeAllObjects()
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
            // The claim and the rule.
            context.resources.track(.registration) { [work, environment] in
                // Mirroring may have them.
                environment.claims.release(Self.id)
                // They show again.
                work.add { await environment.banners.setRule(nil, for: Self.id.rawValue) }
            },
        ]
    }

    /// Claims and hides Messages' banners, or leaves them alone.
    private func updateHiding() {
        // Shorthand.
        let (claims, banners) = (environment.claims, environment.banners)
        // Not wanted, or the messages can't be read: then macOS's banner is all there is.
        guard context.settings[MessageReplySettings.hidesBanner], newest != nil else {
            // Left alone.
            claims.release(Self.id)
            // Shown.
            work.add { await banners.setRule(nil, for: Self.id.rawValue) }
            // Done.
            return
        }
        // What Messages is called here.
        let name = (environment.apps.name(of: Self.messagesApp) ?? "Messages").lowercased()
        // Mirroring leaves them to us.
        claims.claim(for: Self.id, as: .card) { $0.appName.lowercased() == name }
        // Off screen.
        work.add {
            // Only Messages'.
            await banners.setRule(
                BannerRule(.hide) { $0.appName.lowercased() == name }, for: Self.id.rawValue)
        }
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
        // The new ones.
        guard let messages = await environment.store.messages(after: last), let latest = messages.last else { return }
        // Seen.
        newest = max(last, latest.id)
        // The last one of each conversation: three quick ones are one island.
        let shown = messages.reversed().reduce(into: [IncomingMessage]()) { list, message in
            // Only the newest.
            if !list.contains(where: { $0.chatID == message.chatID }) { list.append(message) }
        }
        // Oldest first.
        for message in shown.reversed() where wants(message) {
            // Who.
            let person = await environment.people.person(for: message.handle)
            // On the island.
            show(message, from: person)
        }
    }

    /// Whether a message is shown.
    /// - Parameter message: The message.
    private func wants(_ message: IncomingMessage) -> Bool {
        // Fresh, not already in front of the user, and not during a Focus.
        environment.now().timeIntervalSince(message.date) < Self.freshness
            && environment.frontmost() != Self.messagesApp
            && (context.settings[MessageReplySettings.duringFocus] || !environment.focus.wantsQuiet)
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
        // One popup per conversation. With the ID it had, a card that's up stays the same view, keyboard and all.
        context.showPopup(
            IslandPopup(
                systemImage: "message.fill", title: "\(model.heading): \(model.text)",
                duration: context.settings[MessageReplySettings.seconds], group: "messageReply.\(message.chatID)",
                alert: isNews ? .messages : nil, importance: .notice,
                card: IslandPopupCard(size: MessageCard.size, takesTyping: true) { MessageCard(model: model) },
                id: model.id))
        // Noted, without who or what.
        context.logger.info("message shown")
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
