// Foundation provides URLRequest.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// The secret store and web-request helpers that features share.
@Suite("Support")
struct SupportTests {
    /// The in-memory store saves, replaces and deletes; empty strings delete.
    @Test func inMemorySecrets() {
        // Start with one secret.
        let store = InMemorySecretStore(["a": "1"])
        // It reads back.
        #expect(store.secret(for: "a") == "1")
        // Replace it.
        store.setSecret("2", for: "a")
        // The new value reads back.
        #expect(store.secret(for: "a") == "2")
        // An empty string deletes.
        store.setSecret("", for: "a")
        // Gone.
        #expect(store.secret(for: "a") == nil)
        // Nil deletes too, even for a missing account.
        store.setSecret(nil, for: "b")
        // Still nothing.
        #expect(store.secret(for: "b") == nil)
    }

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
}
