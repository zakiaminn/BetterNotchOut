// Foundation provides UserDefaults and URL.
import Foundation
// NotchKit provides settings, permissions and the context.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides OSAllocatedUnfairLock for the permission switch.
import os

// The feature under test.
@testable import QuickMessage

/// Records the scripts it's given instead of running them: nothing is ever sent from the tests.
actor MessagesScriptRecorder: AppleScriptRunning {
    /// Every script received.
    private(set) var scripts: [String] = []
    /// An error to throw instead of succeeding, if any.
    private let failure: AppleScriptError?

    /// Creates a recorder.
    /// - Parameter failure: An error to throw, or nil to succeed.
    init(failure: AppleScriptError? = nil) {
        // Keep it.
        self.failure = failure
    }

    /// Records the script and never runs it.
    /// - Parameter source: The script.
    func run(_ source: String) throws {
        // Record it.
        scripts.append(source)
        // Fail when asked to.
        if let failure { throw failure }
    }
}

/// An address book in memory that searches like Contacts does (any name containing the text).
actor FakeContactFinder: ContactFinding {
    /// The contacts it holds.
    private let cards: [ContactCard]
    /// The searches it received.
    private(set) var searches: [String] = []

    /// Creates an address book.
    /// - Parameter cards: The contacts.
    init(_ cards: [ContactCard]) {
        // Keep them.
        self.cards = cards
    }

    /// Contacts whose name contains the text, ignoring case.
    /// - Parameter name: The text.
    func contacts(matching name: String) -> [ContactCard] {
        // Record it.
        searches.append(name)
        // A loose match, like Contacts' own.
        return cards.filter { $0.name.localizedCaseInsensitiveContains(name) }
    }
}

/// A Contacts permission the tests can flip; asking grants it.
final class ContactsSwitch: Sendable {
    /// The state.
    private let state: OSAllocatedUnfairLock<PermissionState>

    /// Creates a switch.
    /// - Parameter state: The starting state.
    init(_ state: PermissionState) {
        // Store it.
        self.state = OSAllocatedUnfairLock(initialState: state)
    }

    /// A Contacts descriptor that reads this switch.
    var descriptor: PermissionDescriptor {
        // Closures that read and flip the switch.
        PermissionDescriptor(
            permission: .contacts, title: "Contacts", reason: "Test", settingsURL: URL(fileURLWithPath: "/"),
            suggestsRestartAfterGrant: false,
            check: { [state] in
                // The current state.
                state.withLock { $0 }
            },
            request: { [state] in
                // The user said yes.
                state.withLock { $0 = .granted }
            })
    }
}

/// Quick Message (HOME-11): recipients, contact matching, the script and the confirm-then-send flow.
@MainActor
@Suite("Quick Message")
struct QuickMessageTests {
    /// Three contacts for the fake address book.
    let people = [
        // Two numbers and an address.
        ContactCard(
            id: "1", name: "Anna Smith",
            handles: [
                ContactHandle(value: "+1 (555) 010-1111", label: "mobile", isPhone: true),
                ContactHandle(value: "anna@example.com", label: "home", isPhone: false),
            ]),
        // A surname match.
        ContactCard(
            id: "2", name: "Joanna Annandale",
            handles: [ContactHandle(value: "+44 20 7946 0000", label: "work", isPhone: true)]),
        // Unreachable: no handles.
        ContactCard(id: "3", name: "Anna Nobody", handles: []),
        // An exact match.
        ContactCard(
            id: "4", name: "Anna", handles: [ContactHandle(value: "anna2@example.com", label: "", isPhone: false)]),
    ]

    /// A model over fakes.
    /// - Parameters:
    ///   - access: The Contacts switch.
    ///   - finder: The fake address book.
    ///   - runner: The recorder.
    ///   - service: The starting service.
    func makeModel(
        access: ContactsSwitch, finder: FakeContactFinder, runner: MessagesScriptRecorder,
        service: MessageService = .iMessage
    ) -> QuickMessageModel {
        // A permissions center that only knows the fake descriptor.
        let permissions = PermissionsCenter()
        // Register it.
        permissions.register(access.descriptor)
        // The model.
        return QuickMessageModel(service: service, permissions: permissions, finder: finder, runner: runner)
    }

