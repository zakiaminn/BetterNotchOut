// Foundation provides URLRequest, HTTPURLResponse and NSLock.
import Foundation
// NotchKit provides the in-memory secret store.
import NotchKit
// SystemBridge provides the states Now Playing reads.
import SystemBridge
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The feature under test.
@testable import NowPlaying

/// Stands in for Spotify's servers: answers each request from a closure and keeps what was asked.
final class StubSpotify: @unchecked Sendable {
    /// What to answer: a status and a JSON body, or nil for no connection.
    typealias Handler = @Sendable (URLRequest) -> (Int, String)?

    /// Guards the list.
    private let lock = NSLock()
    /// What was asked, in order.
    private var asked: [URLRequest] = []
    /// Answers requests.
    private let handler: Handler

    /// Creates a stub.
    /// - Parameter handler: Answers requests.
    init(_ handler: @escaping Handler) {
        // Keep it.
        self.handler = handler
    }

    /// What was asked so far.
    var requests: [URLRequest] { lock.withLock { asked } }

    /// How many requests went to a path.
    /// - Parameter path: The end of the URL's path.
    func count(_ path: String) -> Int {
        // By suffix.
        requests.filter { $0.url?.path.hasSuffix(path) == true }.count
    }

    /// The transport to hand to a client.
    var transport: SpotifyTransport {
        // Records, then answers.
        { [self] request in
            // Record it.
            lock.withLock { asked.append(request) }
            // Let other tasks run meanwhile, like a real request.
            try? await Task.sleep(for: .milliseconds(5))
            // No connection.
            guard let (status, body) = handler(request), let url = request.url,
                // The response.
                let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
            else { throw URLError(.notConnectedToInternet) }
            // The answer.
            return (Data(body.utf8), response)
        }
    }
}

