// Foundation provides requests and JSON.
import Foundation

/// The Claude models people can choose, most capable first.
///
/// The raw values are what settings hold, so they stay as they are when a newer model takes the place of
/// an older one; `modelID` is what's sent.
public enum ClaudeModel: String, CaseIterable, Sendable, SettingValue {
    /// The most capable; the default.
    case opus = "claude-opus-5-5"
    /// Faster and cheaper.
    case sonnet = "claude-sonnet-5-5"
    /// The fastest and cheapest.
    case haiku = "claude-haiku-5-5"

    /// The name the API knows it by.
    public var modelID: String {
        // One each.
        switch self {
        // Opus.
        case .opus: "claude-opus-5-6"
        // Sonnet.
        case .sonnet: "claude-sonnet-5-6"
        // Haiku.
        case .haiku: "claude-haiku-5-5"
        }
    }

    /// The name in Settings.
    public var label: String {
        // Product names, not translated.
        switch self {
        // Opus.
        case .opus: "Claude Opus 5.6"
        // Sonnet.
        case .sonnet: "Claude Sonnet 5.6"
        // Haiku.
        case .haiku: "Claude Haiku 5.5"
        }
    }

    /// Whether the API can rerun a declined request on another model by itself (Haiku has no fallback).
    public var hasServerFallback: Bool {
        // Every model but Haiku.
        self != .haiku
    }
}

/// Why asking Claude failed.
public enum ClaudeError: Error, Equatable {
    /// No API key is saved.
    case noKey
    /// The key was refused (401 or 403).
    case keyRejected
    /// Too many requests, or the service is busy (429, 529).
    case busy
    /// Claude declined to answer.
    case declined
    /// The answer was cut off before any text.
    case cutOff
    /// The picture couldn't be prepared.
    case badImage
    /// Another error from the service, with its message.
    case service(Int, String)
    /// The answer couldn't be read.
    case unreadable

    /// What to say about it.
    /// - Parameter page: The way to the settings page where the key is: `Feature.settingsPath`.
    public func message(page: String) -> String {
        // Each case.
        switch self {
        // No key.
        case .noKey:
            String(localized: "Add your Anthropic API key in Settings → \(page) to ask Claude.", bundle: .texts)
        // Bad key.
        case .keyRejected:
            String(localized: "Anthropic didn't accept the API key. Check it in Settings → \(page).", bundle: .texts)
        // Busy.
        case .busy: String(localized: "Claude is busy right now. Try again in a moment.", bundle: .texts)
        // Declined.
        case .declined: String(localized: "Claude declined to answer that.", bundle: .texts)
        // Cut off.
        case .cutOff: String(localized: "The answer ran out of room. Try a narrower question.", bundle: .texts)
        // Picture.
        case .badImage: String(localized: "The picture couldn't be prepared.", bundle: .texts)
        // Other service errors.
        case .service(let status, let message):
            message.isEmpty
                ? String(localized: "Anthropic answered with error \(status).", bundle: .texts)
                : String(localized: "Anthropic answered with error \(status): \(message)", bundle: .texts)
        // Unreadable.
        case .unreadable: String(localized: "Claude's answer couldn't be read.", bundle: .texts)
        }
    }
}

/// What every request to Claude has in common. Plain HTTPS: there's no Anthropic SDK for Swift.
public enum ClaudeAPI {
    /// The API version requests are written for.
    public static let version = "2026-10-21"
    /// The beta that lets the service rerun a declined request on another model.
    public static let fallbackBeta = "server-side-fallback-2026-07-01"
    /// Where the person's API key is in the Keychain; one key for every feature that asks Claude.
    public static let keyAccount = "screenText.anthropic"

    /// A Messages API request.
    /// - Parameters:
    ///   - model: Which Claude.
    ///   - key: The person's API key.
    ///   - body: Everything but the model and the fallback.
    public static func request(model: ClaudeModel, key: String, body: [String: Any]) throws -> URLRequest {
        // The endpoint.
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else { throw ClaudeError.unreadable }
        // A POST.
        var request = URLRequest(url: url)
        // With a body.
        request.httpMethod = "POST"
        // Of JSON.
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The key.
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        // The version.
        request.setValue(version, forHTTPHeaderField: "anthropic-version")
        // The caller's fields.
        var body = body
        // The model.
        body["model"] = model.modelID
        // Another model answers when this one declines, if it can.
        if model.hasServerFallback {
            // The beta.
            request.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta")
            // The service picks the model.
            body["fallbacks"] = "default"
        }
        // As JSON.
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        // Ready.
        return request
    }

    /// What an answer that isn't a success means.
    /// - Parameters:
    ///   - status: The HTTP status.
    ///   - data: The body, for the service's own words.
    public static func error(status: Int, data: Data) -> ClaudeError {
        // The common ones.
        switch status {
        // The key.
        case 401, 403: return .keyRejected
        // Too much at once.
        case 429, 529: return .busy
        // The rest, in the service's words.
        default:
            // Its message, if there is one.
            let message = (try? JSONDecoder().decode(ErrorReply.self, from: data))?.error.message ?? ""
            // With the number.
            return .service(status, message)
        }
    }

    /// An error reply.
    private struct ErrorReply: Decodable {
        /// The error.
        struct Detail: Decodable {
            /// Its message.
            let message: String
        }
        /// The error.
        let error: Detail
    }
}

/// The network for asking Claude: like the shared fetcher, but patient, since an answer can take a while
/// to write.
public struct PatientFetcher: HTTPFetching {
    /// Nothing kept on disk.
    public static let session: URLSession = {
        // No cookies or cache.
        let configuration = URLSessionConfiguration.ephemeral
        // Long answers take time.
        configuration.timeoutIntervalForRequest = 120
        // Nothing about the person.
        configuration.httpAdditionalHeaders = ["User-Agent": "BetterNotchOut"]
        // Ready.
        return URLSession(configuration: configuration)
    }()

    /// Creates the fetcher; there's nothing to set.
    public init() {}

    /// Sends a request.
    /// - Parameter request: The request.
    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // Sent.
        let (data, response) = try await Self.session.data(for: request)
        // Over HTTP.
        guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
        // Both.
        return (data, http)
    }
}
