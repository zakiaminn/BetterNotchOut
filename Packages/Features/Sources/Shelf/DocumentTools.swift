// AVFoundation reads video frames.
@preconcurrency import AVFoundation
// Foundation provides URL.
import Foundation
// ImageIO writes GIFs.
import ImageIO
// PDFKit merges PDFs.
import PDFKit
// UniformTypeIdentifiers names the GIF type.
import UniformTypeIdentifiers

/// Combines PDFs locally (FILE-08).
enum PDFMerger {
    /// Errors.
    enum MergeError: Error, Equatable {
        /// A file isn't a readable PDF (or is locked).
        case unreadable(String)
        /// Writing failed.
        case writeFailed
    }

    /// Whether a file is a PDF.
    /// - Parameter url: The file.
    static func isPDF(_ url: URL) -> Bool {
        // By extension.
        url.pathExtension.lowercased() == "pdf"
    }

    /// Merges PDFs in order into one new file.
    /// - Parameters:
    ///   - urls: The documents, in order.
    ///   - folder: Where to write.
    /// - Returns: The merged file.
    static func merge(_ urls: [URL], in folder: URL) throws -> URL {
        // The result, starting empty.
        let merged = PDFDocument()
        // Each document.
        for url in urls {
            // Open it; locked documents can't be merged.
            guard let document = PDFDocument(url: url), !document.isLocked else {
                // Name the file in the error (shown to the user, not logged).
                throw MergeError.unreadable(url.lastPathComponent)
            }
            // Each page.
            for index in 0..<document.pageCount {
                // Append it.
                if let page = document.page(at: index) { merged.insert(page, at: merged.pageCount) }
            }
        }
        // A free name.
        let output = OutputLocation.unique("Merged.pdf", in: folder)
        // Write.
        guard merged.write(to: output) else { throw MergeError.writeFailed }
        // Done.
        return output
    }
}

/// Turns a video clip into a looping GIF (FILE-09).
enum GIFMaker {
    /// Errors.
    enum GIFError: Error, Equatable {
        /// Not a readable video.
        case unreadable
        /// Writing failed.
        case writeFailed
    }

    /// The longest clip turned into a GIF, in seconds (GIFs grow fast).
    static let maxDuration = 15.0
    /// Frames per second.
    static let framesPerSecond = 12.0

    /// Whether a file is a video.
    /// - Parameter url: The file.
    static func isVideo(_ url: URL) -> Bool {
        // Its type.
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        // Movies.
        return type.conforms(to: .movie)
    }

    /// Makes a GIF from the first `maxDuration` seconds of a video.
    /// - Parameters:
    ///   - url: The video.
    ///   - width: The GIF's width in pixels.
    ///   - folder: Where to write.
    /// - Returns: The GIF.
    static func makeGIF(from url: URL, width: Int, in folder: URL) async throws -> URL {
        // The asset.
        let asset = AVURLAsset(url: url)
        // Its length.
        let duration = try await asset.load(.duration).seconds
        // Must have one.
        guard duration.isFinite, duration > 0 else { throw GIFError.unreadable }
        // The part used.
        let length = min(duration, maxDuration)
        // How many frames.
        let count = max(1, Int(length * framesPerSecond))
        // The frame grabber.
        let generator = AVAssetImageGenerator(asset: asset)
        // Upright.
        generator.appliesPreferredTrackTransform = true
        // Scaled down.
        generator.maximumSize = CGSize(width: width, height: width * 4)
        // Close enough to each time (faster than exact).
        generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 30)
        // Same after.
        generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 30)
        // The frames.
        var frames: [CGImage] = []
        // Each frame time.
        for index in 0..<count {
            // Its time.
            let time = CMTime(seconds: Double(index) / framesPerSecond, preferredTimescale: 600)
            // Grab it; skip frames that fail.
            if let image = try? await generator.image(at: time).image { frames.append(image) }
        }
        // Nothing usable.
        guard !frames.isEmpty else { throw GIFError.unreadable }
        // A free name.
        let output = OutputLocation.unique(url.deletingPathExtension().lastPathComponent + ".gif", in: folder)
        // Write.
        try write(frames, delay: 1 / framesPerSecond, to: output)
        // Done.
        return output
    }

    /// Writes frames as a looping GIF.
    /// - Parameters:
    ///   - frames: The images.
    ///   - delay: Seconds per frame.
    ///   - url: Where.
    static func write(_ frames: [CGImage], delay: Double, to url: URL) throws {
        // The writer.
        guard
            let destination = CGImageDestinationCreateWithURL(
                url as CFURL, UTType.gif.identifier as CFString, frames.count, nil)
        else { throw GIFError.writeFailed }
        // Loop forever.
        let fileProperties =
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        // Apply.
        CGImageDestinationSetProperties(destination, fileProperties)
        // The per-frame delay.
        let frameProperties =
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
        // Each frame.
        for frame in frames {
            // Add it.
            CGImageDestinationAddImage(destination, frame, frameProperties)
        }
        // Write.
        guard CGImageDestinationFinalize(destination) else { throw GIFError.writeFailed }
    }
}
