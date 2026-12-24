import CoreGraphics
import Foundation
import NotchKit
// Settings that leave no files behind.
import NotchTestSupport
import SystemBridge
import Testing

@testable import Screenshots

/// Test pictures: each row a different color, so rows can be told apart.
enum TestPictures {
    /// A picture whose row `i` has a color made from `i`, optionally with a fixed header.
    /// - Parameters:
    ///   - width: Pixels across.
    ///   - height: Rows.
    ///   - start: The first row's number.
    ///   - header: Rows at the top drawn in one fixed color.
    static func rows(width: Int, height: Int, start: Int = 0, header: Int = 0) -> CGImage? {
        // Four bytes a pixel.
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        // Each row.
        for row in 0..<height {
            // Its number on the page.
            let number = start + row
            // A header row is gray; others get their own color.
            let color: (UInt8, UInt8, UInt8) =
                row < header
                ? (128, 128, 128) : (UInt8(number & 0xFF), UInt8((number >> 8) & 0xFF), UInt8((number * 31) & 0xFF))
            // Each pixel in it.
            for column in 0..<width {
                // Its first byte.
                let index = (row * width + column) * 4
                // Red.
                bytes[index] = color.0
                // Green.
                bytes[index + 1] = color.1
                // Blue.
                bytes[index + 2] = color.2
            }
        }
        // As a picture.
        return image(bytes, width: width, height: height)
    }

    /// One solid color.
    /// - Parameters:
    ///   - width: Pixels across.
    ///   - height: Rows.
    ///   - gray: The gray level.
    static func solid(width: Int, height: Int, gray: UInt8) -> CGImage? {
        // Every byte the same, alpha opaque.
        var bytes = [UInt8](repeating: gray, count: width * height * 4)
        // Opaque alpha.
        for index in stride(from: 3, to: bytes.count, by: 4) { bytes[index] = 255 }
        // As a picture.
        return image(bytes, width: width, height: height)
    }

    /// Bytes as an RGBA picture.
    /// - Parameters:
    ///   - bytes: RGBA bytes, top row first.
    ///   - width: Pixels across.
    ///   - height: Rows.
    static func image(_ bytes: [UInt8], width: Int, height: Int) -> CGImage? {
        // The bytes as data.
        guard let provider = CGDataProvider(data: Data(bytes) as CFData) else { return nil }
        // The picture.
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// A pixel's RGBA bytes.
    /// - Parameters:
    ///   - image: The picture.
    ///   - x: Column.
    ///   - y: Row from the top.
    static func pixel(_ image: CGImage, x: Int, y: Int) -> [UInt8] {
        // All of its bytes.
        let bytes = ScrollStitcher.rgba(image) ?? []
        // The pixel's first byte.
        let index = (y * image.width + x) * 4
        // Its four bytes.
        return Array(bytes[index..<(index + 4)])
    }
}

/// Markup, stitching and the capture flow.
@MainActor
@Suite("Screenshots")
struct ScreenshotsTests {
    /// Redaction leaves only solid black, even where a highlight is drawn on top; nothing underneath survives.
    @Test func redactionRemovesPixels() throws {
        // A picture with a different color in every row.
        let image = try #require(TestPictures.rows(width: 120, height: 80))
        // A redaction with a highlight over part of it.
        var document = MarkupDocument(image: image)
        // The redaction.
        document.items = [
            .redaction(CGRect(x: 10, y: 10, width: 50, height: 30)),
            .highlight(CGRect(x: 0, y: 0, width: 20, height: 20), color: .yellow),
        ]
        // Rendered.
        let output = try #require(MarkupRenderer.render(document))
        // Every pixel inside the redaction that the highlight doesn't reach is pure opaque black.
        for y in 20..<40 {
            // Each column.
            for x in 20..<60 {
                // Black and opaque.
                #expect(TestPictures.pixel(output, x: x, y: y) == [0, 0, 0, 255])
            }
        }
        // Under the highlight the redacted pixels stay black (multiply over black is black).
        #expect(TestPictures.pixel(output, x: 12, y: 12) == [0, 0, 0, 255])
        // Outside it, the original row color is untouched.
        #expect(TestPictures.pixel(output, x: 100, y: 70) == TestPictures.pixel(image, x: 100, y: 70))
    }

