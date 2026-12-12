// Contacts provides its authorization statuses.
import Contacts
// EventKit provides its authorization statuses.
import EventKit
// Foundation provides URLRequest.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The web-request helpers that features share.
@Suite("Support")
struct SupportTests {
    /// The fixture fetcher answers from its picker, 404s the rest, and the helpers check statuses.
    @Test func fixtureFetcher() async throws {
        // Answers one URL with JSON.
        let fetcher = FixtureFetcher { request in
            // Only the known URL.
            request.url?.path == "/ok" ? .text(#"{"value": 7}"#) : nil
        }
        // A decodable shape for the JSON.
        struct Payload: Decodable {
            /// The number.
            let value: Int
        }
        // The known URL decodes.
        let payload = try await fetcher.json(
            Payload.self, for: URLRequest(url: URL(string: "https://example.invalid/ok") ?? URL(fileURLWithPath: "/")))
        // With its value.
        #expect(payload.value == 7)
        // Anything else is a 404, which the helper turns into an error.
        await #expect(throws: HTTPError.status(404)) {
            // An unknown path.
            try await fetcher.successfulData(
                for: URLRequest(url: URL(string: "https://example.invalid/missing") ?? URL(fileURLWithPath: "/")))
        }
    }

    /// Never asked reads as unknown, so features offer macOS's prompt instead of System Settings.
    @Test func personalDataStates() {
        // Calendars and reminders: only full access is granted.
        #expect(PermissionDescriptor.eventKitState(.fullAccess) == .granted)
        // Not asked yet.
        #expect(PermissionDescriptor.eventKitState(.notDetermined) == .unknown)
        // Refused.
        #expect(PermissionDescriptor.eventKitState(.denied) == .denied)
        // Add-only access can't read events.
        #expect(PermissionDescriptor.eventKitState(.writeOnly) == .denied)
        // Contacts: authorized is granted.
        #expect(PermissionDescriptor.contactsState(.authorized) == .granted)
        // Not asked yet.
        #expect(PermissionDescriptor.contactsState(.notDetermined) == .unknown)
        // Refused.
        #expect(PermissionDescriptor.contactsState(.denied) == .denied)
    }
}

/// Calendars and reminders access stays right while macOS's own status is out of date.
@Suite("EventKit access")
struct EventKitAccessTests {
    /// Stands in for the user: hands out answers in order and counts the questions.
    private actor Answers {
        /// What to answer next; the last one repeats.
        private var queue: [Bool?]
        /// How often it was asked.
        private(set) var count = 0

        /// Creates the stand-in.
        /// - Parameter queue: The answers, in order.
        init(_ queue: [Bool?]) {
            // Keep them.
            self.queue = queue
        }

        /// The next answer.
        func next() -> Bool? {
            // One more question.
            count += 1
            // Keep the last answer for later questions.
            return queue.count > 1 ? queue.removeFirst() : queue[0]
        }
    }

    /// A checker whose macOS status never changes, like the real one after a grant.
    /// - Parameters:
    ///   - status: What macOS keeps saying.
    ///   - answers: The stand-in user.
    ///   - maxAge: How long an answer is used; zero asks at every check.
    private func access(
        reporting status: EKAuthorizationStatus, _ answers: Answers, maxAge: Duration = .seconds(60)
    ) -> EventKitAccess {
        // Nothing here reaches EventKit.
        EventKitAccess(readStatus: { _ in status }, ask: { _ in await answers.next() }, maxAge: maxAge)
    }

    /// A grant counts right away, only for what was asked about, and checking first asks nothing.
    @Test func noticesGrantWithoutRestart() async {
        // The user allows it.
        let answers = Answers([true])
        // macOS keeps saying "never asked".
        let access = access(reporting: .notDetermined, answers)
        // Before asking, that's right.
        #expect(await access.status(for: .event) == .notDetermined)
        // And checking didn't ask.
        #expect(await answers.count == 0)
        // Ask.
        await access.request(.event)
        // Granted, whatever macOS's status says.
        #expect(await access.status(for: .event) == .fullAccess)
        // Reminders weren't asked about.
        #expect(await access.status(for: .reminder) == .notDetermined)
        // A fresh answer is used as it is: only the request itself asked.
        #expect(await answers.count == 1)
    }

    /// A refusal counts too, and allowing it later in System Settings is noticed.
    @Test func noticesRefusalThenGrant() async {
        // Refused when asked and at the first check, allowed after that.
        let access = access(reporting: .notDetermined, Answers([false, false, true]), maxAge: .zero)
        // Ask.
        await access.request(.event)
        // Refused.
        #expect(await access.status(for: .event) == .denied)
        // Allowed since.
        #expect(await access.status(for: .event) == .fullAccess)
    }

    /// When asking fails there's no answer, so macOS's status stands and checks don't ask again.
    @Test func failedQuestionIsNoAnswer() async {
        // Asking fails.
        let answers = Answers([nil])
        // macOS says "never asked".
        let access = access(reporting: .notDetermined, answers)
        // Try to ask.
        await access.request(.event)
        // Still not asked.
        #expect(await access.status(for: .event) == .notDetermined)
        // Only the request itself asked.
        #expect(await answers.count == 1)
    }

    /// Any other status from macOS is used as it is.
    @Test func trustsRealStatuses() async {
        // The user allowed it once.
        let answers = Answers([true])
        // macOS now says it's refused, e.g. turned off in System Settings.
        let access = access(reporting: .denied, answers)
        // Ask.
        await access.request(.event)
        // macOS's status wins.
        #expect(await access.status(for: .event) == .denied)
        // Only the request itself asked.
        #expect(await answers.count == 1)
    }
}
