// CoreGraphics draws test images and PDFs.
import CoreGraphics
// DiskArbitration names the description keys.
import DiskArbitration
// Foundation provides FileManager and URLSession.
import Foundation
// ImageIO reads results back.
import ImageIO
// NotchKit provides the folder watcher.
import NotchKit
// OSLog provides Logger.
import OSLog
// Swift Testing provides @Test and #expect.
import Testing
// UniformTypeIdentifiers names PNG.
import UniformTypeIdentifiers

// The feature under test.
@testable import Shelf

/// A temporary folder removed when the test ends.
final class TemporaryFolder {
    /// The folder.
    let url: URL

    /// Makes a fresh folder.
    init() throws {
        // A unique name under the temporary directory, with symlinks resolved.
        url = FileManager.default.temporaryDirectory.appending(path: "bno-shelf-\(UUID().uuidString)")
            .resolvingSymlinksInPath()
        // Make it.
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Writes a file.
    /// - Parameters:
    ///   - name: Its name.
    ///   - text: Its contents.
    @discardableResult
    func write(_ name: String, _ text: String) throws -> URL {
        // The file.
        let file = url.appending(path: name)
        // Write.
        try Data(text.utf8).write(to: file)
        // Done.
        return file
    }

    /// Removes the folder.
    deinit {
        // Remove.
        try? FileManager.default.removeItem(at: url)
    }
}

/// The shelf's own copies: adding never moves originals, clearing never deletes them (FILE-01).
@Suite("Shelf store")
struct ShelfStoreTests {
    /// Add, remove and clear touch only copies inside the shelf folder.
    @Test func copiesOnly() async throws {
        // Originals.
        let originals = try TemporaryFolder()
        // The shelf.
        let shelf = try TemporaryFolder()
        // Two files.
        let a = try originals.write("a.txt", "alpha")
        // Same name later, in a subfolder.
        try FileManager.default.createDirectory(
            at: originals.url.appending(path: "sub"), withIntermediateDirectories: true)
        // The second.
        let b = try originals.write("sub/a.txt", "beta")
        // The store.
        let store = ShelfStore(root: shelf.url.appending(path: "Shelf"))
        // Add both.
        let items = try await store.add([a, b], source: .dropped)
        // Two items with the same name, in separate folders.
        #expect(items.map(\.name) == ["a.txt", "a.txt"])
        // Copies have the right contents.
        let first = await store.url(for: items[0])
        // Read.
        #expect(try String(contentsOf: first, encoding: .utf8) == "alpha")
        // The copy is inside the shelf.
        #expect(ShelfStore.isInside(first, root: store.root))
        // Originals remembered.
        #expect(items[0].originalPath == a.path)
        // Remove the first.
        try await store.remove([items[0].id])
        // Its copy is gone.
        #expect(!FileManager.default.fileExists(atPath: first.path))
        // The original stays.
        #expect(FileManager.default.fileExists(atPath: a.path))
        // A second store reads the index.
        let reopened = ShelfStore(root: store.root)
        // One item left.
        #expect(await reopened.load().map(\.id) == [items[1].id])
        // Clear.
        try await reopened.clear()
        // Nothing left.
        #expect(await reopened.items.isEmpty)
        // Originals untouched.
        #expect(try String(contentsOf: b, encoding: .utf8) == "beta")
        // Only the index is left in the shelf folder.
        let left = try FileManager.default.contentsOfDirectory(atPath: store.root.path)
        // Just the index.
        #expect(left == ["index.json"])
    }

    /// Adopting refuses files outside the shelf folder.
    @Test func adoptStaysInside() async throws {
        // Elsewhere.
        let elsewhere = try TemporaryFolder()
        // The shelf.
        let shelf = try TemporaryFolder()
        // The store.
        let store = ShelfStore(root: shelf.url)
        // A file outside.
        let outside = try elsewhere.write("x.txt", "x")
        // Refused.
        await #expect(throws: ShelfStore.StoreError.outsideShelf) { try await store.adopt(outside, source: .made) }
        // A file made inside.
        let folder = try await store.newFolder()
        // Write it.
        let made = folder.appending(path: "made.txt")
        // Contents.
        try Data("m".utf8).write(to: made)
        // Accepted.
        let item = try await store.adopt(made, source: .made)
        // Its location round-trips.
        #expect(await store.url(for: item).path == made.path)
    }

