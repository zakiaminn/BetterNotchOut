import CoreGraphics
import Foundation
import NotchKit
import NotchUI
import SwiftUI
import SystemBridge

/// Joins frames of scrolled content into one tall picture. Each new frame is matched against the last by
/// row fingerprints; only rows that stand out (not blank margins) count, and the right edge is ignored so a
/// moving scroll bar doesn't spoil the match. The rows that scrolled into view are added at the bottom.
struct ScrollStitcher {
    /// What adding a frame did.
    enum Step: Equatable {
        /// New rows were added.
        case added(Int)
        /// The frame matches the last one: the content didn't move (the end of the page).
        case unchanged
        /// No overlap could be found (the content jumped or changed).
        case lost
        /// The picture reached its size limit.
        case full
    }

    /// The frames' width in pixels.
    let width: Int
    /// The frames' height in pixels.
    let frameHeight: Int
    /// Bytes per row (RGBA).
    private let rowBytes: Int
    /// The stitched pixels so far, top to bottom.
    private(set) var pixels: [UInt8]
    /// The last frame's row fingerprints.
    private var lastRows: [UInt64]
    /// The most rows the picture may have.
    let maxRows: Int

    /// The stitched height in pixels.
    var height: Int {
        // Bytes over a row's bytes.
        pixels.count / rowBytes
    }

    /// Starts with the first frame.
    /// - Parameters:
    ///   - first: The first frame.
    ///   - maxBytes: A memory cap for the stitched picture (200 MB by default).
    init?(first: CGImage, maxBytes: Int = 200_000_000) {
        // Its pixels.
        guard let rows = Self.rgba(first) else { return nil }
        // The width.
        width = first.width
        // The height.
        frameHeight = first.height
        // Four bytes a pixel.
        rowBytes = first.width * 4
        // At least the first frame fits.
        maxRows = max(first.height, maxBytes / max(rowBytes, 1))
        // The picture so far.
        pixels = rows
        // Its fingerprints.
        lastRows = Self.fingerprints(rows, width: first.width, height: first.height)
    }

    /// Adds a frame taken after scrolling.
    /// - Parameter frame: The new frame (same size as the first).
    mutating func add(_ frame: CGImage) -> Step {
        // A different size can't be matched.
        guard frame.width == width, frame.height == frameHeight, let rows = Self.rgba(frame) else { return .lost }
        // Its fingerprints.
        let next = Self.fingerprints(rows, width: width, height: frameHeight)
        // Identical: nothing moved.
        if next == lastRows { return .unchanged }
        // How far it moved.
        guard let offset = Self.offset(previous: lastRows, next: next), offset > 0 else { return .lost }
        // Only what fits under the cap.
        let added = min(offset, maxRows - height)
        // Full.
        guard added > 0 else { return .full }
        // The rows that scrolled into view, at the bottom of the new frame.
        pixels.append(contentsOf: rows[((frameHeight - added) * rowBytes)...])
        // Matched against next time.
        lastRows = next
        // Done.
        return added < offset ? .full : .added(added)
    }

    /// The stitched picture.
    func image() -> CGImage? {
        // The bytes as data.
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        // An RGBA picture of them.
        return CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: rowBytes,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider,
            decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }

    /// How many rows the content moved up between two frames, or nil without a convincing overlap.
    /// - Parameters:
    ///   - previous: The earlier frame's row fingerprints.
    ///   - next: The later frame's.
    static func offset(previous: [UInt64], next: [UInt64]) -> Int? {
        // Same height.
        let height = next.count
        // Nothing to compare.
        guard height == previous.count, height > 8 else { return nil }
        // How often each fingerprint appears in the new frame.
        var counts: [UInt64: Int] = [:]
        // Count them.
        for row in next { counts[row, default: 0] += 1 }
        // Rows that stand out: their fingerprint appears at most twice (blank margins repeat a lot).
        let distinctive = next.indices.filter { (counts[next[$0]] ?? 0) <= 2 }
        // A page of blank rows can't be placed.
        guard distinctive.count >= 4 else { return nil }
        // At least a tenth of the frame must overlap.
        let minimumOverlap = max(4, height / 10)
        // The best offset and its score.
        var best: (offset: Int, score: Double)?
        // Try each offset.
        for offset in 1...(height - minimumOverlap) {
            // Distinctive rows of the new frame that fall in the overlap.
            var compared = 0
            // Those that match the earlier frame shifted by the offset.
            var matched = 0
            // Each distinctive row.
            for row in distinctive where row < height - offset {
                // One more compared.
                compared += 1
                // The same row, further down in the earlier frame.
                if next[row] == previous[row + offset] { matched += 1 }
            }
            // Too few to judge.
            guard compared >= 4 else { continue }
            // The share that matched.
            let score = Double(matched) / Double(compared)
            // Better than the best so far (ties keep the smaller offset).
            if score > (best?.score ?? 0) { best = (offset, score) }
        }
        // Convincing only when most rows agree.
        guard let best, best.score >= 0.6 else { return nil }
        // That offset.
        return best.offset
    }