    /// A frame adds padding on every side; marks and a watermark change pixels.
    @Test func frameAndMarks() throws {
        // A gray picture.
        let image = try #require(TestPictures.solid(width: 200, height: 100, gray: 200))
        // Framed with padding 30.
        var document = MarkupDocument(image: image)
        // A background.
        document.frame = MarkupFrame(background: .dusk, padding: 30, cornerRadius: 8, shadow: true)
        // Rendered.
        let framed = try #require(MarkupRenderer.render(document))
        // 30 more on each side.
        #expect(framed.width == 260 && framed.height == 160)
        // A box changes the pixels it covers.
        var boxed = MarkupDocument(image: image)
        // A red box.
        boxed.items = [.box(CGRect(x: 10, y: 10, width: 50, height: 50), color: .red, width: 4)]
        // Rendered.
        let withBox = try #require(MarkupRenderer.render(boxed))
        // The box's left edge is red.
        #expect(
            TestPictures.pixel(withBox, x: 11, y: 30)[0] > 200 && TestPictures.pixel(withBox, x: 11, y: 30)[1] < 100)
        // Text and a watermark draw something.
        var marked = MarkupDocument(image: image)
        // Text.
        marked.items = [.text("Hello", at: CGPoint(x: 10, y: 10), color: .black, size: 30)]
        // A watermark.
        marked.watermark = Watermark(
            content: .text("BNO"), position: .bottomTrailing, size: 0.3, opacity: 1, rotation: 0)
        // Rendered.
        let withText = try #require(MarkupRenderer.render(marked))
        // Some pixel differs from plain gray.
        let changed = (try #require(ScrollStitcher.rgba(withText))) != (try #require(ScrollStitcher.rgba(image)))
        // Drawn.
        #expect(changed)
        // Tiny slips aren't kept.
        #expect(MarkupEditorState.isTooSmall(.box(CGRect(x: 0, y: 0, width: 2, height: 30), color: .red, width: 2)))
    }

    /// Frames scrolled by known amounts stitch back into the page.
    @Test func stitchesScrolledFrames() throws {
        // A 40-by-500 page.
        let page = try #require(TestPictures.rows(width: 40, height: 500))
        // The first 100 rows.
        let firstFrame = try #require(page.cropping(to: CGRect(x: 0, y: 0, width: 40, height: 100)))
        // The stitcher starts with them.
        var stitcher = try #require(ScrollStitcher(first: firstFrame))
        // Scrolled by 60, 60, 70 and to the end.
        for offset in [60, 120, 190, 260, 330, 400] {
            // The frame at that offset.
            let frame = try #require(page.cropping(to: CGRect(x: 0, y: offset, width: 40, height: 100)))
            // Each adds the rows that came into view.
            #expect(stitcher.add(frame) != .lost)
        }
        // The same frame again.
        let lastFrame = try #require(page.cropping(to: CGRect(x: 0, y: 400, width: 40, height: 100)))
        // The end.
        #expect(stitcher.add(lastFrame) == .unchanged)
        // The whole page.
        #expect(stitcher.height == 500)
        // The stitched picture.
        let stitched = try #require(stitcher.image())
        // Pixel for pixel.
        #expect(ScrollStitcher.rgba(stitched) == ScrollStitcher.rgba(page))
    }

