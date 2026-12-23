import CoreGraphics
import Foundation
import ImageIO
import NotchKit
import UniformTypeIdentifiers

/// Builds the Messages API request for one picture and one question, and reads the answer. Plain HTTPS:
/// there's no Anthropic SDK for Swift.
enum ClaudeAsk {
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
        // The picture first, then the question, as the docs recommend.
        let content: [[String: Any]] = [
            [
                "type": "image",
                "source": ["type": "base64", "media_type": "image/png", "data": png.base64EncodedString()],
            ],
            ["type": "text", "text": question],
        ]
        // Quick questions need little thinking; the budget covers thinking and the answer.
        return try ClaudeAPI.request(
            model: model, key: key,
            body: [
                "max_tokens": 16000, "system": instructions, "output_config": ["effort": "low"],
                "messages": [["role": "user", "content": content]],
            ])
    }

    /// The answer's text, or why there's none.
    /// - Parameters:
    ///   - data: The response body.
    ///   - status: The HTTP status.
    static func answer(from data: Data, status: Int) throws -> String {
        // Errors say why.
        guard (200..<300).contains(status) else { throw ClaudeAPI.error(status: status, data: data) }
        // The reply.
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw ClaudeError.unreadable }
        // A decline carries no answer.
        if reply.stopReason == "refusal" { throw ClaudeError.declined }
        // The text blocks, in order (thinking and other blocks are skipped).
        let text = reply.content.filter { $0.type == "text" }.compactMap(\.text).joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        // Something was said.
        guard text.isEmpty else { return text }
        // Out of room before any text.
        if reply.stopReason == "max_tokens" { throw ClaudeError.cutOff }
        // Nothing usable.
        throw ClaudeError.unreadable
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
        else { throw ClaudeError.badImage }
        // The request.
        let request = try ClaudeAsk.request(png: png, question: question, model: model, key: key)
        // Sent.
        let (data, response) = try await http.data(for: request)
        // Read.
        return try ClaudeAsk.answer(from: data, status: response.statusCode)
    }
}
