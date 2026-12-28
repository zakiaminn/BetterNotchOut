// AppKit provides the window with the text field.
import AppKit
// Settings that leave no files behind.
import NotchTestSupport
// NotchUI provides the island's motion.
import NotchUI
// SwiftUI hosts the card.
import SwiftUI
// SystemBridge provides the messages.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import MessageReply
// The island, with its view.
@testable import NotchKit
// The scripts' errors.
@testable import QuickMessage

/// An answer that's being typed survives newer messages, and every card leaves by itself (NOTI-04).
@MainActor
@Suite("Answers and newer messages")
struct MessageAnswerTests {
    /// Runs the island's timers when a test says so.
    private final class HeldClock: IslandScheduler {
        /// A timer.
        final class Timer: ScheduledWork {
            /// How long it runs.
            let delay: TimeInterval
            /// What it does; nil once it's over.
            var action: (@MainActor () -> Void)?

            /// Creates a timer.
            init(_ delay: TimeInterval, _ action: @escaping @MainActor () -> Void) {
                // Both.
                (self.delay, self.action) = (delay, action)
            }

            /// Never runs.
            func cancel() { action = nil }
        }

        /// Every timer.
        private var timers: [Timer] = []

        /// Notes it.
        func schedule(after delay: TimeInterval, _ action: @escaping @MainActor () -> Void) -> any ScheduledWork {
            // A new one.
            let timer = Timer(delay, action)
            // Noted.
            timers.append(timer)
            // To cancel it.
            return timer
        }

        /// How many cards count down.
        var countdowns: Int {
            // By the time set for messages.
            timers.filter { $0.action != nil && $0.delay == MessageAnswerTests.seconds }.count
        }

        /// The card's time is up.
        func runOut() {
            // Its timer.
            guard let timer = timers.first(where: { $0.action != nil && $0.delay == MessageAnswerTests.seconds }) else {
                // It would stay forever.
                Issue.record("the card has no countdown")
                // Nothing to do.
                return
            }
            // What it does.
            let action = timer.action
            // Once.
            timer.action = nil
            // Now.
            action?()
        }
    }

    /// Has each answer wait until the test says how it went.
    private actor HeldRunner: AppleScriptRunning {
        /// The scripts, oldest first.
        private(set) var scripts: [String] = []
        /// The ones that are still on their way.
        private var waiting: [CheckedContinuation<Void, any Error>] = []

        /// Waits.
        func run(_ source: String) async throws {
            // Noted.
            scripts.append(source)
            // Until `finish`.
            try await withCheckedThrowingContinuation { waiting.append($0) }
        }

        /// Lets the oldest one arrive or fail.
        /// - Parameter failure: osascript's words, if it fails.
        /// - Returns: Whether there was one.
        func finish(failure: String? = nil) -> Bool {
            // Not there yet.
            guard !waiting.isEmpty else { return false }
            // The oldest.
            let answer = waiting.removeFirst()
            // As the test wants.
            if let failure {
                // Refused.
                answer.resume(throwing: AppleScriptError(output: failure))
            } else {
                // Arrived.
                answer.resume()
            }
            // Done.
            return true
        }
    }

    /// The feature and a real island, without a window.
    @MainActor private struct Rig {
        /// The feature.
        let feature: MessageReplyFeature
        /// Its services.
        let harness: FeatureHarness
        /// The messages.
        let store: MemoryMessagesStore
        /// Sends.
        let runner: HeldRunner
        /// The island.
        let island: IslandController
        /// Its timers.
        let clock: HeldClock

        /// Has a message come in, and waits until its card knows it.
        /// - Parameter message: The message.
        /// - Returns: The card.
        func receive(_ message: IncomingMessage) async throws -> MessageCardModel {
            // In the database.
            await store.set([message])
            // It changed.
            feature.look()
            // Shown, or waiting.
            #expect(await harness.eventually { feature.card(for: message.chatID)?.message == message })
            // The conversation's card.
            return try #require(feature.card(for: message.chatID))
        }

