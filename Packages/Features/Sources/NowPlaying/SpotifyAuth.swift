// CryptoKit provides SHA-256 for the PKCE challenge.
import CryptoKit
// Foundation provides URL, URLRequest and JSONSerialization.
import Foundation

/// Why connecting to Spotify failed.
enum SpotifyAuthError: Error, Equatable, Sendable {
    /// No client ID was pasted.
    case noClientID
    /// The user closed the sign-in window.
    case cancelled
    /// The sign-in window couldn't open, or closed with an error.
    case windowFailed
    /// Spotify sent the user back with an error (for example "access_denied").
    case refused(String)
    /// The answer didn't belong to the sign-in BetterNotchOut started.
    case stateMismatch
    /// Spotify didn't hand over tokens; the text says what it answered.
    case tokenExchange(String)
}

/// The tokens Spotify hands out after sign-in.
struct SpotifyTokens: Codable, Equatable, Sendable {
    /// Sent with every API request; lives about an hour.
    var access: String
    /// Trades for a new access token; Spotify may replace it on each refresh.
    var refresh: String
    /// When the access token stops working.
    var expires: Date

    /// Whether the access token should be refreshed before use.
    /// - Parameter now: The current time.
    func needsRefresh(now: Date) -> Bool {
        // A minute early, so a request doesn't race the expiry.
        expires.timeIntervalSince(now) < 60
    }
}

/// Signing in to Spotify with the Authorization Code with PKCE flow (MUS-08): each user pastes
/// the client ID of a Spotify app they registered themselves, so there's no client secret.
enum SpotifyAuth {
    /// The scheme Spotify sends the user back to; the sign-in window catches it.
    static let callbackScheme = "betternotchout"
    /// The redirect URI users add to their Spotify app.
    static let redirectURI = "\(callbackScheme)://spotify-callback"
    /// A client ID shipped with the app, for users who don't register their own. None for now;
    /// a pasted ID always wins over it.
    static let bundledClientID: String? = nil
    /// What BetterNotchOut asks for: the playing song, the library and the user's playlists.
    static let scopes = [
        // The song that's playing, to know its Spotify URI.
        "user-read-currently-playing",
        // Whether it's saved.
        "user-library-read",
        // Saving and unsaving it.
        "user-library-modify",
        // The user's playlists, private ones too.
        "playlist-read-private",
        // Playlists others share for editing.
        "playlist-read-collaborative",
        // Adding to public playlists.
        "playlist-modify-public",
        // Adding to private playlists.
        "playlist-modify-private",
    ]
    /// Where the user signs in.
    static let authorizeEndpoint = "https://accounts.spotify.com/authorize"
    /// Where codes and refresh tokens become access tokens.
    static let tokenEndpoint = "https://accounts.spotify.com/api/token"