    /// Containment ignores look-alike prefixes and "..".
    @Test func containment() {
        // The root.
        let root = URL(fileURLWithPath: "/tmp/bno-root")
        // Inside.
        #expect(ShelfStore.isInside(root.appending(path: "a/b"), root: root))
        // The root itself.
        #expect(!ShelfStore.isInside(root, root: root))
        // A sibling with the same prefix.
        #expect(!ShelfStore.isInside(URL(fileURLWithPath: "/tmp/bno-root2/a"), root: root))
        // Climbing out.
        #expect(!ShelfStore.isInside(URL(fileURLWithPath: "/tmp/bno-root/a/../../x"), root: root))
    }

    /// Output names count up instead of overwriting.
    @Test func uniqueNames() throws {
        // A folder.
        let folder = try TemporaryFolder()
        // Free.
        #expect(OutputLocation.unique("a.png", in: folder.url).lastPathComponent == "a.png")
        // Taken.
        try folder.write("a.png", "")
        // Counts up.
        #expect(OutputLocation.unique("a.png", in: folder.url).lastPathComponent == "a 2.png")
        // No extension.
        try folder.write("notes", "")
        // Counts up.
        #expect(OutputLocation.unique("notes", in: folder.url).lastPathComponent == "notes 2")
    }
}

/// FSEvents reports new files without polling (FILE-01, FILE-04, FILE-11).
@Suite("Folder watcher")
struct FolderWatcherTests {
    /// Collects events.
    final class Box: @unchecked Sendable {
        /// Guards `names`.
        private let lock = NSLock()
        /// New file names.
        private var names: [String] = []

        /// Adds names.
        /// - Parameter more: The names.
        func add(_ more: [String]) {
            // Under the lock.
            lock.withLock { names += more }
        }

        /// Whether a name was seen.
        /// - Parameter name: The name.
        func contains(_ name: String) -> Bool {
            // Under the lock.
            lock.withLock { names.contains(name) }
        }
    }

    /// A new file shows up as a created file.
    @Test func seesNewFiles() async throws {
        // A folder.
        let folder = try TemporaryFolder()
        // Collected names.
        let box = Box()
        // Watch with a short batching delay.
        let watcher = FolderWatcher(paths: [folder.url.path], latency: 0.1, ignoresOwnChanges: false) { events in
            // New files.
            box.add(
                events.filter { $0.isFile && $0.isNewOrRenamed }.map {
                    URL(fileURLWithPath: $0.path).lastPathComponent
                })
        }
        // Start.
        #expect(watcher.start())
        // Stopped at the end.
        defer { watcher.stop() }
        // Let the stream settle.
        try await Task.sleep(for: .milliseconds(300))
        // A new file.
        try folder.write("Screenshot 1.png", "x")
        // Wait up to five seconds.
        for _ in 0..<50 {
            // Done once seen.
            if box.contains("Screenshot 1.png") { break }
            // Wait a little.
            try await Task.sleep(for: .milliseconds(100))
        }
        // Seen.
        #expect(box.contains("Screenshot 1.png"))
    }
}

/// Image conversion and compression (FILE-05, FILE-06).
@Suite("Image tools")
struct ImageToolsTests {
    /// A noisy 600×400 PNG (noise resists compression, so the size target matters).
    static func makePNG(in folder: URL) throws -> URL {
        // Size.
        let width = 600
        // Height.
        let height = 400
        // An RGB context.
        let context = try #require(
            CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        // A repeatable pattern.
        var seed: UInt32 = 7
        // Each 4×4 block.
        for y in stride(from: 0, to: height, by: 4) {
            // Each column.
            for x in stride(from: 0, to: width, by: 4) {
                // Next pseudo-random number.
                seed = seed &* 1_103_515_245 &+ 12345
                // A color from it.
                context.setFillColor(
                    red: CGFloat(seed % 255) / 255, green: CGFloat((seed >> 8) % 255) / 255,
                    blue: CGFloat((seed >> 16) % 255) / 255, alpha: 1)
                // Fill the block.
                context.fill(CGRect(x: x, y: y, width: 4, height: 4))
            }
        }
        // The image.
        let image = try #require(context.makeImage())
        // The file.
        let url = folder.appending(path: "noise.png")
        // The writer.
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        // Add.
        CGImageDestinationAddImage(destination, image, nil)
        // Write.
        #expect(CGImageDestinationFinalize(destination))
        // Done.
        return url
    }