        /// Lets an answer arrive or fail, and waits until its card knows.
        /// - Parameters:
        ///   - card: The card.
        ///   - failure: osascript's words, if it fails.
        func finish(_ card: MessageCardModel, failure: String? = nil) async {
            // Once it's on its way.
            #expect(await harness.eventually { await runner.finish(failure: failure) })
            // Said on the card.
            #expect(await harness.eventually { card.sending != .sending })
        }

        /// Everything off again.
        func stop() async {
            // The feature.
            await feature.stop()
            // The island's timers.
            island.tearDown()
        }
    }

    /// How long a card shows; the panel has other times.
    private static let seconds: TimeInterval = 5
    /// Now, for every test.
    private static let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    /// Anna's conversation.
    private nonisolated static let anna = "any;-;+15550100"
    /// A group with Anna and Ben.
    private nonisolated static let team = "any;+;chat1"

    /// A started feature on a closed island.
    private static func makeRig() async throws -> Rig {
        // Everything allowed.
        let permissions = await TestPermissions(granted: [.accessibility, .fullDiskAccess]).center(
            knowing: [.accessibility, .fullDiskAccess])
        // Services.
        let harness = FeatureHarness(MessageReplyFeature.id, permissions: permissions)
        // The time.
        harness.settings[MessageReplySettings.seconds] = Self.seconds
        // The island's timers.
        let clock = HeldClock()
        // A 14-inch MacBook Pro.
        let island = IslandController(
            displayID: 1,
            layout: IslandLayout(
                geometry: NotchGeometry(
                    screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                    notchRect: CGRect(x: 663, y: 950, width: 186, height: 32), hasHardwareNotch: true)),
            settings: harness.settings, motion: MotionSystem(readSystemReduceMotion: { true }), scheduler: clock,
            input: SystemIslandInputMonitor())
        // On screen.
        island.setHideReasons([])
        // Popups go there and nowhere else: only the island keeps a card alive.
        harness.activities.popupHandler = { island.showPopup($0) }
        // And away.
        harness.activities.dismissPopupHandler = { island.dismissPopup(id: $0) }
        // The messages.
        let store = MemoryMessagesStore([])
        // Sends.
        let runner = HeldRunner()
        // The feature.
        let feature = MessageReplyFeature(
            context: harness.context,
            environment: MessageReplyEnvironment(
                store: store, banners: MemoryNotificationBanners(), claims: BannerClaims(),
                people: MemoryPersonFinder([
                    "+15550100": Person(name: "Anna Example"), "+15550101": Person(name: "Ben Example"),
                ]), apps: MemoryAppDirectory([:]), runner: runner, focus: SystemFocus(),
                focusDirectory: URL(fileURLWithPath: "/nonexistent"), frontmost: { nil }, copy: { _ in },
                now: { Self.now }, scheduler: clock))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(feature: feature, harness: harness, store: store, runner: runner, island: island, clock: clock)
    }

    /// A message.
    /// - Parameters:
    ///   - id: Its number.
    ///   - text: What it says.
    ///   - chat: The conversation.
    ///   - handle: Who wrote it.
    private static func message(
        _ id: Int64, _ text: String, chat: String = anna, handle: String = "+15550100"
    ) -> IncomingMessage {
        // A second ago.
        IncomingMessage(
            id: id, handle: handle, text: text, chatID: chat, groupName: chat == Self.team ? "Team" : nil,
            date: Self.now.addingTimeInterval(-1))
    }