    /// Numbers lose their punctuation, addresses are lowercased, and anything else is a name.
    @Test func parsesRecipients() {
        // Blank.
        #expect(Recipient.parse("   ") == nil)
        // An international number.
        #expect(Recipient.parse(" +1 (555) 010-9999 ") == .phone("+15550109999"))
        // A local number with dots.
        #expect(Recipient.parse("020.7946.0000") == .phone("02079460000"))
        // An email.
        #expect(Recipient.parse("Sam@Example.COM") == .email("sam@example.com"))
        // A name.
        #expect(Recipient.parse("Anna") == .name("Anna"))
        // Digits with letters are a name, not a number.
        #expect(Recipient.parse("555 Pizza") == .name("555 Pizza"))
        // Too short to be a number.
        #expect(Recipient.parse("12") == .name("12"))
        // Too long to be a number.
        #expect(Recipient.parse("1234567890123456") == .name("1234567890123456"))
        // A plus in the middle isn't a number.
        #expect(Recipient.parse("555+1234") == .name("555+1234"))
        // Only numbers and addresses have a handle.
        #expect(Recipient.name("Anna").handle == nil && Recipient.phone("+1555").handle == "+1555")
    }

    /// Exact names first, then prefixes, then later words; unreachable contacts left out.
    @Test func ranksContacts() {
        // Rank for "anna".
        let ranked = ContactMatching.rank(people, for: "anna")
        // Exact, prefix, then a later word's prefix; "Anna Nobody" has no handles.
        #expect(ranked.map(\.name) == ["Anna", "Anna Smith", "Joanna Annandale"])
        // Accents and case don't matter.
        #expect(ContactMatching.score(name: ContactMatching.fold("Ánna"), query: ContactMatching.fold("anna")) == 0)
    }

    /// Without Contacts access a name isn't searched; allowing it searches and offers matches.
    @Test func looksNamesUpAfterAccess() async throws {
        // Denied for now.
        let access = ContactsSwitch(.denied)
        // The address book.
        let finder = FakeContactFinder(people)
        // The model.
        let model = makeModel(access: access, finder: finder, runner: MessagesScriptRecorder())
        // Type a name.
        model.recipientText = "Smith"
        // Look it up.
        await model.lookUp()
        // Nothing was searched.
        let searchesBefore = await finder.searches
        // Access is needed.
        #expect(model.lookup == .needsAccess && searchesBefore.isEmpty)
        // Not asked yet, so the button shows macOS's prompt.
        #expect(!model.accessWasDenied)
        // Press "Allow".
        await model.requestContactsAccess()
        // Searched.
        #expect(await finder.searches == ["Smith"])
        // Anna Smith offered.
        #expect(model.lookup == .done && model.matches.map(\.name) == ["Anna Smith"])
        // Pick her mobile.
        let card = try #require(model.matches.first)
        // The phone handle.
        model.choose(card, handle: card.handles[0])
        // The number without punctuation.
        #expect(model.handle == "+15550101111")
        // Described with her name.
        #expect(model.recipientDescription == "Anna Smith (+15550101111)")
    }

    /// Numbers and addresses need no lookup and no Contacts access.
    @Test func typedHandlesNeedNoLookup() async {
        // The address book.
        let finder = FakeContactFinder(people)
        // The model, without access.
        let model = makeModel(access: ContactsSwitch(.denied), finder: finder, runner: MessagesScriptRecorder())
        // Type a number.
        model.recipientText = "+44 20 7946 0000"
        // Look up does nothing for numbers.
        await model.lookUp()
        // What was searched.
        let searches = await finder.searches
        // Nothing searched, nothing asked.
        #expect(searches.isEmpty && model.lookup == .idle)
        // The handle is the number.
        #expect(model.handle == "+442079460000")
    }

    /// SMS needs a phone number; picking an address switches to iMessage.
    @Test func smsNeedsAPhoneNumber() throws {
        // The model on SMS.
        let model = makeModel(
            access: ContactsSwitch(.granted), finder: FakeContactFinder([]), runner: MessagesScriptRecorder(),
            service: .sms)
        // An address.
        model.recipientText = "sam@example.com"
        // Some text.
        model.message = "Hi"
        // Not sendable by SMS.
        #expect(model.problem != nil && !model.canSend)
        // iMessage is fine.
        model.service = .iMessage
        // Sendable.
        #expect(model.problem == nil && model.canSend)
        // Back to SMS, then pick an address from a contact.
        model.service = .sms
        // Anna's address.
        let anna = people[0]
        // Pick it.
        model.choose(anna, handle: anna.handles[1])
        // Switched to iMessage.
        #expect(model.service == .iMessage)
    }

