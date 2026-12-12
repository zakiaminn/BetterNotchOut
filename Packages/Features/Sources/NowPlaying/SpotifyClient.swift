// Foundation provides URLRequest and JSONSerialization.
import Foundation
// NotchKit provides the secret store.
import NotchKit

/// A song or episode on Spotify.
struct SpotifyItem: Equatable, Sendable {
    /// Its URI, such as spotify:track:…
    let uri: String
    /// Its name.
    let name: String
    /// Its artists' names; empty for episodes.
    var artists: [String] = []
    /// Its length in seconds, when known.
    var duration: TimeInterval?
}

/// The signed-in Spotify user.
struct SpotifyUser: Equatable, Sendable {
    /// Their user ID.
    let id: String
    /// Their display name, when set.
    let name: String?
}

/// One of the user's playlists.
struct SpotifyPlaylist: Equatable, Identifiable, Sendable {
    /// The playlist ID.
    let id: String
    /// Its name.
    let name: String
    /// Its owner's user ID.
    let ownerID: String
    /// Whether others may edit it.
    let collaborative: Bool
    /// Changes whenever the playlist does.
    let snapshot: String
    /// How many items it holds.
    let total: Int
}

/// Sends one request and returns its answer; URLSession in the app, a stub in tests.
typealias SpotifyTransport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