    /// A newer message goes into the card that's being typed in: the answer stays, and so does the keyboard. Once that
    /// went elsewhere, each message has its whole time and the card leaves by itself.
    @Test func answersStay() async throws {
        // Started.
        let rig = try await Self.makeRig()
        // One came.
        let card = try await rig.receive(Self.message(1, "One"))
        // Up, counting down.
        let popup = try #require(rig.island.popup)
        // Once.
        #expect(rig.clock.countdowns == 1)
        // The field is clicked.
        rig.island.setTypingInCard(true)
        // Half an answer.
        card.reply = "On my w"
        // Another one comes.
        let same = try await rig.receive(Self.message(2, "Two"))
        // In the same card, which is the same view to the island.
        #expect(same === card && rig.island.popup?.id == popup.id)
        // It says so, with the answer in it.
        #expect(rig.island.popup?.title == "Anna Example: Two" && card.text == "Two" && card.reply == "On my w")
        // The keyboard is where it was, so nothing counts down.
        #expect(rig.island.isTypingInCard && rig.island.keepsKeyboard && rig.clock.countdowns == 0)
        // A click somewhere else.
        rig.island.setTypingInCard(false)
        // Counting down.
        #expect(rig.clock.countdowns == 1)
        // A third one comes.
        _ = try await rig.receive(Self.message(3, "Three"))
        // It has its whole time, and the answer is still there.
        #expect(rig.clock.countdowns == 1 && card.text == "Three" && card.reply == "On my w")
        // Its time is up.
        rig.clock.runOut()
        // Gone.
        #expect(rig.island.presentation == .closed && rig.clock.countdowns == 0)
        // Stopped.
        await rig.stop()
    }

    /// A song's title doesn't cost an answer that was begun: it stays away while somebody types. After that it covers the
    /// card, and the next message of the conversation comes up in the same card with the answer in it.
    @Test func answersOutlastATitle() async throws {
        // Started.
        let rig = try await Self.makeRig()
        // The title of a new song, as Now Playing shows it.
        let title = IslandPopup(systemImage: "music.note", title: "Song", duration: 3, importance: .notice)
        // One came.
        let card = try await rig.receive(Self.message(1, "One"))
        // The field is clicked.
        rig.island.setTypingInCard(true)
        // Half an answer.
        card.reply = "On my w"
        // The next song starts.
        rig.harness.context.showPopup(title)
        // The card is still up, with the keyboard.
        #expect(rig.island.popup?.id == card.id && rig.island.keepsKeyboard)
        // Another conversation.
        let other = try await rig.receive(Self.message(2, "Other", chat: Self.team))
        // It waits.
        #expect(rig.island.popup?.id == card.id && card.reply == "On my w")
        // A click somewhere else.
        rig.island.setTypingInCard(false)
        // The song after that.
        rig.harness.context.showPopup(title)
        // Now its title covers the card.
        #expect(rig.island.popup?.title == "Song")
        // The next message of the first conversation.
        let same = try await rig.receive(Self.message(3, "Two"))
        // It's the same card, up again at once for its whole time.
        #expect(same === card && rig.island.popup?.id == card.id && rig.clock.countdowns == 1)
        // With the answer.
        #expect(card.text == "Two" && card.reply == "On my w")
        // Its time is up.
        rig.clock.runOut()
        // The other conversation's turn.
        #expect(rig.island.popup?.id == other.id)
        // Its time is up.
        rig.clock.runOut()
        // Each came once.
        #expect(rig.island.presentation == .closed && rig.clock.countdowns == 0)
        // Stopped.
        await rig.stop()
    }

