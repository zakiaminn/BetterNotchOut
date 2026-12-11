// Foundation provides URLSession and JSONSerialization.
import Foundation
// NotchKit provides the secret store.
import NotchKit

/// A song's rating in the YouTube Music desktop app.
enum YouTubeMusicLike: String, Sendable {
    /// Thumbs up.
    case like = "LIKE"
    /// Thumbs down.
    case dislike = "DISLIKE"
    /// Neither.
    case indifferent = "INDIFFERENT"
}

/// Talks to the YouTube Music desktop app's API server plugin on this Mac, for seeking and
/// thumbs-up (MUS-09). The plugin is off until the user turns it on in that app; the first
/// request asks the app to authorize BetterNotchOut, which shows a dialog there, and the token
/// it returns is kept in the Keychain.
actor YouTubeMusicClient {
    /// The desktop app's bundle ID.
    static let bundleID = "com.github.th-ch.youtube-music"
    /// The plugin's default port.
    static let defaultPort = 26538
    /// The name BetterNotchOut asks to be authorized as.
    static let clientID = "BetterNotchOut"
    /// Where the token is kept.
    static let secretAccount = "nowPlaying.youTubeMusic.token"

    /// The plugin's port.
    let port: Int
    /// Where the token lives.
    private let secrets: any SecretStore
    /// Only local requests, nothing stored on disk.
    private let session = URLSession(configuration: .ephemeral)

    /// Creates a client.
    /// - Parameters:
    ///   - port: The plugin's port.
    ///   - secrets: Where the token is kept.
    init(port: Int = defaultPort, secrets: any SecretStore = KeychainStore()) {
        // Store the port.
        self.port = port
        // Store the secret store.
        self.secrets = secrets
    }

    /// Thumbs-up (or takes it back).
    /// - Returns: Whether the app took it.
    @discardableResult
    func like() async -> Bool {
        // The like endpoint.
        await send(path: "like", method: "POST", body: nil) != nil
    }

    /// Jumps to a position.
    /// - Parameter seconds: The position.
    /// - Returns: Whether the app took it.
    @discardableResult
    func seek(to seconds: TimeInterval) async -> Bool {
        // The body: {"seconds": n}.
        let body = try? JSONSerialization.data(withJSONObject: ["seconds": max(0, seconds)])
        // The seek endpoint.
        return await send(path: "seek-to", method: "POST", body: body) != nil
    }

    /// The current song's rating, or nil when the app didn't answer.
    func likeState() async -> YouTubeMusicLike? {
        // Ask.
        guard let data = await send(path: "like-state", method: "GET", body: nil) else { return nil }
        // Read it.
        return Self.parseLikeState(data)
    }

    /// Sends one API request, authorizing first when there's no token, and once more when the
    /// token was refused.
    /// - Parameters:
    ///   - path: The endpoint after /api/v1/.
    ///   - method: GET or POST.
    ///   - body: A JSON body, if any.
    /// - Returns: The response body, or nil when the request failed.
    private func send(path: String, method: String, body: Data?) async -> Data? {
        // Two tries: with the saved token, then with a fresh one.
        for attempt in 0..<2 {
            // The token, asking for one when there's none.
            guard let token = await currentToken(forceNew: attempt > 0) else { return nil }
            // The request.
            guard let request = Self.request(port: port, path: path, method: method, token: token, body: body) else {
                return nil
            }
            // Send it.
            guard let (data, response) = try? await session.data(for: request),
                let status = (response as? HTTPURLResponse)?.statusCode
            else { return nil }
            // Refused: forget the token and try once more.
            if status == 401 || status == 403 {
                // Forget it.
                secrets.setSecret(nil, for: Self.secretAccount)
                // Next attempt.
                continue
            }
            // Success, or a plain failure.
            return (200..<300).contains(status) ? data : nil
        }
        // Refused twice.
        return nil
    }

    /// The saved token, or a new one from the app.
    /// - Parameter forceNew: Ask for a new one even when one is saved.
    private func currentToken(forceNew: Bool) async -> String? {
        // The saved one.
        if !forceNew, let saved = secrets.secret(for: Self.secretAccount) { return saved }
        // Ask the app; it shows the user a dialog and answers when they choose.
        guard let request = Self.authRequest(port: port),
            let (data, response) = try? await session.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200, let token = Self.parseToken(data)
        else { return nil }
        // Keep it.
        secrets.setSecret(token, for: Self.secretAccount)
        // Use it.
        return token
    }

    /// The plugin's base address.
    /// - Parameter port: Its port.
    static func baseURL(port: Int) -> URL? {
        // Loopback only.
        URL(string: "http://127.0.0.1:\(port)")
    }

    /// The request that asks the app to authorize BetterNotchOut.
    /// - Parameter port: The plugin's port.
    static func authRequest(port: Int) -> URLRequest? {
        // /auth/BetterNotchOut.
        guard let url = baseURL(port: port)?.appendingPathComponent("auth").appendingPathComponent(clientID) else {
            return nil
        }
        // Long enough for the user to answer the app's dialog.
        var request = URLRequest(url: url, timeoutInterval: 60)
        // A POST.
        request.httpMethod = "POST"
        // Done.
        return request
    }

    /// An API request.
    /// - Parameters:
    ///   - port: The plugin's port.
    ///   - path: The endpoint after /api/v1/.
    ///   - method: The HTTP method.
    ///   - token: The access token.
    ///   - body: A JSON body, if any.
    static func request(port: Int, path: String, method: String, token: String, body: Data?) -> URLRequest? {
        // /api/v1/<path>.
        guard let url = baseURL(port: port)?.appendingPathComponent("api/v1").appendingPathComponent(path) else {
            return nil
        }
        // Local calls answer quickly.
        var request = URLRequest(url: url, timeoutInterval: 5)
        // The method.
        request.httpMethod = method
        // The token.
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // The body, as JSON.
        if let body {
            // Attach it.
            request.httpBody = body
            // Say it's JSON.
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        // Done.
        return request
    }

    /// Reads the token from the authorization answer: {"accessToken": "..."}.
    /// - Parameter data: The answer.
    static func parseToken(_ data: Data) -> String? {
        // The object.
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        // Its token, when not empty.
        return (object?["accessToken"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Reads the rating: {"state": "LIKE" | "DISLIKE" | "INDIFFERENT" | null}.
    /// - Parameter data: The answer.
    static func parseLikeState(_ data: Data) -> YouTubeMusicLike? {
        // The object, or nothing for an answer that isn't one.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        // Its state; null means none.
        return (object["state"] as? String).flatMap(YouTubeMusicLike.init(rawValue:)) ?? .indifferent
    }
}
