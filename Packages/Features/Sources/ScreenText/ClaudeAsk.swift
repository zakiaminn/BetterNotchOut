import CoreGraphics
import Foundation
import ImageIO
import NotchKit
import UniformTypeIdentifiers

/// The Claude models Ask can use, most capable first.
enum ClaudeModel: String, CaseIterable, Sendable {
    /// The most capable; the default.
    case opus = "claude-opus-5-5"
    /// Faster and cheaper.
    case sonnet = "claude-sonnet-5-5"
    /// The fastest and cheapest.
    case haiku = "claude-haiku-5-5"

    /// The name in Settings.
    var label: String {
        // Each model.
        switch self {
        // Opus.
        case .opus: "Claude Opus 5.5"
        // Sonnet.
        case .sonnet: "Claude Sonnet 5.5"
        // Haiku.
        case .haiku: "Claude Haiku 5.5"
        }
    }

    /// Whether the API can rerun a declined request on another model by itself (Haiku has no fallback).
    var hasServerFallback: Bool {
        // Opus and Sonnet do.
        self != .haiku
    }
}

/// Why asking Claude failed.
enum ClaudeAskError: Error, Equatable {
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
}

/// Builds the Messages API request for one picture and one question, and reads the answer. Plain HTTPS:
/// there's no Anthropic SDK for Swift.
enum ClaudeAsk {
    /// The API version the request is written for.
    static let apiVersion = "2026-10-21"
    /// The beta that lets the service rerun a declined request on another model.
    static let fallbackBeta = "server-side-fallback-2026-07-01"
    /// The largest edge Claude looks at without shrinking.
    static let maxEdge = 1568
    /// The most 28-pixel tiles Claude looks at without shrinking.
    static let maxTiles = 1568
    /// The instructions sent with every question.
    static let instructions =
        "You're looking at a picture of part of someone's Mac screen. Answer their question about it briefly: a few sentences or a short list, in plain text. Answer in the language of the question."

    /// The request for a question about a picture.
    /// - Parameters:
    ///   - png: The picture as PNG.
    ///   - question: What the person asked.
    ///   - model: Which Claude.
    ///   - key: The person's API key.
    static func request(png: Data, question: String, model: ClaudeModel, key: String) throws -> URLRequest {
        // The Messages endpoint.
        guard let url = URL(string: "https://api.anthropic.com/v1/messages") else { throw ClaudeAskError.unreadable }
        // A POST.
        var request = URLRequest(url: url)
        // Sending.
        request.httpMethod = "POST"
        // JSON.
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // The person's key.
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        // The version this is written for.
        request.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        // The picture, then the question.
        let content: [[String: Any]] = [
            [
                "type": "image",
                "source": ["type": "base64", "media_type": "image/png", "data": png.base64EncodedString()],
            ],
            ["type": "text", "text": question],
        ]
        // The body.
        var body: [String: Any] = [
            "model": model.rawValue, "max_tokens": 16000, "system": instructions,
            // Quick answers: a screen question rarely needs deep thought.
            "output_config": ["effort": "low"],
            "messages": [["role": "user", "content": content]],
        ]
        // Opus and Sonnet: a declined request is rerun on the model Anthropic picks, so a false alarm isn't a dead end.
        if model.hasServerFallback {
            // The beta.
            request.setValue(fallbackBeta, forHTTPHeaderField: "anthropic-beta")
            // Let the service choose.
            body["fallbacks"] = "default"
        }
        // Encoded.
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        // Done.
        return request
    }