    /// Two conversations at once: the other one waits, each answer goes to the conversation it was typed for, and the
    /// one that waited comes up once, as it is by then.
    /// - Parameters:
    ///   - first: The conversation that's being answered.
    ///   - second: The one that waits.
    @Test(arguments: [(anna, team), (team, anna)])
    func conversationsStayApart(first: String, second: String) async throws {
        // Started.
        let rig = try await Self.makeRig()
        // One came.
        let card = try await rig.receive(Self.message(1, "One", chat: first))
        // Answered.
        rig.island.setTypingInCard(true)
        // Half of it.
        card.reply = "Yes"
        // The other conversation.
        let other = try await rig.receive(Self.message(2, "Other one", chat: second))
        // It waits.
        #expect(rig.island.popup?.id == card.id)
        // Who goes on in the first one; in the group it's somebody else.
        let handle = first == Self.team ? "+15550101" : "+15550100"
        // With another message.
        _ = try await rig.receive(Self.message(3, "Two", chat: first, handle: handle))
        // So does the other one.
        _ = try await rig.receive(Self.message(4, "Other two", chat: second))
        // The first one is still up, with the newer message, its sender and the answer.
        #expect(rig.island.popup?.id == card.id && card.text == "Two" && card.reply == "Yes")
        // In the group it's Ben now.
        #expect(card.heading == (first == Self.team ? "Ben Example · Team" : "Anna Example"))
        // Sent.
        card.send()
        // It arrives.
        await rig.finish(card)
        // One script.
        let scripts = await rig.runner.scripts
        // With this answer, to this conversation.
        #expect(scripts.count == 1 && scripts[0].contains(#"send "Yes" to chat id "\#(first)""#))
        // The other one's turn.
        #expect(await rig.harness.eventually { rig.island.popup?.id == other.id })
        // With its newest message, an empty field and its whole time.
        #expect(other.text == "Other two" && other.reply.isEmpty && rig.clock.countdowns == 1)
        // Pushed away.
        rig.island.handleSwipe(.up, inHeader: false)
        // Its older message doesn't come after it.
        #expect(rig.island.presentation == .closed)
        // Stopped.
        await rig.stop()
    }

    /// A message that comes while an answer is on its way shows at once. When the answer has arrived, the message gets
    /// its whole time with an empty field, and the keyboard goes back to the front app.
    @Test func messageWhileSending() async throws {
        // Started.
        let rig = try await Self.makeRig()
        // What was heard.
        var sounds: [AlertKind] = []
        // Noted.
        rig.harness.activities.alertSoundHandler = { sounds.append($0) }
        // One came.
        let card = try await rig.receive(Self.message(1, "One"))
        // Answered.
        rig.island.setTypingInCard(true)
        // In a word.
        card.reply = "Yes"
        // On its way.
        card.send()
        // Another one comes.
        _ = try await rig.receive(Self.message(2, "Two"))
        // It shows, and the answer is still on its way.
        #expect(rig.island.popup?.id == card.id && card.text == "Two" && card.sending == .sending)
        // The answer arrives.
        await rig.finish(card)
        // It says so for a second.
        #expect(card.sending == .sent && rig.island.popup?.id == card.id)
        // Then the message has a card of its own.
        #expect(await rig.harness.eventually { rig.island.popup != nil && rig.island.popup?.id != card.id })
        // The new one.
        let next = try #require(rig.feature.card(for: Self.anna))
        // With the message and an empty field.
        #expect(rig.island.popup?.id == next.id && next.text == "Two" && next.reply.isEmpty && next.sending == .idle)
        // Nobody types in it, and it counts down.
        #expect(!rig.island.keepsKeyboard && rig.clock.countdowns == 1)
        // Two messages, two sounds.
        #expect(sounds == [.messages, .messages])
        // Its time is up.
        rig.clock.runOut()
        // Gone.
        #expect(rig.island.presentation == .closed)
        // Stopped.
        await rig.stop()
    }

