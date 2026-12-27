// Foundation provides dates.
import Foundation
// NotchKit provides the settings and popups.
import NotchKit
// SystemBridge provides the doubles.
import SystemBridge
// Swift Testing provides @Test and #expect.
import Testing

// The feature under test.
@testable import MessageReply
@testable import QuickMessage

/// Remembers scripts, and fails those a test wants to fail.
actor ScriptRecorder: AppleScriptRunning {
    /// The scripts, oldest first.
    private(set) var scripts: [String] = []
    /// What osascript says for scripts that contain a text.
    private let failures: [String: String]

    /// Creates the recorder.
    /// - Parameter failures: osascript's words by a text in the script.
    init(failures: [String: String] = [:]) {
        // Kept.
        self.failures = failures
    }

    /// Remembers it, or fails.
    func run(_ source: String) async throws {
        // Noted.
        scripts.append(source)
        // Wanted to fail.
        if let failure = failures.first(where: { source.contains($0.key) }) {
            // Like osascript.
            throw AppleScriptError(output: failure.value)
        }
    }
}

/// NOTI-04: new messages and answers on the island.
@MainActor
struct MessageReplyTests {
    /// Now, for every test.
    private static let now = Date(timeIntervalSinceReferenceDate: 1_000_000)
    /// Anna's conversation.
    private static let anna = "any;-;+15550100"

    /// Everything a test looks at.
    @MainActor private struct Rig {
        /// The feature.
        let feature: MessageReplyFeature
        /// Its services.
        let harness: FeatureHarness
        /// The messages.
        let store: MemoryMessagesStore
        /// macOS's banners.
        let banners: MemoryNotificationBanners
        /// The apps.
        let apps: MemoryAppDirectory
        /// Whether a Focus is on.
        let focus: SystemFocus
        /// Claimed banners.
        let claims: BannerClaims
    }

    /// A started feature.
    /// - Parameters:
    ///   - messages: What was there before.
    ///   - runner: Sends.
    ///   - frontmost: The app in front.
    ///   - people: The contacts; Anna unless a test says otherwise.
    private func makeRig(
        messages: [IncomingMessage]? = [], runner: ScriptRecorder = ScriptRecorder(), frontmost: String? = nil,
        people: any PersonFinding = MemoryPersonFinder(["+15550100": Person(name: "Anna Example")])
    ) async throws -> Rig {
        // Everything allowed.
        let permissions = await TestPermissions(granted: [.accessibility, .fullDiskAccess]).center(
            knowing: [.accessibility, .fullDiskAccess])
        // Services.
        let harness = FeatureHarness(MessageReplyFeature.id, permissions: permissions)
        // The doubles.
        let store = MemoryMessagesStore(messages)
        // Banners.
        let banners = MemoryNotificationBanners()
        // Messages, in German.
        let apps = MemoryAppDirectory([MessageReplyFeature.messagesApp: "Nachrichten"])
        // A Focus nobody knows about.
        let focus = SystemFocus()
        // Nobody else's.
        let claims = BannerClaims()
        // The feature.
        let feature = MessageReplyFeature(
            context: harness.context,
            environment: MessageReplyEnvironment(
                store: store, banners: banners, claims: claims,
                people: people, apps: apps, runner: runner, focus: focus,
                focusDirectory: URL(fileURLWithPath: "/nonexistent"), frontmost: { frontmost },
                copy: { _ in }, now: { Self.now }, scheduler: TaskIslandScheduler()))
        // Started.
        try await feature.start()
        // Ready.
        return Rig(
            feature: feature, harness: harness, store: store, banners: banners, apps: apps, focus: focus,
            claims: claims)
    }

    /// A message.
    /// - Parameters:
    ///   - id: Its number.
    ///   - text: What it says.
    ///   - chat: The conversation.
    ///   - group: The group's name.
    ///   - age: How old it is.
    private func message(
        _ id: Int64, _ text: String, chat: String = anna, group: String? = nil, age: TimeInterval = 1
    ) -> IncomingMessage {
        // From Anna.
        IncomingMessage(
            id: id, handle: "+15550100", text: text, chatID: chat, groupName: group,
            date: Self.now.addingTimeInterval(-age))
    }

