// Foundation provides Data.
import Foundation
// ImageIO decodes and downsamples images without loading them at full size.
import ImageIO
// UniformTypeIdentifiers names the PNG output type.
import UniformTypeIdentifiers

/// Small PNG thumbnails for image clips and link icons (downsampled with ImageIO, never decoded at full size).
/// Pure functions, called off the main thread.
enum ImageThumbnails {
    /// Longest side of a thumbnail, in pixels (two rows of a list at 2×).
    static let maxPixelSize = 160

    /// A downsampled PNG of an image, or nil when the bytes aren't an image.
    /// - Parameters:
    ///   - data: Encoded image bytes (PNG, TIFF, JPEG, HEIC, ICO…).
    ///   - maxPixelSize: Longest side of the result.
    static func thumbnail(from data: Data, maxPixelSize: Int = maxPixelSize) -> Data? {
        // Don't cache the full-size decode.
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        // Wrap the bytes.
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        // Decode straight to the small size, honoring EXIF orientation.
        let options =
            [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            ] as CFDictionary
        // The small image.
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        // Encode as PNG.
        let output = NSMutableData()
        // A PNG destination for one image.
        guard
            let destination = CGImageDestinationCreateWithData(
                output as CFMutableData, UTType.png.identifier as CFString, 1, nil)
        else { return nil }
        // Add the image.
        CGImageDestinationAddImage(destination, image, nil)
        // Write it out.
        guard CGImageDestinationFinalize(destination) else { return nil }
        // The PNG bytes.
        return output as Data
    }

    /// The pixel size of an encoded image without decoding it.
    /// - Parameter data: Encoded image bytes.
    static func pixelSize(of data: Data) -> CGSize? {
        // Wrap the bytes.
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        // The size.
        return CGSize(width: width, height: height)
    }
}