    /// When the answer doesn't go out, its text stays, also with a newer message above it, and can be sent again.
    /// - Parameter isEarly: Whether the newer message comes before the answer fails, or after.
    @Test(arguments: [true, false])
    func messageAroundAFailure(isEarly: Bool) async throws {
        // Started.
        let rig = try await Self.makeRig()
        // One came.
        let card = try await rig.receive(Self.message(1, "One"))
        // Answered.
        rig.island.setTypingInCard(true)
        // In a word.
        card.reply = "Yes"
        // On its way.
        card.send()
        // Another one comes.
        if isEarly { _ = try await rig.receive(Self.message(2, "Two")) }
        // Not allowed, which isn't tried a second time.
        await rig.finish(card, failure: "Not authorized to send Apple events to Messages. (-1743)")
        // Or it comes now.
        if !isEarly { _ = try await rig.receive(Self.message(2, "Two")) }
        // The newer message, the answer and the reason are there.
        #expect(card.text == "Two" && card.reply == "Yes" && card.failure != nil && card.isNewerThanAnswer)
        // In the card that was up, with the keyboard.
        #expect(rig.island.popup?.id == card.id && rig.island.isTypingInCard)
        // Once more.
        card.send()
        // This time it arrives.
        await rig.finish(card)
        // Nothing is left to say: this answer came after the newer message.
        #expect(await rig.harness.eventually { rig.island.presentation == .closed })
        // Twice the same, to the same conversation.
        #expect(Set(await rig.runner.scripts).count == 1)
        // Stopped.
        await rig.stop()
    }

    /// A message that comes in the second in which a card says "Sent" isn't put away with it.
    @Test func messageRightAfterSending() async throws {
        // Started.
        let rig = try await Self.makeRig()
        // One came.
        let card = try await rig.receive(Self.message(1, "One"))
        // Answered.
        rig.island.setTypingInCard(true)
        // In a word.
        card.reply = "Yes"
        // On its way.
        card.send()
        // Arrived.
        await rig.finish(card)
        // Another one comes before the card is gone.
        let next = try await rig.receive(Self.message(2, "Two"))
        // On a card of its own, with an empty field.
        #expect(next !== card && rig.island.popup?.id == next.id && next.reply.isEmpty && next.sending == .idle)
        // The keyboard goes back to the front app, and its time runs.
        #expect(!rig.island.keepsKeyboard && rig.clock.countdowns == 1)
        // The second is over.
        try await Task.sleep(for: .milliseconds(1300))
        // Still there.
        #expect(rig.island.popup?.id == next.id && rig.clock.countdowns == 1)
        // Its time is up.
        rig.clock.runOut()
        // Gone.
        #expect(rig.island.presentation == .closed)
        // Stopped.
        await rig.stop()
    }

    /// A card that was pushed away while its answer was on its way doesn't come back, not even for a newer message.
    @Test func cardsPutAwayStayAway() async throws {
        // Started.
        let rig = try await Self.makeRig()
        // One came, and was answered.
        try await rig.receive(Self.message(1, "One")).reply = "Yes"
        // On its way.
        rig.feature.card(for: Self.anna)?.send()
        // Another one comes.
        _ = try await rig.receive(Self.message(2, "Two"))
        // Pushed away.
        rig.island.handleSwipe(.up, inHeader: false)
        // The answer arrives anyway.
        #expect(await rig.harness.eventually { await rig.runner.finish() })
        // Longer than a card says "Sent".
        try await Task.sleep(for: .milliseconds(1300))
        // Nothing came back.
        #expect(rig.island.presentation == .closed && rig.feature.card(for: Self.anna) == nil)
        // Stopped.
        await rig.stop()
    }

    /// An answer that was begun outlasts the open panel and the lock screen, with the newest message above it.
    /// - Parameter isLocked: Whether the Mac is locked meanwhile, or the panel opened.
    @Test(arguments: [true, false])
    func answersOutlastWhatCoversThem(isLocked: Bool) async throws {
        // Started.
        let rig = try await Self.makeRig()
        // One came.
        let card = try await rig.receive(Self.message(1, "One"))
        // Answered.
        rig.island.setTypingInCard(true)
        // Half of it.
        card.reply = "On my w"
        // Locked, or the shortcut opens the panel over it.
        if isLocked { rig.island.setLocked(true) } else { rig.island.send(.toggle) }
        // Two more.
        for (id, text) in [(2, "Two"), (3, "Three")] { _ = try await rig.receive(Self.message(Int64(id), text)) }
        // Nobody sees it, so nothing counts down.
        #expect(rig.clock.countdowns == 0)
        // Unlocked, or closed.
        if isLocked { rig.island.setLocked(false) } else { rig.island.send(.close) }
        // It's back with the newest message and the answer, for its whole time.
        #expect(rig.island.popup?.id == card.id && card.text == "Three" && card.reply == "On my w")
        // Nobody has clicked the field again.
        #expect(!rig.island.keepsKeyboard && rig.clock.countdowns == 1)
        // Pushed away.
        rig.island.handleSwipe(.up, inHeader: false)
        // There was only one.
        #expect(rig.island.presentation == .closed)
        // Stopped.
        await rig.stop()
    }

