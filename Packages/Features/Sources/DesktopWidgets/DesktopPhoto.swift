// AppKit provides images.
import AppKit
// Foundation provides files.
import Foundation
// ImageIO makes small pictures out of large files without reading them whole.
import ImageIO
// UniformTypeIdentifiers knows which files are pictures.
import UniformTypeIdentifiers

/// Finds and shrinks the photos of a photo widget. Nothing is changed or copied.
enum DesktopPhoto {
    /// How many pictures of a folder are taken into account.
    static let mostFiles = 2000

    /// The pictures a path stands for: the file itself, or those in the folder, by name.
    /// - Parameter path: A file or a folder.
    static func files(at path: String) -> [URL] {
        // Where it is.
        let url = URL(fileURLWithPath: path)
        // Whether it's a folder.
        var isFolder: ObjCBool = false
        // Gone.
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) else { return [] }
        // One picture.
        guard isFolder.boolValue else { return [url] }
        // What's in the folder itself, not in folders inside it.
        let entries =
            (try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.contentTypeKey], options: [.skipsHiddenFiles])) ?? []
        // Only pictures.
        let pictures = entries.filter { entry in
            // By what the file is.
            (try? entry.resourceValues(forKeys: [.contentTypeKey]))?.contentType?.conforms(to: .image) ?? false
        }
        // In the order Finder shows them.
        return Array(
            pictures.sorted {
                $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
            }
            .prefix(mostFiles))
    }

    /// Which picture is shown at a moment. It follows from the time alone, so nothing has to be remembered.
    /// - Parameters:
    ///   - count: How many there are.
    ///   - date: The moment.
    ///   - pace: The seconds between two.
    ///   - skipped: How many the user skipped.
    static func index(of count: Int, at date: Date, pace: TimeInterval, skipped: Int) -> Int? {
        // None.
        guard count > 0, pace > 0 else { return nil }
        // Counted since a fixed day.
        let steps = Int((date.timeIntervalSinceReferenceDate / pace).rounded(.down)) + skipped
        // Around and around.
        return ((steps % count) + count) % count
    }

    /// Reads a picture, no larger than needed.
    /// - Parameters:
    ///   - url: The file.
    ///   - pixels: The longer side.
    static func image(at url: URL, pixels: Int) -> CGImage? {
        // The file, without keeping its pixels around.
        guard
            let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        // Small, turned the right way, decoded now and not while drawing.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: pixels,
        ]
        // Made.
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
