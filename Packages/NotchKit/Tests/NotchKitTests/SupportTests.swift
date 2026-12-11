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