    /// The Copy button belongs to the message that shows: it comes, changes and goes with it, and says "Copied" only
    /// for the code that was copied.
    @Test func codesBelongToTheMessage() {
        // Without a code.
        let card = MessageCardModel(message: Self.message(1, "Hi"), person: nil)
        // No button.
        #expect(card.code == nil)
        // One with a code.
        card.show(Self.message(2, "Your code is 123456"), from: nil)
        // A button.
        #expect(card.code == "123456" && !card.didCopy)
        // Copied.
        card.didCopy = true
        // The next code.
        card.show(Self.message(3, "Your code is 654321"), from: nil)
        // Not copied yet.
        #expect(card.code == "654321" && !card.didCopy)
        // Copied.
        card.didCopy = true
        // A message about something else.
        card.show(Self.message(4, "Did it work?"), from: nil)
        // No button.
        #expect(card.code == nil && !card.didCopy)
    }

    /// The same with real text fields. One after the other: SwiftUI has one field with the keyboard in the whole
    /// program, however many windows there are.
    @MainActor
    @Suite("With real fields", .serialized)
    struct Fields {
        /// A window that's never shown.
        /// - Parameter size: Its size.
        private func window(size: CGSize) -> NSWindow {
            // Without anything around it.
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: true)
            // The test's to release.
            window.isReleasedWhenClosed = false
            // To put a view in.
            return window
        }

        /// The text field in a view as it's drawn now.
        /// - Parameter view: The view.
        private func drawnField(in view: NSView) -> NSTextField? {
            // Drawn first.
            view.layoutSubtreeIfNeeded()
            // Then looked for.
            return field(in: view)
        }

        /// The text field in a view.
        /// - Parameter view: The view.
        private func field(in view: NSView) -> NSTextField? {
            // This one, or the first one in it. Texts aren't drawn with one.
            view as? NSTextField ?? view.subviews.lazy.compactMap { field(in: $0) }.first
        }

        /// Whether VoiceOver would read some words in a view, and not others. SwiftUI only says what's in a view while
        /// somebody asks.
        /// - Parameters:
        ///   - view: The view.
        ///   - wanted: What's read, in one piece each.
        ///   - unwanted: What isn't.
        private func reads(_ view: NSView, _ wanted: [String], without unwanted: [String] = []) -> Bool {
            // Asked every time, because other tests stop asking when they're done.
            _ = NSApplication.shared.perform(
                NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber,
                with: "AXEnhancedUserInterface")
            // Drawn.
            view.layoutSubtreeIfNeeded()
            // What's still to look at, and what was found.
            var (elements, words): ([Any], [String]) = ([view], [])
            // One after the other.
            while let element = elements.popLast() {
                // SwiftUI's own elements only answer by name.
                guard let element = element as? NSObject else { continue }
                /// What it says about itself.
                func answer(_ key: String) -> Any? {
                    // Only when it knows the question.
                    element.responds(to: NSSelectorFromString(key)) ? element.value(forKey: key) : nil
                }
                // Its name and its text.
                words += ["accessibilityLabel", "accessibilityValue"].compactMap { answer($0) as? String }
                // What's in it.
                elements += answer("accessibilityChildren") as? [Any] ?? []
            }
            // All of these, and none of those.
            return wanted.allSatisfy { text in words.contains { $0.contains(text) } }
                && !unwanted.contains { text in words.contains { $0.contains(text) } }
        }