    /// Whether text looks like a Spotify client ID: 32 letters and digits.
    /// - Parameter text: The pasted text.
    static func isValidClientID(_ text: String) -> Bool {
        // Exactly 32 ASCII letters and digits.
        text.count == 32 && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// A new PKCE code verifier: 64 random bytes, base64url encoded (86 characters).
    static func makeVerifier() -> String {
        // The random bytes.
        var generator = SystemRandomNumberGenerator()
        // 64 of them.
        let bytes = (0..<64).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        // Encoded.
        return base64URL(Data(bytes))
    }

    /// A random value that ties Spotify's answer to the sign-in that asked.
    static func makeState() -> String {
        // 16 random bytes, encoded.
        var generator = SystemRandomNumberGenerator()
        // The bytes.
        let bytes = (0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        // Encoded.
        return base64URL(Data(bytes))
    }

    /// The PKCE challenge for a verifier: base64url of its SHA-256, without padding.
    /// - Parameter verifier: The code verifier.
    static func challenge(for verifier: String) -> String {
        // Hash the verifier's bytes.
        let digest = SHA256.hash(data: Data(verifier.utf8))
        // Encode the hash.
        return base64URL(Data(digest))
    }

    /// Base64url without padding (RFC 4648 §5).
    /// - Parameter data: The bytes.
    static func base64URL(_ data: Data) -> String {
        // Standard base64, then the URL-safe alphabet, without "=".
        data.base64EncodedString()
            // 62nd character.
            .replacingOccurrences(of: "+", with: "-")
            // 63rd character.
            .replacingOccurrences(of: "/", with: "_")
            // No padding.
            .replacingOccurrences(of: "=", with: "")
    }

    /// The page the user signs in on.
    /// - Parameters:
    ///   - clientID: The user's Spotify app.
    ///   - challenge: The PKCE challenge.
    ///   - state: The value Spotify sends back.
    static func authorizeURL(clientID: String, challenge: String, state: String) -> URL? {
        // The endpoint.
        var components = URLComponents(string: authorizeEndpoint)
        // Its parameters.
        components?.queryItems = [
            // The user's app.
            URLQueryItem(name: "client_id", value: clientID),
            // A code comes back.
            URLQueryItem(name: "response_type", value: "code"),
            // To the app's scheme.
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            // Tied to this sign-in.
            URLQueryItem(name: "state", value: state),
            // What's asked for.
            URLQueryItem(name: "scope", value: scopes.joined(separator: " ")),
            // SHA-256 challenge.
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            // The challenge.
            URLQueryItem(name: "code_challenge", value: challenge),
        ]
        // The URL.
        return components?.url
    }

    /// The authorization code in Spotify's answer.
    /// - Parameters:
    ///   - callback: The URL Spotify sent the user back to.
    ///   - state: The state the sign-in started with.
    static func code(from callback: URL, state: String) -> Result<String, SpotifyAuthError> {
        // Its query.
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        // Looks up one parameter.
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // Not ours: refuse it.
        guard value("state") == state else { return .failure(.stateMismatch) }
        // The user pressed Cancel on Spotify's page.
        if value("error") == "access_denied" { return .failure(.cancelled) }
        // An error from Spotify.
        if let error = value("error") { return .failure(.refused(error)) }
        // The code.
        guard let code = value("code"), !code.isEmpty else { return .failure(.refused("no code")) }
        // Done.
        return .success(code)
    }

    /// Trades a sign-in code for tokens.
    /// - Parameters:
    ///   - clientID: The user's app.
    ///   - code: The authorization code.
    ///   - verifier: The PKCE verifier the challenge came from.
    static func tokenRequest(clientID: String, code: String, verifier: String) -> URLRequest? {
        // A form post.
        formRequest([
            // A code exchange.
            ("grant_type", "authorization_code"),
            // The code.
            ("code", code),
            // Must match the sign-in's.
            ("redirect_uri", redirectURI),
            // The user's app.
            ("client_id", clientID),
            // Proves this app started the sign-in.
            ("code_verifier", verifier),
        ])
    }

    /// Trades a refresh token for a new access token.
    /// - Parameters:
    ///   - clientID: The user's app.
    ///   - refreshToken: The refresh token.
    static func refreshRequest(clientID: String, refreshToken: String) -> URLRequest? {
        // A form post.
        formRequest([
            // A refresh.
            ("grant_type", "refresh_token"),
            // The token.
            ("refresh_token", refreshToken),
            // The user's app.
            ("client_id", clientID),
        ])
    }

    /// A form-encoded POST to the token endpoint.
    /// - Parameter fields: Names and values, in order.
    private static func formRequest(_ fields: [(String, String)]) -> URLRequest? {
        // The endpoint.
        guard let url = URL(string: tokenEndpoint) else { return nil }
        // The request.
        var request = URLRequest(url: url)
        // A POST.
        request.httpMethod = "POST"
        // Form encoded.
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // name=value&…, with everything but unreserved characters escaped.
        request.httpBody = Data(
            fields.map { "\(formEscape($0.0))=\(formEscape($0.1))" }.joined(separator: "&").utf8)
        // Don't wait forever.
        request.timeoutInterval = 15
        // Done.
        return request
    }

    /// Escapes a form value: only letters, digits and -._~ stay as they are.
    /// - Parameter text: The value.
    static func formEscape(_ text: String) -> String {
        // The unreserved set.
        var allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        // Plus four marks.
        allowed.insert(charactersIn: "-._~")
        // Escaped.
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text
    }

    /// Reads tokens from the token endpoint's answer.
    /// - Parameters:
    ///   - data: The JSON answer.
    ///   - previousRefresh: The refresh token in use, kept when the answer has none.
    ///   - now: When the answer arrived.
    static func parseTokens(_ data: Data, previousRefresh: String?, now: Date) -> SpotifyTokens? {
        // The object.
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            // The access token.
            let access = object["access_token"] as? String, !access.isEmpty
        else { return nil }
        // A new refresh token if Spotify sent one, else the one in use.
        guard let refresh = (object["refresh_token"] as? String).flatMap({ $0.isEmpty ? nil : $0 }) ?? previousRefresh
        else { return nil }
        // Lifetime in seconds; an hour when missing.
        let lifetime = (object["expires_in"] as? NSNumber)?.doubleValue ?? 3600
        // The tokens.
        return SpotifyTokens(access: access, refresh: refresh, expires: now.addingTimeInterval(lifetime))
    }

    /// The error code in a token endpoint answer, such as "invalid_grant".
    /// - Parameter data: The JSON answer.
    static func tokenError(_ data: Data) -> String? {
        // The object's "error" field.
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
    }
}