    /// The script names the service, and the recipient and text are escaped into single literals.
    @Test func buildsTheMessagesScript() {
        // A message trying to break out of its string, with a line break.
        let script = MessagesScript.make(
            text: "Line one \"quoted\" \\\nline two\") & (do shell script \"say hi", handle: "+15550109999",
            service: .iMessage)
        // Five lines exactly: the text's line break was escaped.
        #expect(script.split(separator: "\n").count == 5)
        // The iMessage account.
        #expect(script.contains("1st account whose service type = iMessage"))
        // The participant.
        #expect(script.contains(#"participant "+15550109999" of targetAccount"#))
        // The text as one escaped literal.
        #expect(
            script.contains(
                #"send "Line one \"quoted\" \\\nline two\") & (do shell script \"say hi" to targetParticipant"#))
        // SMS uses the SMS account.
        #expect(MessagesScript.make(text: "x", handle: "+1555", service: .sms).contains("service type = SMS"))
        // Quoting matches the Notes rules.
        #expect(MessagesScript.quoted("tab\there\r\nend") == #""tab\there\nend""#)
    }

    /// Send asks first; cancelling sends nothing; confirming hands the script to the runner, which
    /// only records it.
    @Test func confirmsBeforeSending() async throws {
        // The recorder.
        let runner = MessagesScriptRecorder()
        // The model.
        let model = makeModel(access: ContactsSwitch(.granted), finder: FakeContactFinder([]), runner: runner)
        // A recipient.
        model.recipientText = "sam@example.com"
        // A message.
        model.message = "On my way"
        // Ready.
        #expect(model.canSend)
        // Confirming without asking does nothing.
        await model.confirmSend()
        // Nothing recorded.
        #expect(await runner.scripts.isEmpty)
        // Ask.
        model.askToSend()
        // The confirmation shows.
        #expect(model.phase == .confirming)
        // Cancel.
        model.cancelSend()
        // What was recorded.
        let afterCancel = await runner.scripts
        // Back to writing, nothing recorded.
        #expect(model.phase == .composing && afterCancel.isEmpty)
        // Ask again and confirm.
        model.askToSend()
        // Confirm.
        await model.confirmSend()
        // One script, recorded and never run.
        let script = try #require(await runner.scripts.first)
        // To Sam, saying "On my way".
        #expect(script.contains(#"participant "sam@example.com""#) && script.contains(#"send "On my way""#))
        // Sent, the text cleared, the recipient kept.
        #expect(model.phase == .sent && model.message.isEmpty && model.recipientText == "sam@example.com")
    }

    /// A refused Automation keeps the message and explains.
    @Test func explainsAutomationRefusal() async {
        // A recorder that reports refused Automation.
        let runner = MessagesScriptRecorder(failure: AppleScriptError(output: "Not authorized (-1743)"))
        // The model.
        let model = makeModel(access: ContactsSwitch(.granted), finder: FakeContactFinder([]), runner: runner)
        // A recipient.
        model.recipientText = "+15550109999"
        // A message.
        model.message = "Hello"
        // Ask.
        model.askToSend()
        // Confirm.
        await model.confirmSend()
        // Kept.
        #expect(model.message == "Hello")
        // Explained.
        guard case .failed(let message) = model.phase else {
            // Wrong phase.
            Issue.record("expected a failure, got \(model.phase)")
            // Stop.
            return
        }
        // Mentions Automation.
        #expect(message.contains("Automation"))
    }

    /// Starting needs no permission, registers Contacts, adds the tab and runs nothing; typing a
    /// name schedules one lookup through the ledger; stopping removes everything.
    @Test func startsWithoutAccessAndCleansUp() async throws {
        // Needs nothing to start.
        #expect(QuickMessageFeature.requiredPermissions.isEmpty)
        // Fresh services.
        let permissions = PermissionsCenter()
        // An empty tab bar.
        let tabs = TabRegistry()
        // A throwaway settings store.
        let suiteName = "QuickMessageTests.\(UUID().uuidString)"
        // Fresh suites always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // The context.
        let context = FeatureContext(
            featureID: QuickMessageFeature.id, settings: SettingsStore(defaults: defaults), permissions: permissions,
            tabs: tabs)
        // The recorder.
        let runner = MessagesScriptRecorder()
        // The address book.
        let finder = FakeContactFinder([])
        // The feature over fakes.
        let feature = QuickMessageFeature(context: context, finder: finder, runner: runner)
        // Start.
        try await feature.start()
        // Contacts is listed.
        #expect(permissions.descriptor(for: .contacts) != nil)
        // The tab.
        #expect(tabs.tabs.map(\.id) == [QuickMessageFeature.tabID])
        // The running model.
        let model = try #require(feature.model)
        // Type a name.
        model.recipientText = "An"
        // Type more.
        model.recipientText = "Ann"
        // One pending lookup.
        #expect(context.resources.count(of: .task) == 1)
        // Stop before it fires.
        await feature.stop()
        // What was searched.
        let searches = await finder.searches
        // What was run.
        let scripts = await runner.scripts
        // Nothing searched, nothing run.
        #expect(searches.isEmpty && scripts.isEmpty)
        // Nothing left.
        #expect(context.resources.isEmpty && tabs.tabs.isEmpty)
        // Clean up the suite.
        defaults.removePersistentDomain(forName: suiteName)
    }
}