        /// The text of a card that left doesn't come back with the next message: with the island's real view, too,
        /// nothing keeps the card once it's gone.
        @Test func aNewCardIsEmpty() async throws {
            // Started.
            let rig = try await MessageAnswerTests.makeRig()
            // A window that's never shown.
            let window = window(size: CGSize(width: 600, height: 300))
            // Closed at the end.
            defer { window.close() }
            // The island.
            let view = NSHostingView(
                rootView: IslandRootView(
                    island: rig.island,
                    services: IslandServices(
                        settings: rig.harness.settings, motion: MotionSystem(readSystemReduceMotion: { true }),
                        tabs: TabRegistry(), buttons: HeaderButtonRegistry(), status: StatusRegistry(),
                        actions: IslandActions(openSettings: { _ in }))))
            // In it.
            window.contentView = view
            // One came.
            _ = try await rig.receive(MessageAnswerTests.message(1, "One"))
            // Drawn.
            #expect(await rig.harness.eventually { drawnField(in: view) != nil })
            // Clicked.
            #expect(window.makeFirstResponder(try #require(field(in: view))))
            // Something typed.
            try #require(window.firstResponder as? NSTextView).insertText(
                "Later", replacementRange: NSRange(location: NSNotFound, length: 0))
            // The card knows.
            #expect(await rig.harness.eventually { rig.feature.card(for: MessageAnswerTests.anna)?.reply == "Later" })
            // Its time is up.
            rig.clock.runOut()
            // The island lets go of it, and so does its view.
            #expect(
                await rig.harness.eventually {
                    // Without a field, and without the card.
                    drawnField(in: view) == nil && rig.feature.card(for: MessageAnswerTests.anna) == nil
                })
            // The next one.
            let card = try await rig.receive(MessageAnswerTests.message(2, "Two"))
            // An empty field.
            #expect(card.reply.isEmpty && card.text == "Two")
            // Drawn.
            #expect(await rig.harness.eventually { drawnField(in: view)?.stringValue == "" })
            // Stopped.
            await rig.stop()
        }

        /// In the real view a newer message leaves the field alone: the same field, the cursor in the middle of the
        /// text, and the keyboard in it, also when a Copy button comes in beside it. VoiceOver reads the newer message.
        /// After an answer that didn't go out, the keyboard is in the field again.
        @Test func theFieldKeepsTheKeyboard() async throws {
            // Waits for things.
            let harness = FeatureHarness(MessageReplyFeature.id)
            // A message in the group.
            let card = MessageCardModel(
                message: MessageAnswerTests.message(1, "One", chat: MessageAnswerTests.team),
                person: Person(name: "Anna Example"))
            // A window that's never shown.
            let window = window(size: MessageCard.size)
            // Closed at the end.
            defer { window.close() }
            // Nobody asks what's in it any more.
            defer {
                // As it was.
                _ = NSApplication.shared.perform(
                    NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: false as NSNumber,
                    with: "AXEnhancedUserInterface")
            }
            // The card.
            let view = NSHostingView(
                rootView: MessageCard(model: card).frame(width: MessageCard.size.width, height: MessageCard.size.height)
            )
            // In it.
            window.contentView = view
            // In its place.
            view.layoutSubtreeIfNeeded()
            // The field.
            let field = try #require(self.field(in: view))
            // Clicked.
            #expect(window.makeFirstResponder(field))
            // What takes the keys.
            let editor = try #require(window.firstResponder as? NSTextView)
            // Something typed.
            editor.insertText("On my way", replacementRange: NSRange(location: NSNotFound, length: 0))
            // The cursor goes back a word.
            editor.setSelectedRange(NSRange(location: 6, length: 0))
            // The card knows.
            #expect(await harness.eventually { card.reply == "On my way" })
            // Read as it is.
            #expect(await harness.eventually { reads(view, ["Anna Example · Team", "One", "Reply to Anna Example"]) })
            // A newer one, from somebody else and with a code.
            card.show(
                MessageAnswerTests.message(
                    2, "Your code is 123456", chat: MessageAnswerTests.team, handle: "+15550101"),
                from: Person(name: "Ben Example"))
            // VoiceOver reads it, the button and the field belong to it, and nothing is left of the older one.
            #expect(
                await harness.eventually {
                    // In the group it's Ben now.
                    reads(
                        view, ["Ben Example · Team", "Your code is 123456", "Copy 123456", "Reply to Ben Example"],
                        without: ["Anna", "One"])
                })
            // The same field, with the keyboard.
            #expect(self.field(in: view) === field && window.firstResponder === editor)
            // The text and the cursor.
            #expect(card.reply == "On my way" && editor.selectedRange() == NSRange(location: 6, length: 0))
            // Return.
            editor.insertNewline(nil)
            // Nothing can be typed on its way.
            #expect(await harness.eventually { card.sending == .sending && !(window.firstResponder is NSTextView) })
            // It didn't go out.
            card.sending = .failed("Not possible")
            // The keyboard is in the field again.
            #expect(await harness.eventually { (window.firstResponder as? NSTextView)?.string == "On my way" })
            // The reason takes the place of the message, which was read before it was answered.
            #expect(await harness.eventually { reads(view, ["Not possible"], without: ["Your code"]) })
            // The next one.
            card.show(
                MessageAnswerTests.message(3, "Hello?", chat: MessageAnswerTests.team),
                from: Person(name: "Anna Example"))
            // It shows, and so does the reason.
            #expect(await harness.eventually { reads(view, ["Hello?", "Not possible"]) })
            // Nobody took the keyboard away.
            #expect((window.firstResponder as? NSTextView)?.string == "On my way")
        }

        /// The same card can be up on two displays. After an answer that didn't go out, the keyboard goes back into the
        /// field the answer was sent from, not into the other one.
        @Test func theOtherDisplayLeavesTheKeyboard() async throws {
            // Waits for things.
            let harness = FeatureHarness(MessageReplyFeature.id)
            // One card.
            let card = MessageCardModel(message: MessageAnswerTests.message(1, "One"), person: nil)
            // On two displays.
            let windows = [window(size: MessageCard.size), window(size: MessageCard.size)]
            // Closed at the end.
            defer { for window in windows { window.close() } }
            // In both.
            for window in windows { window.contentView = NSHostingView(rootView: MessageCard(model: card)) }
            // Their views.
            let views = windows.compactMap(\.contentView)
            // Drawn.
            #expect(await harness.eventually { views.allSatisfy { drawnField(in: $0) != nil } })
            /// Whether a card's field has the keyboard.
            func isTyping(_ index: Int) -> Bool {
                // Drawn first.
                for view in views { view.layoutSubtreeIfNeeded() }
                // The editor has the keys.
                return windows[index].firstResponder is NSTextView
            }
            // If both asked for the keyboard, the last one would get it. So each has its turn.
            for index in windows.indices {
                // Clicked.
                #expect(windows[index].makeFirstResponder(try #require(field(in: views[index]))))
                // Something typed.
                try #require(windows[index].firstResponder as? NSTextView).insertText(
                    "Yes", replacementRange: NSRange(location: NSNotFound, length: 0))
                // The card knows, and so does the button.
                #expect(await harness.eventually { card.canSend && isTyping(index) })
                // Return.
                (windows[index].firstResponder as? NSTextView)?.insertNewline(nil)
                // On its way, with the keyboard in neither.
                #expect(await harness.eventually { card.sending == .sending && !isTyping(0) && !isTyping(1) })
                // It didn't go out.
                card.sending = .failed("Not possible \(index)")
                // The keyboard is back where it was.
                #expect(await harness.eventually { isTyping(index) })
                // And not in the other one, a moment later either.
                try await Task.sleep(for: .milliseconds(100))
                // Still there.
                #expect(isTyping(index) && !isTyping(1 - index))
            }
        }
    }
}
