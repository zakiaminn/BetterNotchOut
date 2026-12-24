import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreText
import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import SystemBridge
import Testing

@testable import ScreenText

/// Screen Text: reading codes and text, the Claude request and answer, and the feature's flows.
@MainActor
@Suite("Screen text")
struct ScreenTextTests {
    /// Whether this runs on a CI machine, where Vision may not be able to run in the virtual machine.
    static var onCI: Bool { ProcessInfo.processInfo.environment["CI"] != nil }

    /// A QR code on screen is found and its link recognized.
    @Test func findsCodes() async throws {
        // A code.
        let image = try #require(Pictures.qr("https://example.com/notch"))
        // Found (or skipped where Vision can't run).
        guard let codes = try await Self.vision({ try await ScreenTextReader.codes(in: image) }),
            !codes.isEmpty || !Self.onCI
        else { return }
        // The one code.
        #expect(codes == [ScreenCode(payload: "https://example.com/notch", kind: "QR")])
        // A link.
        #expect(codes.first?.url?.host == "example.com")
    }

    /// Text in a picture is read.
    @Test func readsText() async throws {
        // Words.
        let image = try #require(Pictures.text("Notch Island 2026"))
        // Read (or skipped where Vision can't run).
        guard let text = try await Self.vision({ try await ScreenTextReader.text(in: image, accurate: true) }),
            !text.isEmpty || !Self.onCI
        else { return }
        // The words came back.
        #expect(text.contains("Notch") && text.contains("2026"))
    }