    /// The answer's text, or why there's none.
    /// - Parameters:
    ///   - data: The response body.
    ///   - status: The HTTP status.
    static func answer(from data: Data, status: Int) throws -> String {
        // Errors first.
        guard (200..<300).contains(status) else {
            // The service's own message, when it sent one.
            let message = (try? JSONDecoder().decode(ErrorReply.self, from: data))?.error.message ?? ""
            // By status.
            switch status {
            // Bad or revoked key.
            case 401, 403: throw ClaudeAskError.keyRejected
            // Rate limited or overloaded.
            case 429, 529: throw ClaudeAskError.busy
            // Anything else.
            default: throw ClaudeAskError.service(status, message)
            }
        }
        // The reply.
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw ClaudeAskError.unreadable }
        // A decline carries no answer.
        if reply.stopReason == "refusal" { throw ClaudeAskError.declined }
        // The text blocks, in order (thinking and other blocks are skipped).
        let text = reply.content.filter { $0.type == "text" }.compactMap(\.text).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Something was said.
        guard text.isEmpty else { return text }
        // Out of room before any text.
        if reply.stopReason == "max_tokens" { throw ClaudeAskError.cutOff }
        // Nothing usable.
        throw ClaudeAskError.unreadable
    }

    /// The largest size, no bigger than the picture, that Claude reads without shrinking it.
    /// - Parameters:
    ///   - width: The picture's width in pixels.
    ///   - height: Its height.
    static func fittedSize(width: Int, height: Int) -> (width: Int, height: Int) {
        // Nothing to fit.
        guard width > 0, height > 0 else { return (0, 0) }
        // The tiles a scale costs.
        func tiles(_ scale: Double) -> Int {
            // Rounded-up 28-pixel tiles across and down.
            Int((Double(width) * scale / 28).rounded(.up)) * Int((Double(height) * scale / 28).rounded(.up))
        }
        // Whether a scale fits both limits.
        func fits(_ scale: Double) -> Bool {
            // Edge and tiles.
            Double(max(width, height)) * scale <= Double(maxEdge) && tiles(scale) <= maxTiles
        }
        // Already small enough.
        if fits(1) { return (width, height) }
        // The largest fitting scale, found by halving the gap.
        var low = 0.0
        // An upper bound that doesn't fit.
        var high = 1.0
        // Forty halvings is far below a pixel.
        for _ in 0..<40 {
            // The middle.
            let middle = (low + high) / 2
            // Keep the half that holds the answer.
            if fits(middle) { low = middle } else { high = middle }
        }
        // Whole pixels, at least one.
        return (max(1, Int(Double(width) * low)), max(1, Int(Double(height) * low)))
    }

    /// The picture shrunk to the size Claude reads, as PNG.
    /// - Parameter image: The picture.
    static func png(for image: CGImage) -> Data? {
        // The target size.
        let size = fittedSize(width: image.width, height: image.height)
        // sRGB.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            // A canvas of that size.
            let context = CGContext(
                data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // Smooth shrinking.
        context.interpolationQuality = .high
        // Drawn to fill it.
        context.draw(image, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
        // The shrunk picture.
        guard let shrunk = context.makeImage() else { return nil }
        // The PNG bytes.
        let data = NSMutableData()
        // A PNG writer.
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        // The picture.
        CGImageDestinationAddImage(destination, shrunk, nil)
        // Written.
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// The parts of a reply Ask reads.
    struct Reply: Decodable {
        /// One content block.
        struct Block: Decodable {
            /// "text", "thinking" and so on.
            let type: String
            /// The words, for text blocks.
            let text: String?
        }
        /// The blocks.
        let content: [Block]
        /// Why it stopped.
        let stopReason: String?

        /// The JSON names.
        enum CodingKeys: String, CodingKey {
            /// Blocks.
            case content
            /// Stop reason.
            case stopReason = "stop_reason"
        }
    }

    /// An error reply.
    struct ErrorReply: Decodable {
        /// The error.
        struct Detail: Decodable {
            /// Its message.
            let message: String
        }
        /// The error.
        let error: Detail
    }
}

/// Sends a picture and a question to Claude.
struct ClaudeAsker: Sendable {
    /// The network.
    let http: any HTTPFetching

    /// Asks.
    /// - Parameters:
    ///   - image: The picture.
    ///   - question: The question.
    ///   - model: Which Claude.
    ///   - key: The person's API key.
    func ask(image: CGImage, question: String, model: ClaudeModel, key: String) async throws -> String {
        // Shrunk and encoded off the main thread.
        guard let png = await Task.detached(priority: .userInitiated, operation: { ClaudeAsk.png(for: image) }).value
        else { throw ClaudeAskError.badImage }
        // The request.
        let request = try ClaudeAsk.request(png: png, question: question, model: model, key: key)
        // Sent.
        let (data, response) = try await http.data(for: request)
        // Read.
        return try ClaudeAsk.answer(from: data, status: response.statusCode)
    }
}

/// The network for Ask: like the shared fetcher, but patient, since an answer can take a while to write.
struct PatientFetcher: HTTPFetching {
    /// The ephemeral session.
    private static let session: URLSession = {
        // Nothing written to disk.
        let configuration = URLSessionConfiguration.ephemeral
        // Up to two minutes of quiet while the answer is written.
        configuration.timeoutIntervalForRequest = 120
        // No personal detail.
        configuration.httpAdditionalHeaders = ["User-Agent": "BetterNotchOut"]
        // Built.
        return URLSession(configuration: configuration)
    }()

    /// Sends a request.
    /// - Parameter request: The request.
    func data(for request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // Sent.
        let (data, response) = try await Self.session.data(for: request)
        // HTTP only.
        guard let http = response as? HTTPURLResponse else { throw HTTPError.notHTTP }
        // Both.
        return (data, http)
    }
}