    /// Converting keeps the pixels and changes the type.
    @Test func converts() throws {
        // A folder.
        let folder = try TemporaryFolder()
        // The source.
        let png = try Self.makePNG(in: folder.url)
        // Each format other than PNG.
        for format in [ImageFormat.jpeg, .tiff] {
            // Convert.
            let output = try ImageTools.convert(png, to: format, in: folder.url)
            // The new extension.
            #expect(output.pathExtension == format.fileExtension)
            // Readable at the same size.
            let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
            // Its properties.
            let properties = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
            // Same width.
            #expect(properties[kCGImagePropertyPixelWidth] as? Int == 600)
        }
        // Not an image.
        let text = try folder.write("note.txt", "hi")
        // Refused.
        #expect(throws: ImageTools.ToolError.unreadable) { try ImageTools.convert(text, to: .png, in: folder.url) }
    }

    /// Compression gets under the target.
    @Test func compresses() throws {
        // A folder.
        let folder = try TemporaryFolder()
        // The source.
        let png = try Self.makePNG(in: folder.url)
        // A tight target.
        let target = 40_000
        // Compress.
        let output = try ImageTools.compress(png, targetBytes: target, in: folder.url)
        // Its size.
        let size = try FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int ?? .max
        // Under the target.
        #expect(size <= target)
        // A JPEG.
        #expect(output.pathExtension == "jpg")
    }
}

/// Zip, unzip, PDF merge and GIF writing (FILE-07, FILE-08, FILE-09).
@Suite("Document tools")
struct DocumentToolsTests {
    /// A zip round trip keeps names and contents.
    @Test func zipRoundTrip() async throws {
        // A folder.
        let folder = try TemporaryFolder()
        // Two files.
        let a = try folder.write("a.txt", "alpha")
        // Second.
        let b = try folder.write("b.txt", "beta")
        // Zip both.
        let archive = try await ArchiveTools.zip([a, b], in: folder.url)
        // Named Archive.zip.
        #expect(archive.lastPathComponent == "Archive.zip")
        // Unzip.
        let output = try await ArchiveTools.unzip(archive, in: folder.url)
        // Both files back.
        #expect(try String(contentsOf: output.appending(path: "a.txt"), encoding: .utf8) == "alpha")
        // Second.
        #expect(try String(contentsOf: output.appending(path: "b.txt"), encoding: .utf8) == "beta")
    }

    /// Entries that would land outside the folder are refused.
    @Test func unsafeEntries() {
        // Mixed names.
        let names = ["ok/file.txt", "../evil", "/etc/passwd", "a/../../b", "fine..txt", "~/x", "a\\..\\b"]
        // The unsafe ones.
        #expect(ArchiveTools.unsafeEntries(names) == ["../evil", "/etc/passwd", "a/../../b", "~/x", "a\\..\\b"])
    }

