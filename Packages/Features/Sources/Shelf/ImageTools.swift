// Foundation provides URL and Data.
import Foundation
// ImageIO reads and writes images.
import ImageIO
// UniformTypeIdentifiers names the formats.
import UniformTypeIdentifiers

/// Image formats the converter writes (FILE-05). WebP is read but not written: ImageIO has no
/// WebP encoder.
enum ImageFormat: String, CaseIterable, Sendable, Identifiable {
    /// HEIC.
    case heic
    /// PNG.
    case png
    /// JPEG.
    case jpeg
    /// TIFF.
    case tiff

    /// Stable identity.
    var id: String {
        // The raw value.
        rawValue
    }

    /// The uniform type.
    var type: UTType {
        // Per format.
        switch self {
        // HEIC.
        case .heic: return .heic
        // PNG.
        case .png: return .png
        // JPEG.
        case .jpeg: return .jpeg
        // TIFF.
        case .tiff: return .tiff
        }
    }

    /// The file extension.
    var fileExtension: String {
        // Per format.
        switch self {
        // HEIC.
        case .heic: return "heic"
        // PNG.
        case .png: return "png"
        // JPEG.
        case .jpeg: return "jpg"
        // TIFF.
        case .tiff: return "tiff"
        }
    }

    /// The menu name.
    var title: String {
        // Upper-case abbreviations aren't translated.
        switch self {
        // HEIC.
        case .heic: return "HEIC"
        // PNG.
        case .png: return "PNG"
        // JPEG.
        case .jpeg: return "JPEG"
        // TIFF.
        case .tiff: return "TIFF"
        }
    }
}

/// Image conversion and compression with ImageIO, entirely on the Mac (FILE-05, FILE-06).
enum ImageTools {
    /// Errors.
    enum ToolError: Error, Equatable {
        /// Not an image ImageIO can read.
        case unreadable
        /// Writing failed.
        case writeFailed
        /// Couldn't get under the target size.
        case tooLarge
    }

    /// Whether a file is an image ImageIO can read (HEIC, PNG, JPEG, WebP, TIFF, GIF…).
    /// - Parameter url: The file.
    static func isImage(_ url: URL) -> Bool {
        // Its type.
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        // Any image type.
        return type.conforms(to: .image)
    }

    /// Converts an image to another format, keeping its pixels and metadata.
    /// - Parameters:
    ///   - url: The image.
    ///   - format: The new format.
    ///   - folder: Where to write.
    /// - Returns: The new file.
    static func convert(_ url: URL, to format: ImageFormat, in folder: URL) throws -> URL {
        // Read without caching decoded pixels.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw ToolError.unreadable }
        // At least one image.
        guard CGImageSourceGetCount(source) > 0 else { throw ToolError.unreadable }
        // Same name, new extension.
        let name = url.deletingPathExtension().lastPathComponent + "." + format.fileExtension
        // A free name.
        let output = OutputLocation.unique(name, in: folder)
        // The writer.
        guard
            let destination = CGImageDestinationCreateWithURL(
                output as CFURL, format.type.identifier as CFString, 1, nil)
        else { throw ToolError.writeFailed }
        // High quality for lossy formats.
        let options = [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary
        // Copy the first image with its metadata.
        CGImageDestinationAddImageFromSource(destination, source, 0, options)
        // Write.
        guard CGImageDestinationFinalize(destination) else { throw ToolError.writeFailed }
        // Done.
        return output
    }

    /// Compresses an image to at most `targetBytes`: lowers JPEG (or HEIC) quality first, then
    /// shrinks the pixels until it fits.
    /// - Parameters:
    ///   - url: The image.
    ///   - targetBytes: The size to get under (200 KB–5 MB in Settings).
    ///   - folder: Where to write.
    /// - Returns: The new file.
    static func compress(_ url: URL, targetBytes: Int, in folder: URL) throws -> URL {
        // Read.
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { throw ToolError.unreadable }
        // Keep HEIC as HEIC; everything else becomes JPEG.
        let format: ImageFormat = UTType(filenameExtension: url.pathExtension) == .heic ? .heic : .jpeg
        // The full size.
        let fullSize = pixelSize(source) ?? 4096
        // Try sizes from full down to a quarter.
        for scale in [1.0, 0.75, 0.5, 0.35, 0.25] {
            // The longest side at this scale.
            let maxPixels = max(64, Int(Double(fullSize) * scale))
            // The image at that size.
            guard let image = scaled(source, maxPixels: maxPixels) else { throw ToolError.unreadable }
            // The best quality that fits.
            if let data = bestFit(image, format: format, targetBytes: targetBytes) {
                // Same name with a marker.
                let name = url.deletingPathExtension().lastPathComponent + " (compressed)." + format.fileExtension
                // A free name.
                let output = OutputLocation.unique(name, in: folder)
                // Write.
                try data.write(to: output, options: .atomic)
                // Done.
                return output
            }
        }
        // Even a quarter size at low quality is too big.
        throw ToolError.tooLarge
    }

    /// The longest side of the first image.
    /// - Parameter source: The image source.
    private static func pixelSize(_ source: CGImageSource) -> Int? {
        // Its properties.
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        // The longer one.
        return max(width, height)
    }

    /// The first image scaled so its longest side is at most `maxPixels`, upright.
    /// - Parameters:
    ///   - source: The image source.
    ///   - maxPixels: The longest side.
    private static func scaled(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        // A thumbnail at that size, rotated per its orientation.
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary
        // Make it.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options)
    }

    /// Encodes `image` at the highest quality whose size is at most `targetBytes` (binary search).
    /// - Parameters:
    ///   - image: The pixels.
    ///   - format: JPEG or HEIC.
    ///   - targetBytes: The limit.
    /// - Returns: The bytes, or nil if even the lowest quality is too big.
    static func bestFit(_ image: CGImage, format: ImageFormat, targetBytes: Int) -> Data? {
        // The search range.
        var low = 0.1
        // The top.
        var high = 0.95
        // The best that fit so far.
        var best: Data?
        // The lowest quality must fit, or this size won't do.
        guard let floor = encode(image, format: format, quality: low), floor.count <= targetBytes else { return nil }
        // Remember it.
        best = floor
        // Seven halvings get within 1% quality.
        for _ in 0..<7 {
            // The middle.
            let mid = (low + high) / 2
            // Encode.
            guard let data = encode(image, format: format, quality: mid) else { break }
            // Fits: try higher.
            if data.count <= targetBytes {
                // Keep it.
                best = data
                // Higher.
                low = mid
            } else {
                // Lower.
                high = mid
            }
        }
        // The best.
        return best
    }

    /// Encodes an image at a quality.
    /// - Parameters:
    ///   - image: The pixels.
    ///   - format: The format.
    ///   - quality: 0–1.
    static func encode(_ image: CGImage, format: ImageFormat, quality: Double) -> Data? {
        // An in-memory buffer.
        let data = NSMutableData()
        // The writer.
        guard
            let destination = CGImageDestinationCreateWithData(
                data as CFMutableData, format.type.identifier as CFString, 1, nil)
        else { return nil }
        // At the quality.
        CGImageDestinationAddImage(
            destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        // Finish.
        guard CGImageDestinationFinalize(destination) else { return nil }
        // The bytes.
        return data as Data
    }
}