/// Talks to the Spotify Web API for the signed-in user (MUS-08): which song is playing, saving
/// it to the library and adding it to playlists. Keeps the client ID and tokens in the Keychain,
/// refreshes the access token when it runs out, and forgets the tokens when Spotify revokes them.
actor SpotifyClient {
    /// Where the pasted client ID is kept.
    static let clientIDAccount = "nowPlaying.spotify.clientID"
    /// Where the tokens are kept (JSON).
    static let tokensAccount = "nowPlaying.spotify.tokens"
    /// The Web API's root.
    static let apiRoot = "https://api.spotify.com/v1/"
    /// Playlists longer than this aren't read through for checkmarks.
    static let maxCheckedItems = 2000
    /// One session for every request: nothing cached on disk, no cookies kept.
    private static let session = URLSession(configuration: .ephemeral)

    /// Where the client ID and tokens live.
    private let secrets: any SecretStore
    /// Sends requests.
    private let transport: SpotifyTransport
    /// The clock.
    private let now: @Sendable () -> Date
    /// The tokens, once read from the store.
    private var tokens: SpotifyTokens?
    /// Whether the store has been read.
    private var loadedTokens = false
    /// A refresh in flight, shared by everyone who needs a new token meanwhile, because a used
    /// refresh token can stop working.
    private var refreshing: Task<SpotifyTokens?, Never>?
    /// The signed-in user, once asked.
    private var user: SpotifyUser?
    /// What each playlist held at a snapshot, so unchanged playlists aren't read again.
    private var contents: [String: (snapshot: String, uris: Set<String>)] = [:]
    /// Told when Spotify revokes the tokens.
    private var onDisconnect: (@Sendable () -> Void)?

    /// Creates a client.
    /// - Parameters:
    ///   - secrets: Where the client ID and tokens live.
    ///   - transport: Sends requests.
    ///   - now: The clock.
    init(
        secrets: any SecretStore = KeychainStore(),
        transport: @escaping SpotifyTransport = { try await SpotifyClient.session.data(for: $0) },
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        // Store the secret store.
        self.secrets = secrets
        // Store the transport.
        self.transport = transport
        // Store the clock.
        self.now = now
    }

    /// Sets what to call when Spotify revokes the tokens.
    /// - Parameter handler: Called on this actor.
    func setDisconnectHandler(_ handler: @escaping @Sendable () -> Void) {
        // Keep it.
        onDisconnect = handler
    }

    // MARK: Client ID and tokens

    /// The client ID the user pasted, if any.
    func pastedClientID() -> String? {
        // From the store, when not empty.
        secrets.secret(for: Self.clientIDAccount).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// The client ID in use: the pasted one, else the one shipped with the app.
    func clientID() -> String? {
        // Pasted first.
        pastedClientID() ?? SpotifyAuth.bundledClientID
    }

    /// Keeps a pasted client ID; a different one signs out, since tokens belong to one app.
    /// - Parameter text: The pasted text, or nil to forget it.
    func setClientID(_ text: String?) {
        // Trimmed, nil when empty.
        let clientID = text?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        // Unchanged: nothing to do.
        guard clientID != pastedClientID() else { return }
        // Keep it.
        secrets.setSecret(clientID, for: Self.clientIDAccount)
        // Sign out.
        disconnect()
    }

    /// Whether there are tokens.
    func isConnected() -> Bool {
        // Read them.
        loadTokens() != nil
    }

    /// Forgets the tokens and everything read with them.
    func disconnect() {
        // Out of the store.
        store(nil)
        // No refresh to wait for.
        refreshing = nil
        // No user.
        user = nil
        // No playlist contents.
        contents = [:]
    }

    /// The tokens, read from the store the first time.
    private func loadTokens() -> SpotifyTokens? {
        // Read once.
        if !loadedTokens {
            // Now read.
            loadedTokens = true
            // Decoded from JSON.
            tokens = secrets.secret(for: Self.tokensAccount).flatMap {
                // The tokens, or nothing if they don't decode.
                try? JSONDecoder().decode(SpotifyTokens.self, from: Data($0.utf8))
            }
        }
        // The tokens.
        return tokens
    }

    /// Keeps tokens, or forgets them.
    /// - Parameter new: The tokens, or nil.
    private func store(_ new: SpotifyTokens?) {
        // In memory.
        tokens = new
        // Known.
        loadedTokens = true
        // As JSON in the store.
        let json = new.flatMap { try? JSONEncoder().encode($0) }.flatMap { String(data: $0, encoding: .utf8) }
        // Saved, or removed.
        secrets.setSecret(json, for: Self.tokensAccount)
    }

    // MARK: Signing in

    /// Trades the sign-in's code for tokens and keeps them.
    /// - Parameters:
    ///   - code: The authorization code.
    ///   - verifier: The PKCE verifier.
    func signIn(code: String, verifier: String) async -> Result<Void, SpotifyAuthError> {
        // The app to sign in to.
        guard let clientID = clientID() else { return .failure(.noClientID) }
        // The exchange.
        let request = SpotifyAuth.tokenRequest(clientID: clientID, code: code, verifier: verifier)
        // Send it.
        guard let request, let (data, status) = await perform(request) else {
            return .failure(.tokenExchange("no answer"))
        }
        // The tokens.
        guard status == 200, let new = SpotifyAuth.parseTokens(data, previousRefresh: nil, now: now()) else {
            // Say what Spotify answered.
            return .failure(.tokenExchange(SpotifyAuth.tokenError(data) ?? "HTTP \(status)"))
        }
        // Start fresh.
        disconnect()
        // Keep them.
        store(new)
        // Connected.
        return .success(())
    }

    /// A usable access token, refreshed first when it ran out or was refused.
    /// - Parameter rejected: A token the API just refused, if any.
    private func accessToken(rejecting rejected: String? = nil) async -> String? {
        // Not signed in.
        guard let current = loadTokens() else { return nil }
        // Still good, and not the refused one.
        if current.access != rejected && !current.needsRefresh(now: now()) { return current.access }
        // Refreshed.
        return await refreshed(from: current)?.access
    }

    /// New tokens, sharing a refresh already in flight.
    /// - Parameter current: The tokens to refresh.
    private func refreshed(from current: SpotifyTokens) async -> SpotifyTokens? {
        // Someone's already refreshing: wait for theirs.
        if let refreshing { return await refreshing.value }
        // Start one.
        let task = Task { await self.refresh(current) }
        // Share it.
        refreshing = task
        // Wait.
        let result = await task.value
        // Finished, unless a sign-out started another meanwhile.
        if refreshing == task { refreshing = nil }
        // The tokens.
        return result
    }

    /// Asks Spotify for a new access token.
    /// - Parameter current: The tokens in use.
    private func refresh(_ current: SpotifyTokens) async -> SpotifyTokens? {
        // The app.
        guard let clientID = clientID() else { return nil }
        // The request.
        let request = SpotifyAuth.refreshRequest(clientID: clientID, refreshToken: current.refresh)
        // No answer (offline): keep the tokens and try again later.
        guard let request, let (data, status) = await perform(request) else { return nil }
        // New tokens.
        if status == 200, let new = SpotifyAuth.parseTokens(data, previousRefresh: current.refresh, now: now()) {
            // Signed out meanwhile: don't bring them back.
            guard tokens == current else { return tokens }
            // Keep them.
            store(new)
            // Done.
            return new
        }
        // Revoked, expired or replaced: sign out, unless the user signed in again meanwhile.
        if SpotifyAuth.tokenError(data) == "invalid_grant", tokens == current {
            // Forget them.
            disconnect()
            // Say so.
            onDisconnect?()
        }
        // No token this time.
        return nil
    }

    // MARK: Requests

    /// Sends one request.
    /// - Parameter request: The request.
    /// - Returns: The body and status, or nil when nothing came back.
    private func perform(_ request: URLRequest) async -> (Data, Int)? {
        // Send it.
        guard let (data, response) = try? await transport(request) else { return nil }
        // Its status.
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Sends an API request with a fresh token, once more with a new token if it was refused.
    /// - Parameter make: Builds the request for a token.
    private func send(_ make: (String) -> URLRequest?) async -> (data: Data, status: Int)? {
        // A token and the request.
        guard let token = await accessToken(), let request = make(token) else { return nil }
        // Sent.
        guard let answer = await perform(request) else { return nil }
        // Accepted.
        guard answer.1 == 401 else { return answer }
        // Refused: a new token, and once more.
        guard let fresh = await accessToken(rejecting: token), let retry = make(fresh) else { return nil }
        // The second answer.
        return await perform(retry)
    }

    /// An API request.
    /// - Parameters:
    ///   - url: The endpoint.
    ///   - method: The HTTP method.
    ///   - token: The access token.
    ///   - json: A JSON body, if any.
    static func request(url: URL, method: String = "GET", token: String, json: [String: Any]? = nil) -> URLRequest? {
        // Only Spotify's API ever gets the token.
        guard url.scheme == "https", url.host == "api.spotify.com" else { return nil }
        // The request.
        var request = URLRequest(url: url)
        // Its method.
        request.httpMethod = method
        // The token.
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // A JSON body.
        if let json {
            // Encoded.
            request.httpBody = try? JSONSerialization.data(withJSONObject: json)
            // Labeled.
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // Don't wait forever.
        request.timeoutInterval = 15
        // Done.
        return request
    }

    /// An endpoint under the API's root.
    /// - Parameters:
    ///   - path: The path after /v1/.
    ///   - query: Its parameters.
    static func url(_ path: String, _ query: [String: String] = [:]) -> URL? {
        // The address.
        var components = URLComponents(string: apiRoot + path)
        // Parameters in a fixed order.
        if !query.isEmpty {
            // Sorted by name.
            components?.queryItems = query.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
        }
        // The URL.
        return components?.url
    }

    // MARK: The API

    /// What's playing in the user's Spotify, or nil when nothing is or the API didn't answer.
    func currentItem() async -> SpotifyItem? {
        // Songs and episodes.
        let url = Self.url("me/player/currently-playing", ["additional_types": "track,episode"])
        // Ask.
        guard let url, let answer = await send({ Self.request(url: url, token: $0) }), answer.status == 200 else {
            // Nothing playing (204) or no answer.
            return nil
        }
        // Read it.
        return Self.parseCurrentItem(answer.data)
    }

    /// Whether an item is saved in the user's library.
    /// - Parameter uri: The item.
    func isSaved(_ uri: String) async -> Bool? {
        // The check.
        guard let url = Self.url("me/library/contains", ["uris": uri]),
            // Asked.
            let answer = await send({ Self.request(url: url, token: $0) }), answer.status == 200
        else { return nil }
        // The one answer.
        return Self.parseBools(answer.data)?.first
    }

    /// Saves an item to the library, or removes it.
    /// - Parameters:
    ///   - saved: Whether it should be saved.
    ///   - uri: The item.
    /// - Returns: Whether Spotify took it.
    func setSaved(_ saved: Bool, uri: String) async -> Bool {
        // The library endpoint.
        guard let url = Self.url("me/library", ["uris": uri]) else { return false }
        // PUT saves, DELETE removes.
        let answer = await send { Self.request(url: url, method: saved ? "PUT" : "DELETE", token: $0) }
        // Any success.
        return answer.map { (200..<300).contains($0.status) } ?? false
    }

    /// The signed-in user, asked once.
    func me() async -> SpotifyUser? {
        // Known.
        if let user { return user }
        // Ask.
        guard let url = Self.url("me"), let answer = await send({ Self.request(url: url, token: $0) }),
            // Answered.
            answer.status == 200
        else { return nil }
        // Keep it.
        user = Self.parseUser(answer.data)
        // Hand it over.
        return user
    }

    /// The playlists the user can add to: their own and collaborative ones.
    func editablePlaylists() async -> [SpotifyPlaylist]? {
        // Who the user is.
        guard let me = await me() else { return nil }
        // Every page.
        var playlists: [SpotifyPlaylist] = []
        // Fifty at a time, up to a thousand.
        for offset in stride(from: 0, to: 1000, by: 50) {
            // This page.
            guard let url = Self.url("me/playlists", ["limit": "50", "offset": String(offset)]),
                // Asked.
                let answer = await send({ Self.request(url: url, token: $0) }), answer.status == 200,
                // Read.
                let page = Self.parsePlaylists(answer.data)
            else { return playlists.isEmpty ? nil : playlists }
            // Kept.
            playlists += page.playlists
            // Last page.
            if !page.hasMore { break }
        }
        // Only the ones the user may change.
        return playlists.filter { $0.ownerID == me.id || $0.collaborative }
    }

    /// Whether a playlist holds an item, read through once per playlist version.
    /// - Parameters:
    ///   - playlist: The playlist.
    ///   - uri: The item.
    /// - Returns: The answer, or nil when it's too long to check or didn't answer.
    func playlist(_ playlist: SpotifyPlaylist, contains uri: String) async -> Bool? {
        // Read before at this version.
        if let known = contents[playlist.id], known.snapshot == playlist.snapshot { return known.uris.contains(uri) }
        // Too long to read through.
        guard playlist.total <= Self.maxCheckedItems else { return nil }
        // The first page: only each item's URI.
        var next = Self.url(
            "playlists/\(playlist.id)/items",
            ["limit": "100", "additional_types": "track,episode", "fields": "next,items(item(uri),track(uri))"])
        // Everything it holds.
        var uris: Set<String> = []
        // Page by page.
        while let url = next {
            // Asked.
            guard let answer = await send({ Self.request(url: url, token: $0) }), answer.status == 200,
                // Read.
                let page = Self.parsePlaylistItems(answer.data)
            else { return nil }
            // Kept.
            uris.formUnion(page.uris)
            // The next page, if any.
            next = page.next
        }
        // Remembered for this version.
        contents[playlist.id] = (playlist.snapshot, uris)
        // The answer.
        return uris.contains(uri)
    }

    /// Adds an item to the end of a playlist.
    /// - Parameters:
    ///   - uri: The item.
    ///   - playlist: The playlist.
    /// - Returns: Whether Spotify took it.
    func add(_ uri: String, to playlist: SpotifyPlaylist) async -> Bool {
        // The playlist's items.
        guard let url = Self.url("playlists/\(playlist.id)/items") else { return false }
        // Posted.
        guard let answer = await send({ Self.request(url: url, method: "POST", token: $0, json: ["uris": [uri]]) }),
            // Taken.
            (200..<300).contains(answer.status)
        else { return false }
        // The new version, so the next check doesn't read it again.
        if let snapshot = Self.parseSnapshot(answer.data), var known = contents[playlist.id] {
            // It holds the item now.
            known.uris.insert(uri)
            // At the new version.
            contents[playlist.id] = (snapshot, known.uris)
        }
        // Done.
        return true
    }

    // MARK: Reading answers

    /// The playing item from currently-playing.
    /// - Parameter data: The JSON answer.
    static func parseCurrentItem(_ data: Data) -> SpotifyItem? {
        // The object's item.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            // The song or episode.
            let item = object["item"] as? [String: Any],
            // Its URI.
            let uri = item["uri"] as? String, !uri.isEmpty
        else { return nil }
        // Its artists' names.
        let artists = (item["artists"] as? [[String: Any]])?.compactMap { $0["name"] as? String } ?? []
        // Its length, in seconds.
        let duration = (item["duration_ms"] as? NSNumber).map { $0.doubleValue / 1000 }
        // With its name.
        return SpotifyItem(uri: uri, name: item["name"] as? String ?? "", artists: artists, duration: duration)
    }

    /// An array of true and false.
    /// - Parameter data: The JSON answer.
    static func parseBools(_ data: Data) -> [Bool]? {
        // The array.
        (try? JSONSerialization.jsonObject(with: data)) as? [Bool]
    }

    /// The user from /me.
    /// - Parameter data: The JSON answer.
    static func parseUser(_ data: Data) -> SpotifyUser? {
        // The object and its ID.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            // The ID.
            let id = object["id"] as? String
        else { return nil }
        // With the display name.
        return SpotifyUser(id: id, name: (object["display_name"] as? String)?.nilIfEmpty)
    }

    /// One page of the user's playlists.
    /// - Parameter data: The JSON answer.
    static func parsePlaylists(_ data: Data) -> (playlists: [SpotifyPlaylist], hasMore: Bool)? {
        // The page.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            // Its entries.
            let items = object["items"] as? [Any]
        else { return nil }
        // Each playlist; Spotify sometimes sends null entries.
        let playlists = items.compactMap { entry -> SpotifyPlaylist? in
            // A playlist.
            guard let playlist = entry as? [String: Any],
                // Its ID.
                let id = playlist["id"] as? String,
                // Its owner.
                let owner = (playlist["owner"] as? [String: Any])?["id"] as? String
            else { return nil }
            // Its item count, under "items" now and "tracks" before.
            let counts = (playlist["items"] as? [String: Any]) ?? (playlist["tracks"] as? [String: Any])
            // The playlist.
            return SpotifyPlaylist(
                id: id, name: playlist["name"] as? String ?? "", ownerID: owner,
                collaborative: playlist["collaborative"] as? Bool ?? false,
                snapshot: playlist["snapshot_id"] as? String ?? "",
                total: (counts?["total"] as? NSNumber)?.intValue ?? 0)
        }
        // More when "next" is a link.
        return (playlists, object["next"] is String)
    }

    /// One page of a playlist's item URIs.
    /// - Parameter data: The JSON answer.
    static func parsePlaylistItems(_ data: Data) -> (uris: [String], next: URL?)? {
        // The page.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            // Its entries.
            let items = object["items"] as? [Any]
        else { return nil }
        // Each entry's URI, under "item" now and "track" before.
        let uris = items.compactMap { entry -> String? in
            // The entry.
            let entry = entry as? [String: Any]
            // Its item.
            let item = (entry?["item"] as? [String: Any]) ?? (entry?["track"] as? [String: Any])
            // Its URI.
            return item?["uri"] as? String
        }
        // The next page's address.
        return (uris, (object["next"] as? String).flatMap(URL.init(string:)))
    }

    /// The playlist's new version after a change.
    /// - Parameter data: The JSON answer.
    static func parseSnapshot(_ data: Data) -> String? {
        // The snapshot_id field.
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["snapshot_id"] as? String
    }

    /// Whether Spotify's playing item is the song the island shows. The API can lag a moment
    /// behind the app, and the wrong song must never be saved, so names match exactly at first;
    /// a looser match also needs the same length.
    /// - Parameters:
    ///   - item: Spotify's item.
    ///   - title: The island's title.
    ///   - artist: The island's artist, when known.
    ///   - duration: The island's length in seconds, when known.
    ///   - loosely: Whether "(Remastered)" and the like may differ.
    static func isSameSong(
        _ item: SpotifyItem, title: String, artist: String?, duration: TimeInterval?, loosely: Bool
    ) -> Bool {
        // Lengths, when both are known: the app's may be shorter by the crossfade, never much longer.
        let sameLength = item.duration.flatMap { length in
            // How much shorter the island's is.
            duration.map { (-2...NowPlayingModel.spotifyTrim).contains(length - $0) }
        }
        // Different lengths: another song or version.
        if sameLength == false { return false }
        // An artist in common, when both sides name one.
        if let artist = artist?.lowercased().nilIfEmpty, !item.artists.isEmpty {
            // One of Spotify's artists is in the island's line.
            guard item.artists.contains(where: { artist.contains($0.lowercased()) }) else { return false }
        }
        // The same name.
        if item.name.caseInsensitiveCompare(title) == .orderedSame { return true }
        // Not the same, and that isn't enough yet.
        guard loosely, sameLength == true else { return false }
        // Compared without bracketed or dashed extras.
        let name = LyricsClient.comparable(item.name)
        // The same, and something left to compare.
        return !name.isEmpty && name == LyricsClient.comparable(title)
    }
}

extension String {
    /// Nil when empty.
    fileprivate var nilIfEmpty: String? {
        // Empty is nothing.
        isEmpty ? nil : self
    }
}