    /// Lines come back top to bottom, and pieces on one row left to right.
    @Test func readingOrder() {
        // A two-row layout, scrambled.
        let lines = [
            RecognizedLine(text: "world", box: CGRect(x: 0.5, y: 0.8, width: 0.3, height: 0.1)),
            RecognizedLine(text: "second row", box: CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.1)),
            RecognizedLine(text: "hello", box: CGRect(x: 0.1, y: 0.81, width: 0.3, height: 0.1)),
        ]
        // Joined.
        #expect(ScreenTextReader.join(lines) == "hello world\nsecond row")
    }

    /// Links, dates and phone numbers are found in text.
    @Test func findsDetails() {
        // Some text.
        let details = ScreenTextReader.details(
            in: "See https://example.com/plan on March 12, 2027 at 3 PM or call (415) 555-0100.")
        // A link.
        #expect(details.contains { if case .link(let url, _) = $0 { url.host == "example.com" } else { false } })
        // A date.
        #expect(details.contains { if case .date = $0 { true } else { false } })
        // A phone number.
        #expect(details.contains { if case .phone = $0 { true } else { false } })
    }

    /// Codes that hold links say so; others don't.
    @Test func codeLinks() {
        // A web link.
        #expect(ScreenCode(payload: "https://example.com", kind: "QR").url != nil)
        // Plain text.
        #expect(ScreenCode(payload: "WIFI:S:Home;T:WPA;;", kind: "QR").url == nil)
        // A script link is never offered.
        #expect(ScreenCode(payload: "javascript:alert(1)", kind: "QR").url == nil)
    }

    /// The request carries the picture, the question, the version and the fallback opt-in.
    @Test func requestShape() throws {
        // Built.
        let request = try ClaudeAsk.request(png: Data([1, 2, 3]), question: "What is this?", model: .opus, key: "k-1")
        // The endpoint.
        #expect(request.url?.absoluteString == "https://api.anthropic.com/v1/messages")
        // The version.
        #expect(request.value(forHTTPHeaderField: "anthropic-version") == "2026-10-21")
        // The fallback beta.
        #expect(request.value(forHTTPHeaderField: "anthropic-beta") == "server-side-fallback-2026-07-01")
        // The body.
        let body = try #require(try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any])
        // The model.
        #expect(body["model"] as? String == "claude-opus-5-6")
        // The fallback.
        #expect(body["fallbacks"] as? String == "default")
        // No sampling settings (current models refuse them).
        #expect(body["temperature"] == nil)
        // The message.
        let messages = try #require(body["messages"] as? [[String: Any]])
        // Its blocks.
        let content = try #require(messages.first?["content"] as? [[String: Any]])
        // The picture first.
        let source = try #require(content.first?["source"] as? [String: Any])
        // As base64 PNG.
        #expect(source["media_type"] as? String == "image/png" && source["data"] as? String == "AQID")
        // Then the question.
        #expect(content.last?["text"] as? String == "What is this?")
        // Haiku has no server fallback.
        let haiku = try ClaudeAsk.request(png: Data([1]), question: "Hi", model: .haiku, key: "k-1")
        // No beta.
        #expect(haiku.value(forHTTPHeaderField: "anthropic-beta") == nil)
    }

    /// Answers are read from text blocks; declines and errors say why.
    @Test func answers() throws {
        // Thinking, then text in two blocks.
        let reply =
            #"{"content":[{"type":"thinking","thinking":""},{"type":"text","text":"It's a "},{"type":"text","text":"chart."}],"stop_reason":"end_turn"}"#
        // Joined text.
        #expect(try ClaudeAsk.answer(from: Data(reply.utf8), status: 200) == "It's a chart.")
        // A decline.
        let declined = #"{"content":[],"stop_reason":"refusal"}"#
        // Said.
        #expect(throws: ClaudeError.declined) { try ClaudeAsk.answer(from: Data(declined.utf8), status: 200) }
        // A bad key.
        #expect(throws: ClaudeError.keyRejected) { try ClaudeAsk.answer(from: Data(), status: 401) }
        // Busy.
        #expect(throws: ClaudeError.busy) { try ClaudeAsk.answer(from: Data(), status: 529) }
        // Another error with its message.
        let error = #"{"type":"error","error":{"type":"invalid_request_error","message":"Image too large"}}"#
        // Passed on.
        #expect(throws: ClaudeError.service(400, "Image too large")) {
            try ClaudeAsk.answer(from: Data(error.utf8), status: 400)
        }
        // Out of room.
        let cut = #"{"content":[{"type":"thinking","thinking":""}],"stop_reason":"max_tokens"}"#
        // Said.
        #expect(throws: ClaudeError.cutOff) { try ClaudeAsk.answer(from: Data(cut.utf8), status: 200) }
    }

    /// Pictures are shrunk to what Claude reads, and small ones are left alone.
    @Test func fitsPictures() {
        // A full HD screen.
        let size = ClaudeAsk.fittedSize(width: 1920, height: 1080)
        // Within the tile budget.
        #expect(Int((Double(size.width) / 28).rounded(.up)) * Int((Double(size.height) / 28).rounded(.up)) <= 1568)
        // Not much smaller than it could be.
        #expect(size.width >= 1440 && size.width <= 1456)
        // Small ones are untouched.
        #expect(ClaudeAsk.fittedSize(width: 400, height: 300) == (400, 300))
        // A long strip stays within the edge limit.
        #expect(ClaudeAsk.fittedSize(width: 4000, height: 100).width <= 1568)
    }

    /// Copy Text reads a picked area and copies the words.
    @Test func copiesText() async throws {
        // A world.
        let world = try ScreenTextWorld(text: "Hello from the screen")
        // Started.
        try await world.feature.start()
        // Read.
        await world.feature.runReading(.text)
        // Copied.
        #expect(world.copied == ["Hello from the screen"])
        // Kept for the tab.
        #expect(world.feature.model.reading?.text == "Hello from the screen")
        // Said.
        #expect(world.popups.popups.map(\.title) == ["Text copied"])
        // Stopped.
        await world.feature.stop()
    }

    /// Scanning copies the first code and never opens a link by itself.
    @Test func scansCodes() async throws {
        // A world with a link code.
        let world = try ScreenTextWorld(codes: [ScreenCode(payload: "https://example.com", kind: "QR")])
        // Started.
        try await world.feature.start()
        // Scanned.
        await world.feature.runReading(.code)
        // Copied.
        #expect(world.copied == ["https://example.com"])
        // Not opened.
        #expect(world.opened.isEmpty)
        // Offered in the tab.
        #expect(world.feature.model.reading?.codes.count == 1)
        // Stopped.
        await world.feature.stop()
    }

    /// Ask sends the picture only when asked, with the saved key, and shows the answer.
    @Test func asksClaude() async throws {
        // A world with a key and a canned answer.
        let world = try ScreenTextWorld(text: "Revenue 2026", key: "k-1")
        // Started.
        try await world.feature.start()
        // An area to ask about.
        await world.feature.runReading(.ask)
        // Nothing sent yet.
        #expect(world.requests.count == 0)
        // The question.
        world.feature.model.question = "What does this show?"
        // Asked.
        world.feature.ask()
        // Wait for the answer.
        for _ in 0..<200 where world.feature.model.isAsking { try await Task.sleep(for: .milliseconds(10)) }
        // Shown.
        #expect(world.feature.model.answer == "A revenue chart.")
        // Sent once, with the key.
        #expect(world.requests.count == 1 && world.requests.first?.value(forHTTPHeaderField: "x-api-key") == "k-1")
        // Stopped.
        await world.feature.stop()
    }

    /// Without a key nothing is sent.
    @Test func askNeedsKey() async throws {
        // No key.
        let world = try ScreenTextWorld(text: "Revenue 2026")
        // Started.
        try await world.feature.start()
        // An area.
        await world.feature.runReading(.ask)
        // A question.
        world.feature.model.question = "What is this?"
        // Asked.
        world.feature.ask()
        // Nothing sent.
        #expect(world.requests.count == 0 && !world.feature.model.hasKey && world.feature.model.problem != nil)
        // Stopped.
        await world.feature.stop()
    }

    /// Runs Vision; nil on CI machines where it can't run.
    /// - Parameter body: The Vision call.
    static func vision<Value>(_ body: () async throws -> Value) async throws -> Value? {
        // Run it.
        do {
            // The result.
            return try await body()
        } catch {
            // Skipped on CI, a failure elsewhere.
            if onCI { return nil }
            // Failed.
            throw error
        }
    }
}