    /// New messages show once, one per conversation; old ones and the ones before the start don't.
    @Test func showsNewMessages() async throws {
        // One is there already.
        let old = message(1, "Before")
        // Started.
        let rig = try await makeRig(messages: [old])
        // More came.
        await rig.store.set([
            // Two in one conversation.
            old, message(2, "One"), message(3, "Two"),
            // A group, and one from last night.
            message(4, "Hi all", chat: "any;+;chat1", group: "Team"), message(5, "Late", chat: "x", age: 9_000),
        ])
        // The database changed, twice.
        rig.feature.look()
        // Again.
        rig.feature.look()
        // The newest of each.
        #expect(
            await rig.harness.eventually { rig.harness.said == ["Anna Example: Two", "Anna Example · Team: Hi all"] })
        // A field to answer.
        #expect(rig.harness.popups.popups.first?.card?.takesTyping == true)
        // Held during a Focus by whoever holds popups.
        #expect(rig.harness.popups.popups.first?.importance == .notice)
        // A Focus.
        rig.focus.isOn = true
        // Another one.
        await rig.store.set([message(6, "Quiet")])
        // Changed.
        rig.feature.look()
        // Still two after that.
        try await Task.sleep(for: .milliseconds(50))
        // Quiet.
        #expect(rig.harness.said.count == 2)
        // Stopped.
        await rig.feature.stop()
        // Nothing left.
        #expect(rig.harness.context.resources.isEmpty)
        // Nor hidden.
        #expect(await rig.banners.rules.isEmpty)
    }

    /// Without Contacts a message shows the number, and once Contacts is allowed the next one has the name. The
    /// feature runs all the time.
    @Test func namesComeWithContacts() async throws {
        // Not allowed yet.
        let people = MadeUpContacts(["+15550100": Person(name: "Anna Example")])
        // Started.
        let rig = try await makeRig(people: people)
        // One came.
        await rig.store.set([message(1, "One")])
        // The database changed.
        rig.feature.look()
        // The number.
        #expect(await rig.harness.eventually { rig.harness.said == ["+15550100: One"] })
        // The user allows it.
        await people.allow()
        // Another one.
        await rig.store.set([message(1, "One"), message(2, "Two")])
        // Changed again.
        rig.feature.look()
        // Now with the name.
        #expect(await rig.harness.eventually { rig.harness.said == ["+15550100: One", "Anna Example: Two"] })
        // Stopped.
        await rig.feature.stop()
    }

    /// Messages' banner is hidden and claimed, but not when the messages can't be read.
    @Test func hidesTheBanner() async throws {
        // Started.
        let rig = try await makeRig()
        // The banner.
        let banner = ScreenBanner(id: "1", appName: "Nachrichten", title: "Anna")
        // Claimed.
        #expect(rig.claims.isClaimed(banner))
        // Hidden.
        #expect(await rig.harness.eventually { await rig.banners.rules["messageReply"]?.applies(banner) == true })
        // Not wanted.
        rig.harness.settings[MessageReplySettings.hidesBanner] = false
        // Shown again.
        #expect(await rig.harness.eventually { await rig.banners.rules.isEmpty } && !rig.claims.isClaimed(banner))
        // Stopped.
        await rig.feature.stop()
        // Unreadable messages.
        let blind = try await makeRig(messages: nil)
        // macOS's banner is all there is.
        #expect(!blind.claims.isClaimed(banner))
        // Stopped.
        await blind.feature.stop()
    }

    /// With Messages in front the user sees it already.
    @Test func staysOutOfMessages() async throws {
        // In front.
        let rig = try await makeRig(frontmost: MessageReplyFeature.messagesApp)
        // One came.
        await rig.store.set([message(1, "Hi")])
        // Changed.
        rig.feature.look()
        // Long enough.
        try await Task.sleep(for: .milliseconds(50))
        // Nothing.
        #expect(rig.harness.said.isEmpty)
        // Stopped.
        await rig.feature.stop()
    }

    /// Answers go to the conversation; if Messages doesn't know it, to the person; and never
    /// anywhere else when that isn't allowed.
    @Test func sendsAnswers() async throws {
        // The text tries to break out.
        let text = "He said \"hi\"\nend tell"
        // The message.
        let one = message(1, "Hi")
        // The script.
        let script = ReplyScript.toConversation(text, answering: one)
        // Escaped, on one line.
        #expect(script.contains(#"send "He said \"hi\"\nend tell" to chat id "any;-;+15550100""#))
        // Four lines, no more.
        #expect(script.split(separator: "\n").count == 3)
        // A person, over the same service.
        #expect(ReplyScript.toPerson("Yes", answering: one)?.contains("participant \"+15550100\"") == true)
        // A group has no person.
        #expect(ReplyScript.toPerson("Yes", answering: message(2, "Hi", group: "Team")) == nil)
    }

    /// The card says how it went and falls back to the person.
    @Test(arguments: [
        // Works at once, works the second time, refused.
        ("nothing", "", 1, true), ("chat id", "Can't get chat id. (-1728)", 2, true),
        // Not allowed: no second try.
        ("chat id", "Not authorized to send Apple events to Messages. (-1743)", 1, false),
    ]) func reportsSending(failing: String, output: String, scripts: Int, works: Bool) async throws {
        // Fails as wanted.
        let runner = ScriptRecorder(failures: [failing: output])
        // Started.
        let rig = try await makeRig(runner: runner)
        // One came.
        await rig.store.set([message(1, "Hi")])
        // Changed.
        rig.feature.look()
        // Shown.
        #expect(await rig.harness.eventually { rig.feature.card(for: Self.anna) != nil })
        // The card.
        let card = try #require(rig.feature.card(for: Self.anna))
        // Nothing typed.
        card.send()
        // Nothing sent.
        #expect(card.sending == .idle)
        // An answer.
        card.reply = "Yes"
        // Sent.
        card.send()
        // Twice does nothing.
        card.send()
        // Finished.
        #expect(await rig.harness.eventually { card.sending != .sending })
        // As expected.
        #expect((card.sending == .sent) == works)
        // As often as expected.
        #expect(await runner.scripts.count == scripts)
        // The text is still there to try again.
        #expect(card.reply == "Yes")
        // Stopped.
        await rig.feature.stop()
    }

    /// Codes are found in messages about codes, and only there.
    @Test func findsCodes() {
        // Codes.
        for (text, code) in [
            // Plain and in halves.
            ("Your Example code is 123456", "123456"), ("123-456 is your verification code", "123456"),
            // With a prefix, in German, in Chinese.
            ("G-654321 is your Google verification code.", "654321"), ("Ihr Einmalpasswort: 9876", "9876"),
            // With a full stop after it.
            ("【Example】验证码4711，请勿泄露", "4711"), ("Use code 445566.", "445566"),
        ] {
            // Found.
            #expect(OneTimeCode.find(in: text) == code, "\(text)")
        }
        // No codes.
        for text in [
            // A time, a price, a phone number, a year without a word about codes.
            "The code review is at 14:30", "Code sale: $1299.99", "Call me at 5550199", "See you in 2027",
            // Too long.
            "Tracking code 123456789012",
        ] {
            // Nothing.
            #expect(OneTimeCode.find(in: text) == nil, "\(text)")
        }
    }
}