    /// Makes a PDF with `pages` pages.
    /// - Parameters:
    ///   - pages: The count.
    ///   - url: Where.
    static func makePDF(pages: Int, at url: URL) throws {
        // Letter size.
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        // The context.
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, nil))
        // Each page.
        for _ in 0..<pages {
            // Begin.
            context.beginPDFPage(nil)
            // A mark.
            context.fill(CGRect(x: 10, y: 10, width: 20, height: 20))
            // End.
            context.endPDFPage()
        }
        // Finish.
        context.closePDF()
    }

    /// Merging appends every page in order.
    @Test func mergesPDFs() throws {
        // A folder.
        let folder = try TemporaryFolder()
        // One page.
        let one = folder.url.appending(path: "one.pdf")
        // Make it.
        try Self.makePDF(pages: 1, at: one)
        // Two pages.
        let two = folder.url.appending(path: "two.pdf")
        // Make it.
        try Self.makePDF(pages: 2, at: two)
        // Merge.
        let merged = try PDFMerger.merge([one, two], in: folder.url)
        // Three pages.
        let document = try #require(CGPDFDocument(merged as CFURL))
        // Count.
        #expect(document.numberOfPages == 3)
    }

    /// GIFs hold every frame and loop.
    @Test func writesGIF() throws {
        // A folder.
        let folder = try TemporaryFolder()
        // Three frames.
        var frames: [CGImage] = []
        // Each.
        for shade in [0.2, 0.5, 0.8] {
            // A small context.
            let context = try #require(
                CGContext(
                    data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // A gray.
            context.setFillColor(gray: shade, alpha: 1)
            // Fill.
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            // Keep it.
            frames.append(try #require(context.makeImage()))
        }
        // The file.
        let url = folder.url.appending(path: "clip.gif")
        // Write.
        try GIFMaker.write(frames, delay: 0.1, to: url)
        // Read back.
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        // Three frames.
        #expect(CGImageSourceGetCount(source) == 3)
    }
}

/// Recognizing AirDrop arrivals (FILE-02).
@Suite("AirDrop")
struct AirDropTests {
    /// The agent is the third quarantine field.
    @Test func quarantineAgent() {
        // AirDrop.
        #expect(AirDrop.agent(fromQuarantine: "0083;6575a1b2;sharingd;1F0A") == "sharingd")
        // A browser.
        #expect(AirDrop.agent(fromQuarantine: "0081;6575a1b2;Safari;") == "Safari")
        // Malformed.
        #expect(AirDrop.agent(fromQuarantine: "0081") == nil)
        // AirDrop agents.
        #expect(AirDrop.isAirDropAgent("sharingd"))
        // Others aren't.
        #expect(!AirDrop.isAirDropAgent("Safari"))
    }
}

/// LocalSend protocol v2 parsing and a loopback-only server (FILE-03). Nothing leaves 127.0.0.1.
@Suite("LocalSend", .serialized)
struct LocalSendTests {
    /// Senders can't choose where files land.
    @Test func safeNames() {
        // Folders dropped.
        #expect(LocalSend.safeFileName("../../etc/passwd") == "passwd")
        // Windows separators.
        #expect(LocalSend.safeFileName("C:\\\\Users\\\\x.txt") == "x.txt")
        // Dots only.
        #expect(LocalSend.safeFileName("..") == "Received file")
        // Plain names kept.
        #expect(LocalSend.safeFileName("Photo 1.jpg") == "Photo 1.jpg")
    }

    /// Request heads parse with their query and headers.
    @Test func parsesHeads() throws {
        // A head.
        let text = "POST /api/localsend/v2/upload?sessionId=s&fileId=f&token=t HTTP/1.1\r\nContent-Length: 5\r\nHost: x"
        // Parse.
        let head = try #require(HTTPRequestHead.parse(Data(text.utf8)))
        // Method.
        #expect(head.method == "POST")
        // Path.
        #expect(head.path == "/api/localsend/v2/upload")
        // Query.
        #expect(head.query == ["sessionId": "s", "fileId": "f", "token": "t"])
        // Length.
        #expect(head.contentLength == 5)
        // Garbage.
        #expect(HTTPRequestHead.parse(Data("hello".utf8)) == nil)
    }

    /// Records what the server hands on.
    actor Received {
        /// Files and senders.
        var files: [(URL, String)] = []
        /// Offers asked about.
        var offers: [LocalSendOffer] = []
        /// Adds a file.
        /// - Parameters:
        ///   - url: The file.
        ///   - alias: The sender.
        func add(_ url: URL, _ alias: String) {
            // Store.
            files.append((url, alias))
        }
        /// Adds an offer.
        /// - Parameter offer: The offer.
        func ask(_ offer: LocalSendOffer) {
            // Store.
            offers.append(offer)
        }
    }

    /// A server on loopback that accepts or declines everything.
    /// - Parameters:
    ///   - staging: Where files go.
    ///   - accept: The answer.
    ///   - received: Where results go.
    static func makeServer(staging: URL, accept: Bool, received: Received) -> LocalSendServer {
        // Our description.
        let device = LocalSendDevice(
            alias: "Test Mac", version: LocalSend.version, deviceModel: "Mac", deviceType: "desktop",
            fingerprint: "test", port: nil, protocol: "http", download: false)
        // Loopback, any free port.
        return LocalSendServer(
            device: device, staging: staging, bindHost: "127.0.0.1", port: 0, logger: Logger(),
            decide: { offer in
                // Record and answer.
                await received.ask(offer)
                // The answer.
                return accept
            },
            onReceived: { url, alias in
                // Record.
                await received.add(url, alias)
            })
    }

    /// Sends a request to the loopback server.
    /// - Parameters:
    ///   - port: The server's port.
    ///   - path: The API path with query.
    ///   - method: GET or POST.
    ///   - body: The body.
    static func request(
        port: UInt16, _ path: String, method: String = "POST", body: Data = Data()
    ) async throws -> (Int, Data) {
        // The URL.
        let url = try #require(URL(string: "http://127.0.0.1:\(port)/api/localsend/v2/\(path)"))
        // The request.
        var request = URLRequest(url: url)
        // Method.
        request.httpMethod = method
        // Body.
        if method == "POST" { request.httpBody = body }
        // A session without caches or cookies.
        let session = URLSession(configuration: .ephemeral)
        // Send.
        let (data, response) = try await session.data(for: request)
        // Status and body.
        return ((response as? HTTPURLResponse)?.statusCode ?? 0, data)
    }

    /// The prepare-upload body for one file.
    /// - Parameters:
    ///   - name: The file name.
    ///   - size: Its size.
    static func prepareBody(name: String, size: Int64) throws -> Data {
        // The sender.
        let sender = LocalSendDevice(
            alias: "Phone", version: "2.1", deviceModel: "Pixel", deviceType: "mobile", fingerprint: "phone",
            port: 53317, protocol: "http", download: false)
        // The request.
        let request = LocalSendPrepareRequest(
            info: sender,
            files: ["f1": LocalSendFile(id: "f1", fileName: name, size: size, fileType: "text/plain", sha256: nil)])
        // Encode.
        return try JSONEncoder().encode(request)
    }

    /// An accepted transfer lands in staging with a safe name; wrong tokens, second sessions and
    /// oversized bodies are refused.
    @Test func acceptsAndReceives() async throws {
        // Staging.
        let staging = try TemporaryFolder()
        // Results.
        let received = Received()
        // The server.
        let server = Self.makeServer(staging: staging.url, accept: true, received: received)
        // Start.
        let port = try await server.start()
        // Info.
        let (infoStatus, infoBody) = try await Self.request(port: port, "info", method: "GET")
        // OK.
        #expect(infoStatus == 200)
        // Our alias.
        #expect(try JSONDecoder().decode(LocalSendDevice.self, from: infoBody).alias == "Test Mac")
        // Offer a file with a path in its name.
        let (status, body) = try await Self.request(
            port: port, "prepare-upload", body: Self.prepareBody(name: "../secret/hello.txt", size: 5))
        // Accepted.
        #expect(status == 200)
        // Session and token.
        let reply = try JSONDecoder().decode(LocalSendPrepareResponse.self, from: body)
        // The token.
        let token = try #require(reply.files["f1"])
        // The user saw the safe name.
        #expect(await received.offers.first?.fileNames == ["hello.txt"])
        // A second offer while busy.
        let (busy, _) = try await Self.request(
            port: port, "prepare-upload", body: Self.prepareBody(name: "x.txt", size: 1))
        // Conflict.
        #expect(busy == 409)
        // A wrong token.
        let (wrong, _) = try await Self.request(
            port: port, "upload?sessionId=\(reply.sessionId)&fileId=f1&token=nope", body: Data("hello".utf8))
        // Refused.
        #expect(wrong == 403)
        // Longer than offered.
        let (tooLong, _) = try await Self.request(
            port: port, "upload?sessionId=\(reply.sessionId)&fileId=f1&token=\(token)", body: Data("hello!".utf8))
        // Refused.
        #expect(tooLong == 413)
        // The real upload.
        let (uploaded, _) = try await Self.request(
            port: port, "upload?sessionId=\(reply.sessionId)&fileId=f1&token=\(token)", body: Data("hello".utf8))
        // OK.
        #expect(uploaded == 200)
        // Handed on.
        let files = await received.files
        // One file from the phone.
        #expect(files.map(\.1) == ["Phone"])
        // Named safely, inside staging, with the bytes.
        let file = try #require(files.first?.0)
        // The name.
        #expect(file.lastPathComponent == "hello.txt")
        // Inside staging.
        #expect(ShelfStore.isInside(file, root: staging.url))
        // The contents.
        #expect(try String(contentsOf: file, encoding: .utf8) == "hello")
        // The session closed: a new offer is welcome.
        let (again, _) = try await Self.request(
            port: port, "prepare-upload", body: Self.prepareBody(name: "y.txt", size: 1))
        // Accepted.
        #expect(again == 200)
        // Stop.
        await server.stop()
    }

    /// Declined offers get 403 and nothing is written.
    @Test func declines() async throws {
        // Staging.
        let staging = try TemporaryFolder()
        // Results.
        let received = Received()
        // A server that says no.
        let server = Self.makeServer(staging: staging.url, accept: false, received: received)
        // Start.
        let port = try await server.start()
        // Offer.
        let (status, _) = try await Self.request(
            port: port, "prepare-upload", body: Self.prepareBody(name: "a.txt", size: 1))
        // Forbidden.
        #expect(status == 403)
        // Nothing in staging.
        #expect(try FileManager.default.contentsOfDirectory(atPath: staging.url.path).isEmpty)
        // Unknown paths.
        let (missing, _) = try await Self.request(port: port, "nothing", method: "GET")
        // Not found.
        #expect(missing == 404)
        // Stop.
        await server.stop()
    }
}

/// Screenshot recognition and the shelf's selection rules (FILE-01, FILE-04).
@Suite("Shelf model")
@MainActor
struct ShelfModelTests {
    /// Screenshot names from macOS and common tools count; other images and temporary files don't.
    @Test func screenshots() {
        // macOS.
        #expect(ScreenshotDetector.looksLikeScreenshot(name: "Screenshot 2026-12-11 at 10.00.00.png"))
        // CleanShot.
        #expect(ScreenshotDetector.looksLikeScreenshot(name: "CleanShot 2026-12-11 at 10.00.00@2x.png"))
        // Not an image.
        #expect(!ScreenshotDetector.looksLikeScreenshot(name: "Screenshot notes.txt"))
        // Another image.
        #expect(!ScreenshotDetector.looksLikeScreenshot(name: "holiday.jpg"))
        // Unfinished download.
        #expect(ScreenshotDetector.isTemporary("movie.mp4.crdownload"))
        // Hidden.
        #expect(ScreenshotDetector.isTemporary(".DS_Store"))
        // Normal.
        #expect(!ScreenshotDetector.isTemporary("report.pdf"))
    }

    /// Makes an item.
    /// - Parameter name: Its name.
    static func item(_ name: String) -> ShelfItem {
        // A plain dropped file.
        ShelfItem(
            id: UUID(), name: name, relativePath: "x/\(name)", originalPath: nil, addedAt: Date(), source: .dropped)
    }

    /// Click, ⌘-click and ⇧-click select like Finder; actions use the selection when it holds the item.
    @Test func selection() {
        // The model.
        let model = ShelfModel()
        // Four items.
        let items = ["a", "b", "c", "d"].map(Self.item)
        // Shown.
        model.items = items
        // Click b.
        model.click(items[1], command: false, shift: false)
        // Just b.
        #expect(model.selection == [items[1].id])
        // ⇧-click d.
        model.click(items[3], command: false, shift: true)
        // b to d.
        #expect(model.selection == Set(items[1...3].map(\.id)))
        // ⌘-click c.
        model.click(items[2], command: true, shift: false)
        // c out.
        #expect(model.selection == [items[1].id, items[3].id])
        // Acting on d acts on b and d, in order.
        #expect(model.targets(for: items[3]).map(\.name) == ["b", "d"])
        // Acting on a (unselected) acts on a alone.
        #expect(model.targets(for: items[0]).map(\.name) == ["a"])
    }
}

/// Download names, totals and the activity's model (FILE-11).
@Suite("Downloads")
@MainActor
struct DownloadsTests {
    /// Browser temporary extensions are dropped from names.
    @Test func names() {
        // Safari.
        #expect(DownloadMath.displayName(for: URL(fileURLWithPath: "/d/file.zip.download")) == "file.zip")
        // Chrome.
        #expect(DownloadMath.displayName(for: URL(fileURLWithPath: "/d/movie.mp4.crdownload")) == "movie.mp4")
        // Finished files keep theirs.
        #expect(DownloadMath.displayName(for: URL(fileURLWithPath: "/d/notes.pdf")) == "notes.pdf")
    }

    /// Several downloads combine by bytes when every total is known, else by average.
    @Test func overall() {
        // 10 of 100 and 90 of 100.
        let known = [
            DownloadEntry(id: UUID(), name: "a", fraction: 0.1, completedBytes: 10, totalBytes: 100),
            DownloadEntry(id: UUID(), name: "b", fraction: 0.9, completedBytes: 90, totalBytes: 100),
        ]
        // Half.
        #expect(DownloadMath.overallFraction(known) == 0.5)
        // One unknown total.
        let mixed = [known[0], DownloadEntry(id: UUID(), name: "c", fraction: nil, completedBytes: 5, totalBytes: 0)]
        // The known fraction alone.
        #expect(DownloadMath.overallFraction(mixed) == 0.1)
        // Nothing.
        #expect(DownloadMath.overallFraction([]) == nil)
    }

    /// Updates are limited to two a second, except the last.
    @Test func throttle() {
        // Now.
        let now = Date()
        // First update.
        #expect(DownloadMath.shouldSend(fraction: 0.1, last: nil, now: now))
        // Too soon.
        #expect(!DownloadMath.shouldSend(fraction: 0.2, last: now, now: now.addingTimeInterval(0.2)))
        // Later.
        #expect(DownloadMath.shouldSend(fraction: 0.2, last: now, now: now.addingTimeInterval(0.6)))
        // The end always.
        #expect(DownloadMath.shouldSend(fraction: 1, last: now, now: now))
    }

    /// The model adds, updates and removes, and names finished files.
    @Test func model() {
        // The model.
        let model = DownloadsModel()
        // A download.
        let id = UUID()
        // Started.
        model.apply(.started(DownloadEntry(id: id, name: "a.zip", fraction: 0, completedBytes: 0, totalBytes: 10)))
        // Progressed.
        model.apply(.progressed(id: id, fraction: 0.5, completedBytes: 5, totalBytes: 10))
        // Halfway.
        #expect(model.overall == 0.5)
        // Finished.
        #expect(model.apply(.ended(id: id, name: "a.zip", finished: true)) == "a.zip")
        // Gone.
        #expect(model.entries.isEmpty)
        // A cancelled one says nothing.
        model.apply(.started(DownloadEntry(id: id, name: "b", fraction: nil, completedBytes: 0, totalBytes: 0)))
        // Ended without finishing.
        #expect(model.apply(.ended(id: id, name: "b", finished: false)) == nil)
    }
}

/// Drive descriptions and installing from disk images (FILE-12). Never touches real drives.
@Suite("Drives")
struct DrivesTests {
    /// A description with the given values.
    /// - Parameters:
    ///   - path: The mount point.
    ///   - builtIn: Built in.
    ///   - model: The device model.
    static func description(path: String?, builtIn: Bool, model: String = "USB Stick") -> [String: Any] {
        // The values.
        var values: [String: Any] = [
            kDADiskDescriptionVolumeNameKey as String: "Stick",
            kDADiskDescriptionDeviceInternalKey as String: builtIn,
            kDADiskDescriptionMediaEjectableKey as String: true,
            kDADiskDescriptionDeviceModelKey as String: model,
            kDADiskDescriptionMediaSizeKey as String: NSNumber(value: 64_000_000_000),
        ]
        // The mount point.
        if let path { values[kDADiskDescriptionVolumePathKey as String] = URL(fileURLWithPath: path) }
        // Done.
        return values
    }

    /// External drives and disk images show; internal, unmounted and system volumes don't.
    @Test func filter() {
        // A USB stick.
        let stick = DriveInfo(bsdName: "disk4s1", description: Self.description(path: "/Volumes/Stick", builtIn: false))
        // Shown.
        #expect(stick.isUserDrive)
        // Its name.
        #expect(stick.name == "Stick")
        // Its size.
        #expect(stick.totalBytes == 64_000_000_000)
        // A disk image.
        let image = DriveInfo(
            bsdName: "disk5s1",
            description: Self.description(path: "/Volumes/App", builtIn: true, model: "Disk Image"))
        // Recognized.
        #expect(image.isDiskImage)
        // Shown.
        #expect(image.isUserDrive)
        // The startup disk.
        #expect(!DriveInfo(bsdName: "disk3s1", description: Self.description(path: "/", builtIn: true)).isUserDrive)
        // An internal data volume under /Volumes.
        #expect(
            !DriveInfo(bsdName: "disk3s5", description: Self.description(path: "/Volumes/Data", builtIn: true))
                .isUserDrive)
        // Not mounted.
        #expect(!DriveInfo(bsdName: "disk4s2", description: Self.description(path: nil, builtIn: false)).isUserDrive)
    }

    /// Only top-level apps are offered; installing copies, refuses running apps and trashes old copies.
    @Test func installer() throws {
        // A fake image.
        let volume = try TemporaryFolder()
        // A fake Applications folder.
        let applications = try TemporaryFolder()
        // An app at the top.
        try FileManager.default.createDirectory(
            at: volume.url.appending(path: "Tool.app/Contents"), withIntermediateDirectories: true)
        // Its marker.
        try volume.write("Tool.app/Contents/marker", "v2")
        // An app inside a folder (not offered).
        try FileManager.default.createDirectory(
            at: volume.url.appending(path: "Extras/Other.app"), withIntermediateDirectories: true)
        // The usual link to Applications.
        try FileManager.default.createSymbolicLink(
            at: volume.url.appending(path: "Applications"), withDestinationURL: applications.url)
        // Offered.
        let apps = DiskImageInstaller.installableApps(in: volume.url)
        // Just Tool.
        #expect(apps.map(\.lastPathComponent) == ["Tool.app"])
        // Install.
        let installed = try DiskImageInstaller.install(apps[0], into: applications.url) { _ in false }
        // Copied.
        #expect(try String(contentsOf: installed.appending(path: "Contents/marker"), encoding: .utf8) == "v2")
        // The image keeps its copy.
        #expect(FileManager.default.fileExists(atPath: apps[0].path))
        // A running copy is never replaced.
        #expect(throws: DiskImageInstaller.InstallError.running) {
            // Install again while "running".
            try DiskImageInstaller.install(apps[0], into: applications.url) { _ in true }
        }
    }

    /// Free space reads naturally.
    @Test @MainActor func spaceText() {
        // A drive.
        var info = DriveInfo(bsdName: "disk4s1", description: Self.description(path: "/Volumes/Stick", builtIn: false))
        // Free space.
        info.freeBytes = 12_000_000_000
        // Both numbers.
        #expect(DriveCard.spaceText(info).contains("free of"))
    }
}
