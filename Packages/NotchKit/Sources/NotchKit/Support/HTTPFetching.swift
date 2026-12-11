// Foundation provides URLSession and URLRequest.
import Foundation

/// Why a web request failed, in terms a feature can show.
public enum HTTPError: Error, Equatable, LocalizedError {
    /// The server answered with a status outside 200…299.
    case status(Int)
    /// The answer wasn't an HTTP response at all.
    case notHTTP
    /// The answer couldn't be read (bad JSON, bad XML, bad calendar data).
    case unreadable(String)

    /// A short, user-facing description.
    public var errorDescription: String? {
        // One line per case.
        switch self {
        // 401, 404, 500…
        case .status(let code): String(localized: "The server answered with error \(code).", bundle: .module)
        // A non-HTTP URL or a broken connection.
        case .notHTTP: String(localized: "The server didn't answer.", bundle: .module)
        // A parser rejected the data.
        case .unreadable(let detail): String(localized: "The answer couldn't be read: \(detail)", bundle: .module)
        }
    }
}

/// Sends web requests. Features take one so tests can answer with recorded fixtures and never
/// touch the network (PRD §11: nothing leaves the Mac unless the user turned the feature on).
public protocol HTTPFetching: Sendable {
    /// Sends a request and returns the body and response.
    /// - Parameter request: The request.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

extension HTTPFetching {
    /// Sends a request and returns the body, throwing for statuses outside 200…299.
    /// - Parameter request: The request.
    public func successfulData(for request: URLRequest) async throws -> Data {
        // Send it.
        let (data, response) = try await data(for: request)
        // Only success statuses pass.
        guard (200..<300).contains(response.statusCode) else { throw HTTPError.status(response.statusCode) }
        // Hand back the body.
        return data
    }

    /// Fetches JSON and decodes it.
    /// - Parameters:
    ///   - type: The type to decode.
    ///   - request: The request.
    ///   - decoder: The decoder to use.
    public func json<Value: Decodable>(
        _ type: Value.Type, for request: URLRequest, decoder: JSONDecoder = JSONDecoder()
    ) async throws -> Value {
        // The body.
        let data = try await successfulData(for: request)
        // Decode it, turning decoder errors into a readable message.
        do {
            // Decode.
            return try decoder.decode(type, from: data)
        } catch {
            // Wrap the decoder's message.
            throw HTTPError.unreadable(String(describing: error))
        }
    }
}

/// The real network, through an ephemeral session: no cookies, no disk cache, no credentials kept
/// between requests.
public struct URLSessionFetcher: HTTPFetching {
    /// The shared ephemeral session.
    private static let session: URLSession = {
        // Nothing written to disk.
        let configuration = URLSessionConfiguration.ephemeral
        // Give up on slow servers rather than hang a card.
        configuration.timeoutIntervalForRequest = 20
        // Identify the app without any personal detail.
        configuration.httpAdditionalHeaders = ["User-Agent": "BetterNotchOut"]
        // Build it.
        return URLSession(configuration: configuration)
    }()

    /// Creates a fetcher.
    public init() {}

    /// Sends the request through the ephemeral session.
    /// - Parameter request: The request.
    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // Send it.
        let (data, response) = try await Self.session.data(for: request)
        // Only HTTP answers make sense here.
        guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
        // Hand both back.
        return (data, http)
    }
}

/// Answers requests from canned responses, for tests and previews; never touches the network.
public struct FixtureFetcher: HTTPFetching {
    /// One canned answer.
    public struct Response: Sendable {
        /// The status code.
        public var status: Int
        /// The body.
        public var body: Data
        /// Response headers.
        public var headers: [String: String]

        /// Creates an answer.
        /// - Parameters:
        ///   - status: The status code.
        ///   - body: The body.
        ///   - headers: Response headers.
        public init(status: Int = 200, body: Data, headers: [String: String] = [:]) {
            // Store the status.
            self.status = status
            // Store the body.
            self.body = body
            // Store the headers.
            self.headers = headers
        }

        /// A text answer.
        /// - Parameters:
        ///   - text: The body as text.
        ///   - status: The status code.
        public static func text(_ text: String, status: Int = 200) -> Response {
            // UTF-8 bytes.
            Response(status: status, body: Data(text.utf8))
        }
    }

    /// Picks the answer for a request; nil answers 404.
    public let respond: @Sendable (URLRequest) -> Response?

    /// Creates a fetcher.
    /// - Parameter respond: Picks the answer for each request.
    public init(respond: @escaping @Sendable (URLRequest) -> Response?) {
        // Store the picker.
        self.respond = respond
    }

    /// Answers from the picker.
    /// - Parameter request: The request.
    public func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // The canned answer, or a 404.
        let answer = respond(request) ?? .text("", status: 404)
        // The request's URL, or a placeholder for malformed requests.
        let url = request.url ?? URL(fileURLWithPath: "/")
        // Build a matching HTTP response.
        guard
            let response = HTTPURLResponse(
                url: url, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)
        else { throw HTTPError.notHTTP }
        // Hand both back.
        return (answer.body, response)
    }
}