    /// A fingerprint per row, ignoring the right 6% where scroll bars move.
    /// - Parameters:
    ///   - pixels: RGBA rows.
    ///   - width: Pixels per row.
    ///   - height: Rows.
    static func fingerprints(_ pixels: [UInt8], width: Int, height: Int) -> [UInt64] {
        // Bytes per row.
        let rowBytes = width * 4
        // The bytes compared: everything left of the scroll bar.
        let used = max(4, Int(Double(width) * 0.94)) * 4
        // One per row.
        return (0..<height).map { row in
            // FNV-1a's starting value.
            var hash: UInt64 = 0xcbf2_9ce4_8422_2325
            // The row's first byte.
            let start = row * rowBytes
            // Each byte.
            for index in start..<(start + min(used, rowBytes)) {
                // Mix it in.
                hash = (hash ^ UInt64(pixels[index])) &* 0x100_0000_01b3
            }
            // The row's fingerprint.
            return hash
        }
    }

    /// A picture's pixels as RGBA bytes, top row first.
    /// - Parameter image: The picture.
    static func rgba(_ image: CGImage) -> [UInt8]? {
        // Its size.
        let width = image.width
        // Its size.
        let height = image.height
        // Room for every pixel.
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        // Draw it into them.
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            // A context over the bytes.
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { return false }
            // Bitmap contexts keep the top row first in memory.
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            // Done.
            return true
        }
        // The bytes, if drawing worked.
        return drawn ? bytes : nil
    }
}

extension ScreenshotsFeature {
    /// The live activity's identifier while a scrolling capture runs.
    static let scrollingActivityID = "screenshots.scrolling"

    /// Scrolls an area step by step, stitching each frame, until the end of the page, a stop, or the size
    /// limit; then saves the result like any screenshot.
    /// - Parameter area: The area in global top-left points.
    func scrollingCapture(_ area: CGRect) async throws {
        // Where the scroll events go.
        let point = CGPoint(x: area.midX, y: area.midY)
        // Posting scroll events needs Accessibility.
        guard environment.scroll(point, 0) else {
            // Say so.
            fail(
                String(
                    localized: "Scrolling captures need Accessibility for BetterNotchOut in System Settings.",
                    bundle: .module))
            // Done.
            return
        }
        // The first frame.
        let first = try await environment.capturer.capture(area: area)
        // The stitcher.
        guard var stitcher = ScrollStitcher(first: first) else { throw ScreenshotError.failed("pixels") }
        // Progress for the tab.
        model.scrollingHeight = stitcher.height
        // Progress beside the notch.
        context.showActivity(Self.scrollingActivity(model: model))
        // The activity goes when this ends.
        defer {
            // Gone.
            context.hideActivity(id: Self.scrollingActivityID)
            // No progress.
            model.scrollingHeight = nil
        }
        // Frames that didn't move in a row.
        var still = 0
        // Up to 80 steps.
        steps: for _ in 0..<80 {
            // Stopped from the tab.
            if Task.isCancelled { break }
            // Two thirds of the area each step, so frames overlap.
            guard environment.scroll(point, max(20, Int(area.height * 2 / 3))) else { break }
            // Let the page draw (cancelling only ends the wait).
            try? await Task.sleep(for: environment.scrollDelay)
            // Stopped during the wait.
            if Task.isCancelled { break }
            // The next frame.
            let frame = try await environment.capturer.capture(area: area)
            // Joined on.
            let step = stitcher.add(frame)
            // Progress.
            model.scrollingHeight = stitcher.height
            // What it means.
            switch step {
            // Keep going.
            case .added: still = 0
            // Maybe still loading; twice in a row means the end of the page.
            case .unchanged:
                // One more still frame.
                still += 1
                // The end.
                if still >= 2 { break steps }
            // Can't go on; keep what's there.
            case .lost, .full: break steps
            }
        }
        // The tall picture.
        guard let image = stitcher.image() else { throw ScreenshotError.failed("stitch") }
        // Saved like any screenshot.
        try await deliver(image)
    }

    /// The activity shown while scrolling: a scroll icon and the height so far; tapping opens the tab.
    /// - Parameter model: The model with the progress.
    static func scrollingActivity(model: ScreenshotsModel) -> LiveActivity {
        // Blue, like the capture tools.
        LiveActivity(
            id: scrollingActivityID, priority: ActivityPriority(rawValue: 700), tabID: "screenshots",
            accent: RGBAColor(red: 0.04, green: 0.52, blue: 1),
            leading: {
                // The scroll icon.
                Image(systemName: "arrow.down.to.line.compact").foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1))
            },
            trailing: {
                // The height so far.
                ScrollingHeight(model: model)
            },
            minimal: {
                // Just the icon.
                Image(systemName: "arrow.down.to.line.compact").foregroundStyle(Color(red: 0.04, green: 0.52, blue: 1))
            })
    }
}

/// The stitched height, updated as frames arrive.
private struct ScrollingHeight: View {
    /// The model with the progress.
    let model: ScreenshotsModel

    /// The view.
    var body: some View {
        // Pixels so far.
        Text(verbatim: "\(model.scrollingHeight ?? 0) px")
            // Digits that don't jump.
            .monospacedDigit()
            // White on the notch.
            .foregroundStyle(.white)
    }
}