/// A Screen Text feature wired to stand-ins that record what it does.
@MainActor
private final class ScreenTextWorld {
    /// The feature.
    let feature: ScreenTextFeature
    /// What was copied.
    var copied: [String] = []
    /// What was opened.
    var opened: [URL] = []
    /// The popups.
    let popups = PopupRecorder()
    /// Requests sent to the network.
    var requests: [URLRequest] { log.requests }
    /// Shared with the fetcher.
    private let log = ScreenTextRequestLog()

    /// Builds it.
    /// - Parameters:
    ///   - text: What the text reader returns.
    ///   - codes: What the code reader returns.
    ///   - key: The saved API key, if any.
    init(text: String = "", codes: [ScreenCode] = [], key: String? = nil) throws {
        // A plain picture.
        let picture = try #require(Pictures.text("x"))
        // The Keychain stand-in.
        let secrets = MemorySecretStore()
        // The key.
        if let key { secrets.setSecret(key, for: ScreenTextFeature.keyAccount) }
        // The log.
        let log = self.log
        // Canned answers.
        let http = FixtureFetcher { request in
            // Recorded.
            log.add(request)
            // An answer.
            return .text(#"{"content":[{"type":"text","text":"A revenue chart."}],"stop_reason":"end_turn"}"#)
        }
        // Settings of their own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // The context.
        let context = FeatureContext(
            featureID: ScreenTextFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: popups.center())
        // Placeholder until self exists.
        var copy: @MainActor (String) -> Void = { _ in }
        // Likewise.
        var open: @MainActor (URL) -> Void = { _ in }
        // The world.
        let environment = ScreenTextEnvironment(
            capturer: MemoryScreenCapturer(areaImage: { _ in picture }),
            pick: { _ in .area(CGRect(x: 0, y: 0, width: 200, height: 100)) },
            screenUnderPointer: { CGRect(x: 0, y: 0, width: 1440, height: 900) },
            readText: { _, _ in text }, readCodes: { _ in codes }, asker: ClaudeAsker(http: http), secrets: secrets,
            copy: { copy($0) }, open: { open($0) })
        // Built.
        feature = ScreenTextFeature(context: context, environment: environment)
        // Now record into self.
        copy = { [unowned self] in copied.append($0) }
        // Likewise.
        open = { [unowned self] in opened.append($0) }
    }
}

/// Requests seen by a fake network.
private final class ScreenTextRequestLog: @unchecked Sendable {
    /// The requests.
    private var stored: [URLRequest] = []
    /// Guards `stored`.
    private let lock = NSLock()
    /// The requests so far.
    var requests: [URLRequest] { lock.withLock { stored } }
    /// Records one.
    /// - Parameter request: The request.
    func add(_ request: URLRequest) {
        // Under the lock.
        lock.withLock { stored.append(request) }
    }
}

/// Pictures made for the tests.
enum Pictures {
    /// A QR code on a white margin.
    /// - Parameter text: What it says.
    static func qr(_ text: String) -> CGImage? {
        // The generator.
        let filter = CIFilter.qrCodeGenerator()
        // The message.
        filter.message = Data(text.utf8)
        // Medium error correction.
        filter.correctionLevel = "M"
        // Ten pixels a module.
        guard let code = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)) else { return nil }
        // A white margin around it.
        let canvas = code.extent.insetBy(dx: -40, dy: -40)
        // Composited.
        let image = code.composited(over: CIImage(color: .white).cropped(to: canvas))
        // Rendered.
        return CIContext().createCGImage(image, from: canvas)
    }

    /// Black words on white.
    /// - Parameter text: The words.
    static func text(_ text: String) -> CGImage? {
        // A white canvas.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
            let context = CGContext(
                data: nil, width: 900, height: 160, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        // White.
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        // Filled.
        context.fill(CGRect(x: 0, y: 0, width: 900, height: 160))
        // A large plain font (black by default).
        let font = CTFontCreateWithName("Helvetica" as CFString, 64, nil)
        // The line.
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        )
        // Where it starts.
        context.textPosition = CGPoint(x: 30, y: 55)
        // Drawn.
        CTLineDraw(line, context)
        // The picture.
        return context.makeImage()
    }
}
