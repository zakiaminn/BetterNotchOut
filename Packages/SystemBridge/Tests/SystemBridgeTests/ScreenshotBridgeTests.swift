import CoreGraphics
import Foundation
import Testing

@testable import SystemBridge

/// Choosing the display for a capture, and the test capturer.
@Suite("Screenshots")
struct ScreenshotBridgeTests {
    /// The display under the center wins; otherwise the biggest overlap; none when off screen.
    @Test func displayChoice() {
        // Two side-by-side displays.
        let displays: [(Int, CGRect)] = [
            (1, CGRect(x: 0, y: 0, width: 1000, height: 800)), (2, CGRect(x: 1000, y: 0, width: 1000, height: 800)),
        ]
        // Centered on the second.
        #expect(
            ScreenCaptureKitCapturer.display(for: CGRect(x: 900, y: 100, width: 400, height: 100), in: displays) == 2)
        // Center in a gap below both, but overlapping the first more.
        #expect(ScreenCaptureKitCapturer.display(for: CGRect(x: 0, y: 700, width: 900, height: 400), in: displays) == 1)
        // Nowhere near.
        #expect(
            ScreenCaptureKitCapturer.display(for: CGRect(x: 5000, y: 5000, width: 10, height: 10), in: displays) == nil)
    }

    /// The memory capturer refuses like the real one and hands out the test's pictures.
    @Test func memoryCapturer() async throws {
        // A one-pixel picture.
        let context = CGContext(
            data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        // Its image.
        let image = try #require(context?.makeImage())
        // Allowed.
        let capturer = MemoryScreenCapturer { _ in image }
        // Gives the picture.
        #expect(try await capturer.capture(area: CGRect(x: 0, y: 0, width: 1, height: 1)).width == 1)
        // Not allowed.
        let refused = MemoryScreenCapturer(allowed: false) { _ in image }
        // Refuses.
        await #expect(throws: ScreenshotError.notAllowed) { try await refused.capture(area: .zero) }
    }
}