    /// A header that stays put doesn't stop the match; a blank page can't be placed.
    @Test func stickyHeaderAndBlankPages() throws {
        // Two frames 50 rows apart, each with the same 20-row header.
        let first = try #require(TestPictures.rows(width: 40, height: 120, start: 0, header: 20))
        // The next one.
        let second = try #require(TestPictures.rows(width: 40, height: 120, start: 50, header: 20))
        // Their fingerprints.
        let previous = ScrollStitcher.fingerprints(try #require(ScrollStitcher.rgba(first)), width: 40, height: 120)
        // The later one.
        let next = ScrollStitcher.fingerprints(try #require(ScrollStitcher.rgba(second)), width: 40, height: 120)
        // Moved by 50.
        #expect(ScrollStitcher.offset(previous: previous, next: next) == 50)
        // A blank frame.
        let white = try #require(TestPictures.solid(width: 40, height: 120, gray: 255))
        // Its fingerprints.
        let blank = ScrollStitcher.fingerprints(try #require(ScrollStitcher.rgba(white)), width: 40, height: 120)
        // Can't be placed.
        #expect(ScrollStitcher.offset(previous: blank, next: blank) == nil)
    }

    /// An area capture is saved with the pattern's name, listed, and never touches the screen.
    @Test func capturesAndSaves() async throws {
        // A world with a temp folder.
        let (feature, folder, log) = try make()
        // Started.
        try await feature.start()
        // Take one.
        await feature.runCapture(.area)
        // The picker was asked for an area.
        #expect(log.picks == [.area])
        // One file, named by the pattern.
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        // The name.
        #expect(files == ["Shot 1.png"])
        // Listed.
        #expect(feature.model.recent.count == 1)
        // A real PNG of the captured size.
        #expect(ImageFiles.load(folder.appendingPathComponent("Shot 1.png"))?.width == 30)
        // Stopped cleanly.
        await feature.stop()
    }

    /// Without Screen Recording, nothing is picked or captured and the tab says why.
    @Test func withoutPermission() async throws {
        // Not allowed.
        let (feature, folder, log) = try make(allowed: false)
        // Started.
        try await feature.start()
        // Try.
        await feature.runCapture(.area)
        // No picker.
        #expect(log.picks.isEmpty)
        // No file.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
        // The tab knows.
        #expect(!feature.model.allowed && feature.model.problem != nil)
        // Stopped.
        await feature.stop()
    }

    /// Other apps are asked through their URL schemes; a missing app is reported.
    @Test func otherApps() async throws {
        // A world.
        let (feature, _, log) = try make()
        // Started.
        try await feature.start()
        // CleanShot X.
        feature.context.settings.set(ScreenshotEngine.cleanShot.rawValue, for: ScreenshotsSettings.engine)
        // A window capture.
        await feature.runCapture(.window)
        // Its command.
        #expect(log.opened.map(\.absoluteString) == ["cleanshot://capture-window"])
        // Shottr's scrolling command.
        #expect(ScreenshotEngine.shottr.url(for: .scrolling)?.absoluteString == "shottr://grab/scrolling")
        // Not installed.
        log.canOpen = false
        // Try again.
        await feature.runCapture(.screen)
        // Reported.
        #expect(feature.model.problem?.contains("CleanShot X") == true)
        // Never our own picker.
        #expect(log.picks.isEmpty)
        // Stopped.
        await feature.stop()
    }

    /// A scrolling capture scrolls until the page stops moving and saves the stitched page.
    @Test func scrollingCapture() async throws {
        // A 30-by-400 page seen through a 100-row area.
        let page = try #require(TestPictures.rows(width: 30, height: 400))
        // Where the page is scrolled to.
        let scroller = PageScroller()
        // A world that crops the page at the current offset.
        let (feature, folder, _) = try make { _ in
            // The visible part.
            try #require(page.cropping(to: CGRect(x: 0, y: scroller.offset, width: 30, height: 100)))
        } scroll: { _, pixels in
            // Scrolls, stopping at the end.
            scroller.offset = min(300, scroller.offset + pixels)
            // Allowed.
            return true
        }
        // Started.
        try await feature.start()
        // Scroll and stitch.
        await feature.runCapture(.scrolling)
        // One file.
        let file = folder.appendingPathComponent("Shot 1.png")
        // The whole page.
        #expect(ImageFiles.load(file)?.height == 400)
        // Stopped.
        await feature.stop()
    }

    /// Builds the feature with stand-ins.
    /// - Parameters:
    ///   - allowed: Whether Screen Recording counts as granted.
    ///   - area: Makes the captured picture.
    ///   - scroll: Scrolls.
    private func make(
        allowed: Bool = true,
        area: @escaping @Sendable (CGRect) throws -> CGImage = { _ in
            // A small gray picture.
            guard let image = TestPictures.solid(width: 30, height: 20, gray: 90) else {
                throw ScreenshotError.nothingToCapture
            }
            // It.
            return image
        },
        scroll: @escaping @MainActor (CGPoint, Int) -> Bool = { _, _ in true }
    ) throws -> (ScreenshotsFeature, URL, CaptureLog) {
        // A fresh folder.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        // Made.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Settings of its own.
        let settings = SettingsStore(defaults: MemoryDefaults())
        // Saved there.
        settings.set(folder.path, for: CaptureSettings.folder)
        // A fixed name.
        settings.set("Shot {n}", for: CaptureSettings.screenshotPattern)
        // No preview panel in tests.
        settings.set(CapturePreviewPlacement.none.rawValue, for: CaptureSettings.preview)
        // What happened.
        let log = CaptureLog()
        // The context.
        let context = FeatureContext(
            featureID: ScreenshotsFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry())
        // The stand-ins.
        let environment = ScreenshotsEnvironment(
            capturer: MemoryScreenCapturer(allowed: allowed, areaImage: area),
            pick: { mode, _ in
                // Logged.
                log.picks.append(mode)
                // Always a 30-by-100 area.
                return .area(CGRect(x: 0, y: 0, width: 30, height: 100))
            },
            openURL: { url in
                // Logged.
                log.opened.append(url)
                // As set.
                return log.canOpen
            },
            scroll: scroll, now: { Date(timeIntervalSince1970: 0) }, frontApp: { "Test" },
            recentFile: FeatureDataFile(
                feature: ScreenshotsFeature.id, name: "recent.json",
                directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)),
            scrollDelay: .milliseconds(1))
        // Built.
        return (ScreenshotsFeature(context: context, environment: environment), folder, log)
    }
}

/// What the stand-ins saw.
@MainActor
final class CaptureLog {
    /// Picker modes asked for.
    var picks: [CapturePickerMode] = []
    /// URLs opened.
    var opened: [URL] = []
    /// Whether opening works.
    var canOpen = true
}

/// A page's scroll position, shared with the capture stand-in.
final class PageScroller: @unchecked Sendable {
    /// Guards the offset.
    private let lock = NSLock()
    /// The offset in rows.
    private var stored = 0

    /// The offset in rows.
    var offset: Int {
        // Read under the lock.
        get { lock.withLock { stored } }
        // Written under the lock.
        set { lock.withLock { stored = newValue } }
    }
}
