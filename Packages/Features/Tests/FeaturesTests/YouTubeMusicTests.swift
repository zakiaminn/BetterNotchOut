// Foundation provides Data and URLRequest.
import Foundation
// NotchKit provides the in-memory secret store.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Tests for the YouTube Music desktop app's API (MUS-09): requests, answers, and that nothing is
/// sent when the app isn't there.
@Suite struct YouTubeMusicTests {
    /// Requests go to loopback, carry the token, and send JSON bodies.
    @Test func requests() throws {
        // A seek.
        let body = try JSONSerialization.data(withJSONObject: ["seconds": 42])
        // The request.
        let request = try #require(
            YouTubeMusicClient.request(port: 26538, path: "seek-to", method: "POST", token: "abc", body: body))
        // Loopback, versioned path.
        #expect(request.url?.absoluteString == "http://127.0.0.1:26538/api/v1/seek-to")
        // A POST.
        #expect(request.httpMethod == "POST")
        // The token.
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer abc")
        // JSON.
        #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
        // The authorization request names BetterNotchOut.
        let auth = try #require(YouTubeMusicClient.authRequest(port: 26538))
        // Its address.
        #expect(auth.url?.absoluteString == "http://127.0.0.1:26538/auth/BetterNotchOut")
    }

    /// Tokens and ratings are read from the app's answers.
    @Test func answers() {
        // A token.
        #expect(YouTubeMusicClient.parseToken(Data(#"{"accessToken":"t0k"}"#.utf8)) == "t0k")
        // An empty token is none.
        #expect(YouTubeMusicClient.parseToken(Data(#"{"accessToken":""}"#.utf8)) == nil)
        // Liked.
        #expect(YouTubeMusicClient.parseLikeState(Data(#"{"state":"LIKE"}"#.utf8)) == .like)
        // No rating.
        #expect(YouTubeMusicClient.parseLikeState(Data(#"{"state":null}"#.utf8)) == .indifferent)
        // Not an answer.
        #expect(YouTubeMusicClient.parseLikeState(Data("oops".utf8)) == nil)
    }

    /// With nothing listening on the port, requests fail quietly and no token is saved.
    @Test func nothingListening() async {
        // An in-memory store.
        let secrets = MemorySecretStore()
        // Port 9 (discard) is never served here.
        let client = YouTubeMusicClient(port: 9, secrets: secrets)
        // No answer.
        #expect(await client.likeState() == nil)
        // No token kept.
        #expect(secrets.secret(for: YouTubeMusicClient.secretAccount) == nil)
    }
}