/// Tests for signing in to Spotify with a pasted client ID (MUS-08): the PKCE values, the pages
/// and the answers.
@Suite struct SpotifyAuthTests {
    /// The challenge matches the example in RFC 7636, appendix B.
    @Test func challenge() {
        // The RFC's pair.
        #expect(
            SpotifyAuth.challenge(for: "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk")
                == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    /// Verifiers are long enough, use only allowed characters and never repeat.
    @Test func verifier() {
        // One.
        let verifier = SpotifyAuth.makeVerifier()
        // 43 to 128 characters.
        #expect((43...128).contains(verifier.count))
        // Letters, digits, - and _.
        #expect(verifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") })
        // Not the same twice.
        #expect(verifier != SpotifyAuth.makeVerifier())
    }

    /// The sign-in page carries everything Spotify needs.
    @Test func authorizePage() throws {
        // The page.
        let url = try #require(SpotifyAuth.authorizeURL(clientID: "app", challenge: "ch", state: "st"))
        // Spotify's own.
        #expect(url.absoluteString.hasPrefix("https://accounts.spotify.com/authorize?"))
        // Its parameters by name.
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Looks one up.
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // The user's app.
        #expect(value("client_id") == "app")
        // A code, with a SHA-256 challenge.
        #expect(value("response_type") == "code" && value("code_challenge_method") == "S256")
        // The challenge and state.
        #expect(value("code_challenge") == "ch" && value("state") == "st")
        // The address users register.
        #expect(value("redirect_uri") == "betternotchout://spotify-callback")
        // Every scope.
        #expect(value("scope")?.split(separator: " ").count == SpotifyAuth.scopes.count)
    }

    /// Only an answer to this sign-in gives a code.
    @Test func callback() throws {
        // Reads an answer's query.
        func code(_ query: String) throws -> Result<String, SpotifyAuthError> {
            // Against the state "st".
            SpotifyAuth.code(
                from: try #require(URL(string: "betternotchout://spotify-callback?\(query)")), state: "st")
        }
        // The code.
        #expect(try code("code=abc&state=st") == .success("abc"))
        // Another sign-in's answer, or one without a state.
        #expect(try code("code=abc&state=other") == .failure(.stateMismatch))
        // No state at all.
        #expect(try code("code=abc") == .failure(.stateMismatch))
        // Cancel on Spotify's page.
        #expect(try code("error=access_denied&state=st") == .failure(.cancelled))
        // Any other error.
        #expect(try code("error=server_error&state=st") == .failure(.refused("server_error")))
    }

    /// Token requests are form posts without a client secret, with values escaped.
    @Test func tokenRequests() throws {
        // A code exchange.
        let exchange = try #require(SpotifyAuth.tokenRequest(clientID: "app", code: "a+b/c", verifier: "ver"))
        // Its form.
        let form = String(data: try #require(exchange.httpBody), encoding: .utf8)
        // Every field, escaped.
        #expect(
            form
                == "grant_type=authorization_code&code=a%2Bb%2Fc&redirect_uri=betternotchout%3A%2F%2Fspotify-callback&client_id=app&code_verifier=ver"
        )
        // A form post.
        #expect(exchange.httpMethod == "POST")
        // Labeled as one.
        #expect(exchange.value(forHTTPHeaderField: "Content-Type") == "application/x-www-form-urlencoded")
        // No client secret.
        #expect(exchange.value(forHTTPHeaderField: "Authorization") == nil)
        // A refresh.
        let refresh = try #require(SpotifyAuth.refreshRequest(clientID: "app", refreshToken: "r1"))
        // Its form.
        #expect(
            String(data: try #require(refresh.httpBody), encoding: .utf8)
                == "grant_type=refresh_token&refresh_token=r1&client_id=app")
    }

    /// A refresh answer may leave the refresh token out; the one in use stays.
    @Test func tokens() {
        // Now.
        let now = Date(timeIntervalSince1970: 1000)
        // A first answer.
        let first = SpotifyAuth.parseTokens(
            Data(#"{"access_token":"a1","refresh_token":"r1","expires_in":3600}"#.utf8), previousRefresh: nil, now: now)
        // Both tokens and the expiry.
        #expect(first == SpotifyTokens(access: "a1", refresh: "r1", expires: now.addingTimeInterval(3600)))
        // A refresh without a new refresh token.
        let second = SpotifyAuth.parseTokens(
            Data(#"{"access_token":"a2","expires_in":3600}"#.utf8), previousRefresh: "r1", now: now)
        // The old one stays.
        #expect(second?.refresh == "r1")
        // None at all isn't enough.
        #expect(SpotifyAuth.parseTokens(Data(#"{"access_token":"a2"}"#.utf8), previousRefresh: nil, now: now) == nil)
        // Good for now, refreshed a minute early.
        #expect(first?.needsRefresh(now: now) == false)
        // Nearly out.
        #expect(first?.needsRefresh(now: now.addingTimeInterval(3550)) == true)
    }

    /// Client IDs are 32 letters and digits.
    @Test func clientIDs() {
        // One.
        #expect(SpotifyAuth.isValidClientID(String(repeating: "a1", count: 16)))
        // Too short.
        #expect(!SpotifyAuth.isValidClientID("a1"))
        // A link.
        #expect(!SpotifyAuth.isValidClientID("https://developer.spotify.com/da"))
        // None ships with the app for now.
        #expect(SpotifyAuth.bundledClientID == nil)
    }
}

/// Tests for the Web API client (MUS-08): tokens, saving and playlists, against a stub.
@Suite struct SpotifyClientTests {
    /// When the tests take place.
    static let now = Date(timeIntervalSince1970: 1_000_000)

    /// A store with a client ID and tokens.
    /// - Parameter expiresIn: Seconds until the access token runs out.
    static func store(expiresIn: TimeInterval = 3600) throws -> MemorySecretStore {
        // The tokens.
        let tokens = SpotifyTokens(access: "a1", refresh: "r1", expires: now.addingTimeInterval(expiresIn))
        // As the client keeps them.
        let json = String(data: try JSONEncoder().encode(tokens), encoding: .utf8)
        // With a client ID.
        return MemorySecretStore([
            // The app.
            SpotifyClient.clientIDAccount: "app",
            // The tokens.
            SpotifyClient.tokensAccount: json ?? "",
        ])
    }

    /// A client on a stub.
    /// - Parameters:
    ///   - stub: The stand-in servers.
    ///   - secrets: The store.
    static func client(_ stub: StubSpotify, _ secrets: MemorySecretStore) -> SpotifyClient {
        // At a fixed time.
        SpotifyClient(secrets: secrets, transport: stub.transport, now: { now })
    }

    /// Without tokens nothing is sent.
    @Test func signedOut() async {
        // Would answer anything.
        let stub = StubSpotify { _ in (200, "[true]") }
        // Nothing stored.
        let client = Self.client(stub, MemorySecretStore())
        // Not connected.
        #expect(await client.isConnected() == false)
        // No answer.
        #expect(await client.isSaved("spotify:track:1") == nil)
        // Nothing asked.
        #expect(stub.requests.isEmpty)
    }

    /// Signing in keeps the tokens, so the next launch is connected; another client ID signs out.
    @Test func signInAndClientID() async {
        // Hands out tokens.
        let stub = StubSpotify { _ in (200, #"{"access_token":"a1","refresh_token":"r1","expires_in":3600}"#) }
        // Nothing stored.
        let secrets = MemorySecretStore()
        // The client.
        let client = Self.client(stub, secrets)
        // Without an ID there's nothing to sign in to.
        guard case .failure(.noClientID) = await client.signIn(code: "c", verifier: "v") else {
            // Should have failed.
            Issue.record("signed in without a client ID")
            // Stop.
            return
        }
        // Pasted with spaces around it.
        await client.setClientID("  app\n")
        // Trimmed.
        #expect(await client.pastedClientID() == "app")
        // Signed in.
        guard case .success = await client.signIn(code: "c", verifier: "v") else {
            // Should have worked.
            Issue.record("sign-in failed")
            // Stop.
            return
        }
        // A new client on the same store, like the next launch.
        #expect(await Self.client(stub, secrets).isConnected())
        // The same ID again changes nothing.
        await client.setClientID("app")
        // Still connected.
        #expect(await client.isConnected())
        // Another one signs out.
        await client.setClientID("app2")
        // Tokens belong to one app.
        #expect(await client.isConnected() == false)
        // Gone from the store too.
        #expect(secrets.secret(for: SpotifyClient.tokensAccount) == nil)
    }

    /// Requests that need a new token at the same time share one refresh.
    @Test func sharedRefresh() async throws {
        // New tokens, then answers.
        let stub = StubSpotify { request in
            // The token endpoint or the API.
            request.url?.path == "/api/token"
                ? (200, #"{"access_token":"a2","refresh_token":"r2","expires_in":3600}"#) : (200, "[true]")
        }
        // Tokens that ran out.
        let secrets = try Self.store(expiresIn: -10)
        // The client.
        let client = Self.client(stub, secrets)
        // Two at once.
        async let first = client.isSaved("spotify:track:1")
        // The second.
        async let second = client.isSaved("spotify:track:2")
        // Both answered.
        #expect(await first == true)
        // The second too.
        #expect(await second == true)
        // One refresh.
        #expect(stub.count("/api/token") == 1)
        // Both with the new token.
        #expect(
            stub.requests.filter { $0.url?.host == "api.spotify.com" }
                .allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer a2" })
        // The new refresh token is kept.
        #expect(secrets.secret(for: SpotifyClient.tokensAccount)?.contains("r2") == true)
    }

    /// A refused token is refreshed and the request sent once more.
    @Test func refusedToken() async throws {
        // Refuses the old token.
        let stub = StubSpotify { request in
            // A new token.
            if request.url?.path == "/api/token" { return (200, #"{"access_token":"a2","expires_in":3600}"#) }
            // Only the new one works.
            return request.value(forHTTPHeaderField: "Authorization") == "Bearer a2" ? (200, "[false]") : (401, "{}")
        }
        // Tokens that look good.
        let client = Self.client(stub, try Self.store())
        // Answered in the end.
        #expect(await client.isSaved("spotify:track:1") == false)
        // Refused, refreshed, asked again.
        #expect(stub.requests.count == 3)
    }

    /// Revoked tokens sign out and say so; being offline doesn't.
    @Test func revoked() async throws {
        // Offline.
        let offline = Self.client(StubSpotify { _ in nil }, try Self.store(expiresIn: -10))
        // No answer.
        #expect(await offline.isSaved("spotify:track:1") == nil)
        // Still signed in.
        #expect(await offline.isConnected())
        // Spotify says the refresh token is dead.
        let client = Self.client(
            StubSpotify { _ in (400, #"{"error":"invalid_grant"}"#) }, try Self.store(expiresIn: -10))
        // Waits for the notice.
        await confirmation { told in
            // Count it.
            await client.setDisconnectHandler { told() }
            // No answer.
            #expect(await client.isSaved("spotify:track:1") == nil)
        }
        // Signed out.
        #expect(await client.isConnected() == false)
    }

    /// Saving is a PUT, removing a DELETE, both by URI.
    @Test func saving() async throws {
        // Takes anything.
        let stub = StubSpotify { _ in (200, "") }
        // The client.
        let client = Self.client(stub, try Self.store())
        // Save.
        #expect(await client.setSaved(true, uri: "spotify:track:1"))
        // Remove.
        #expect(await client.setSaved(false, uri: "spotify:track:1"))
        // The two methods.
        #expect(stub.requests.map(\.httpMethod) == ["PUT", "DELETE"])
        // The library endpoint.
        #expect(
            stub.requests.allSatisfy {
                // With the song's URI.
                $0.url?.absoluteString == "https://api.spotify.com/v1/me/library?uris=spotify:track:1"
            })
        // A refusal is a failure.
        let refusing = Self.client(StubSpotify { _ in (403, "{}") }, try Self.store())
        // Not saved.
        #expect(await refusing.setSaved(true, uri: "spotify:track:1") == false)
    }

    /// Only the user's own and collaborative playlists are offered, from every page.
    @Test func editablePlaylists() async throws {
        // Two pages of playlists.
        let stub = StubSpotify { request in
            // Who the user is.
            if request.url?.path == "/v1/me" { return (200, #"{"id":"me","display_name":"Zoe"}"#) }
            // The second page.
            if request.url?.query?.contains("offset=50") == true {
                // One of the user's own.
                return (
                    200,
                    #"{"next":null,"items":[{"id":"p4","name":"Late","owner":{"id":"me"},"snapshot_id":"s","items":{"total":3}}]}"#
                )
            }
            // The first page: own, followed, collaborative and a null entry.
            return (
                200,
                #"""
                {"next":"https://api.spotify.com/v1/me/playlists?offset=50","items":[
                {"id":"p1","name":"Mine","owner":{"id":"me"},"snapshot_id":"s","items":{"total":12}},
                {"id":"p2","name":"Followed","owner":{"id":"other"},"collaborative":false,"snapshot_id":"s"},
                null,
                {"id":"p3","name":"Shared","owner":{"id":"other"},"collaborative":true,"snapshot_id":"s","tracks":{"total":7}}
                ]}
                """#
            )
        }
        // The client.
        let client = Self.client(stub, try Self.store())
        // The playlists.
        let playlists = try #require(await client.editablePlaylists())
        // Without the followed one.
        #expect(playlists.map(\.id) == ["p1", "p3", "p4"])
        // Counts from the new field and the old one.
        #expect(playlists.map(\.total) == [12, 7, 3])
    }

    /// A playlist is read through once per version, and adding keeps the answer current.
    @Test func playlistContents() async throws {
        // Two pages of items, then a new version after adding.
        let stub = StubSpotify { request in
            // Adding.
            if request.httpMethod == "POST" { return (201, #"{"snapshot_id":"s2"}"#) }
            // The second page, with the old field name.
            if request.url?.query?.contains("offset=100") == true {
                // One song.
                return (200, #"{"next":null,"items":[{"track":{"uri":"spotify:track:2"}}]}"#)
            }
            // The first page, with a removed song.
            return (
                200,
                #"{"next":"https://api.spotify.com/v1/playlists/p1/items?offset=100","items":[{"item":{"uri":"spotify:track:1"}},{"item":null}]}"#
            )
        }
        // The client.
        let client = Self.client(stub, try Self.store())
        // A playlist at a version.
        func playlist(_ snapshot: String, total: Int = 2) -> SpotifyPlaylist {
            // Small enough to check.
            SpotifyPlaylist(
                id: "p1", name: "Mine", ownerID: "me", collaborative: false, snapshot: snapshot, total: total)
        }
        // On the second page.
        #expect(await client.playlist(playlist("s1"), contains: "spotify:track:2") == true)
        // Not there.
        #expect(await client.playlist(playlist("s1"), contains: "spotify:track:3") == false)
        // Read once: two pages.
        #expect(stub.requests.count == 2)
        // Added.
        #expect(await client.add("spotify:track:3", to: playlist("s1")))
        // The song in the body.
        let body = try #require(stub.requests.last?.httpBody)
        // As a list of URIs.
        #expect(try JSONSerialization.jsonObject(with: body) as? [String: [String]] == ["uris": ["spotify:track:3"]])
        // There now, without reading the playlist again.
        #expect(await client.playlist(playlist("s2"), contains: "spotify:track:3") == true)
        // Two pages and one add.
        #expect(stub.requests.count == 3)
        // Too long to read through.
        #expect(await client.playlist(playlist("s9", total: 5000), contains: "spotify:track:1") == nil)
        // Not asked.
        #expect(stub.requests.count == 3)
    }

    /// The token never goes anywhere but Spotify's API, whatever a "next" link says.
    @Test func tokenStaysWithSpotify() async throws {
        // A page that points elsewhere.
        let stub = StubSpotify { _ in (200, #"{"next":"https://example.com/v1/next","items":[]}"#) }
        // The client.
        let client = Self.client(stub, try Self.store())
        // The playlist.
        let playlist = SpotifyPlaylist(
            id: "p1", name: "Mine", ownerID: "me", collaborative: false, snapshot: "s", total: 1)
        // No answer.
        #expect(await client.playlist(playlist, contains: "spotify:track:1") == nil)
        // Only Spotify was asked.
        #expect(stub.requests.map { $0.url?.host } == ["api.spotify.com"])
    }

    /// The playing item is read with its artists and length; nothing playing is nothing.
    @Test func currentItem() {
        // A song.
        let song = SpotifyClient.parseCurrentItem(
            Data(
                #"{"item":{"uri":"spotify:track:1","name":"Intro","duration_ms":61500,"artists":[{"name":"The xx"}]}}"#
                    .utf8))
        // All of it.
        #expect(song == SpotifyItem(uri: "spotify:track:1", name: "Intro", artists: ["The xx"], duration: 61.5))
        // An advert has no item.
        #expect(SpotifyClient.parseCurrentItem(Data(#"{"item":null}"#.utf8)) == nil)
        // An empty answer.
        #expect(SpotifyClient.parseCurrentItem(Data()) == nil)
    }

    /// A song is only taken for the island's when it surely is, so the wrong one is never saved.
    @Test func sameSong() {
        // Spotify's item.
        let item = SpotifyItem(uri: "u", name: "Intro (Live)", artists: ["The xx"], duration: 60)
        // Compares it with the island's song.
        func same(
            _ title: String, _ artist: String? = "The xx", _ duration: TimeInterval? = 60.4, loosely: Bool = false
        ) -> Bool {
            // As the feature does.
            SpotifyClient.isSameSong(item, title: title, artist: artist, duration: duration, loosely: loosely)
        }
        // The same, whatever the case.
        #expect(same("intro (live)"))
        // Several artists on the island.
        #expect(same("Intro (Live)", "The xx, Jamie xx"))
        // Artist and length unknown.
        #expect(same("Intro (Live)", "", nil))
        // The same name by someone else.
        #expect(!same("Intro (Live)", "M83"))
        // Shortened by the app for a crossfade.
        #expect(same("Intro (Live)", "The xx", 57))
        // Another length.
        #expect(!same("Intro (Live)", "The xx", 120))
        // Longer than Spotify's is another version.
        #expect(!same("Intro (Live)", "The xx", 65))
        // So is one much shorter.
        #expect(!same("Intro (Live)", "The xx", 40))
        // The studio version, at first.
        #expect(!same("Intro"))
        // Close enough on the last try, with the same length.
        #expect(same("Intro", loosely: true))
        // Not without a length to confirm it.
        #expect(!same("Intro", "The xx", nil, loosely: true))
    }
}

/// Tests for connecting in Settings (MUS-08), with the sign-in page and the servers replaced.
@MainActor
@Suite struct SpotifyAccountTests {
    /// Hands out tokens, and a user.
    static let servers = StubSpotify { request in
        // The user, or tokens.
        request.url?.path == "/v1/me"
            ? (200, #"{"id":"me","display_name":"Zoe"}"#)
            : (200, #"{"access_token":"a1","refresh_token":"r1","expires_in":3600}"#)
    }

    /// An account whose sign-in page answers with a query made from the sign-in's state.
    /// - Parameter answer: The page's answer.
    static func account(
        _ answer: @escaping @MainActor (_ state: String) -> Result<String, SpotifyAuthError>
    ) -> SpotifyAccount {
        // On the stub servers.
        let client = SpotifyClient(secrets: MemorySecretStore(), transport: servers.transport)
        // With the page replaced.
        return SpotifyAccount(client: client) { url in
            // The state BetterNotchOut sent.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            // Its value.
            let state = items?.first { $0.name == "state" }?.value ?? ""
            // As a callback.
            return answer(state).flatMap { query in
                // The URL, which always parses here.
                URL(string: "\(SpotifyAuth.redirectURI)?\(query)").map { .success($0) } ?? .failure(.windowFailed)
            }
        }
    }

    /// From nothing to connected and back.
    @Test func connecting() async {
        // A page that agrees.
        let account = Self.account { .success("code=c&state=\($0)") }
        // Nothing yet.
        #expect(await account.isConnected() == false)
        // An ID is needed.
        #expect(account.status == .needsClientID)
        // Connecting without one says so.
        await account.signIn()
        // In words.
        #expect(account.lastError != nil)
        // Pasted.
        await account.setClientID("app")
        // Ready, and the old error is gone.
        #expect(account.status == .signedOut && account.lastError == nil)
        // Connect.
        await account.signIn()
        // Connected, by name.
        #expect(account.status == .connected && account.userName == "Zoe" && account.lastError == nil)
        // Disconnect.
        await account.signOut()
        // The ID stays.
        #expect(account.status == .signedOut && account.clientID == "app" && account.userName == nil)
    }

    /// Closing the page is not an error; an answer for another sign-in is.
    @Test func notConnecting() async {
        // Closed.
        let closed = Self.account { _ in .failure(.cancelled) }
        // With an ID.
        await closed.setClientID("app")
        // Tried.
        await closed.signIn()
        // Quiet.
        #expect(closed.status == .signedOut && closed.lastError == nil)
        // Someone else's answer.
        let forged = Self.account { _ in .success("code=c&state=forged") }
        // With an ID.
        await forged.setClientID("app")
        // Tried.
        await forged.signIn()
        // Refused, in words.
        #expect(forged.status == .signedOut && forged.lastError != nil)
    }

    /// The sign-in window's answers: a URL, closed, or broken.
    @Test func windowAnswers() throws {
        // The callback.
        let url = try #require(URL(string: "betternotchout://spotify-callback?code=c"))
        // Passed on.
        #expect(SpotifySignInWindow.result(callback: url, error: nil) == .success(url))
        // Nothing at all.
        #expect(SpotifySignInWindow.result(callback: nil, error: nil) == .failure(.windowFailed))
    }
}

/// Tests for what the player tab shows for Spotify (MUS-08).
@MainActor
@Suite struct SpotifyModelTests {
    /// A playlist's row.
    /// - Parameter id: The playlist.
    static func row(_ id: String) -> SpotifyPlaylistRow {
        // Still being checked.
        SpotifyPlaylistRow(
            playlist: SpotifyPlaylist(
                id: id, name: id, ownerID: "me", collaborative: false, snapshot: "s", total: 1))
    }

    /// A song playing in an app.
    /// - Parameters:
    ///   - duration: Its length.
    ///   - bundleID: The app.
    static func song(_ duration: TimeInterval, in bundleID: String = NowPlayingModel.spotifyBundleID) -> NowPlayingState
    {
        // Just started.
        NowPlayingState(
            isPlaying: true, bundleID: bundleID,
            info: NowPlayingInfo(
                title: "Song", artist: "Band", album: "Album", duration: duration, elapsed: 0, timestamp: Date(),
                playbackRate: 1))
    }

    /// With crossfade on, Spotify reports a song's full length and a shorter one moments later.
    /// That's one song: its buttons stay, and lookups keep using the full length.
    @Test func crossfade() {
        // The model.
        let model = NowPlayingModel()
        // The full length.
        #expect(model.apply(Self.song(219.305), ignored: false, spokenWordSkips: true) == .newItem)
        // Its buttons.
        model.noteSpotify(SpotifyTrackState(uri: "u1", isSaved: true))
        // Three seconds shorter: nothing new.
        #expect(model.apply(Self.song(216.269), ignored: false, spokenWordSkips: true) == .none)
        // The buttons stay.
        #expect(model.spotify?.isSaved == true)
        // The progress bar follows the shorter one.
        #expect(model.info?.duration == 216.269)
        // Lookups use the full one.
        #expect(model.fullDuration == 219.305 && model.lyricsQuery?.duration == 219)
        // A very different length is another song.
        #expect(model.apply(Self.song(120), ignored: false, spokenWordSkips: true) == .newItem)
        // Other apps don't do this: there it is another item.
        let other = NowPlayingModel()
        // In Music.
        other.apply(Self.song(219.305, in: "com.apple.Music"), ignored: false, spokenWordSkips: true)
        // Three seconds shorter.
        #expect(
            other.apply(Self.song(216.269, in: "com.apple.Music"), ignored: false, spokenWordSkips: true) == .newItem)
    }

    /// A song that was paused when it was looked up is looked up again once it plays.
    @Test func lookupAfterPause() {
        // The model.
        let model = NowPlayingModel()
        // Paused in Spotify.
        var state = Self.song(200)
        // Not playing.
        state.isPlaying = false
        // Shown.
        model.apply(state, ignored: false, spokenWordSkips: true)
        // Nothing to ask while paused.
        #expect(!model.needsSpotifyLookup)
        // Play.
        state.isPlaying = true
        // A playback change, not a new song.
        #expect(model.apply(state, ignored: false, spokenWordSkips: true) == .playback)
        // Asked now.
        #expect(model.needsSpotifyLookup)
        // Answered.
        model.noteSpotify(SpotifyTrackState(uri: "u1", isSaved: false))
        // Not again.
        #expect(!model.needsSpotifyLookup)
    }

    /// Another song forgets the last one's details; another answer for the same song doesn't.
    @Test func newSong() {
        // The model.
        let model = NowPlayingModel()
        // A song with its playlists.
        model.noteSpotify(SpotifyTrackState(uri: "u1", isSaved: false))
        // Two playlists.
        model.noteSpotifyPlaylists([Self.row("p1"), Self.row("p2")])
        // Saved now.
        model.noteSpotify(SpotifyTrackState(uri: "u1", isSaved: true))
        // The list stays.
        #expect(model.spotifyPlaylists?.count == 2)
        // Another song.
        model.noteSpotify(SpotifyTrackState(uri: "u2", isSaved: nil))
        // The list goes.
        #expect(model.spotifyPlaylists == nil)
        // Nothing plays.
        model.clear()
        // Nothing left.
        #expect(model.spotify == nil)
    }

    /// A song can be added once its playlist was checked, and never twice.
    @Test func adding() {
        // The model.
        let model = NowPlayingModel()
        // A list.
        model.noteSpotifyPlaylists([Self.row("p1")])
        // Not while checking.
        #expect(model.spotifyPlaylists?[0].canAdd == false)
        // Checked: not there.
        model.updateSpotifyPlaylist("p1") {
            // Done.
            $0.isChecking = false
            // Not there.
            $0.contains = false
        }
        // Can be added.
        #expect(model.spotifyPlaylists?[0].canAdd == true)
        // Added.
        model.updateSpotifyPlaylist("p1") { $0.contains = true }
        // Not again.
        #expect(model.spotifyPlaylists?[0].canAdd == false)
        // A playlist that's gone changes nothing.
        model.updateSpotifyPlaylist("p9") { $0.contains = false }
        // Still one.
        #expect(model.spotifyPlaylists?.count == 1)
    }
}
