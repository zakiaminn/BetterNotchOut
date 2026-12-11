// Foundation provides URL and UserDefaults.
import Foundation
// UniformTypeIdentifiers checks for images.
import UniformTypeIdentifiers

/// Recognizes new screenshots, from macOS and from apps such as Shottr and CleanShot (FILE-04).
enum ScreenshotDetector {
    /// File name starts used by screenshot tools (macOS in a few languages, CleanShot, Shottr).
    static let prefixes = [
        "Screenshot", "Screen Shot", "CleanShot", "SCR-", "Shottr", "Bildschirmfoto", "Capture d’écran",
        "Captura de pantalla", "Schermata", "スクリーンショット",
    ]

    /// Where macOS saves screenshots: the user's choice, or the Desktop.
    /// - Parameter home: The home folder.
    static func folder(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        // The screenshot tool's own setting.
        if let location = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"),
            !location.isEmpty
        {
            // With ~ expanded.
            return URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
        }
        // The default.
        return home.appending(path: "Desktop", directoryHint: .isDirectory)
    }

    /// Whether a file looks like a screenshot by its name and type.
    /// - Parameter name: The file name.
    static func looksLikeScreenshot(name: String) -> Bool {
        // Images only.
        guard let type = UTType(filenameExtension: (name as NSString).pathExtension), type.conforms(to: .image) else {
            return false
        }
        // A known start.
        return prefixes.contains { name.hasPrefix($0) }
    }

    /// Whether macOS marked the file as a screen capture.
    /// - Parameter url: The file.
    static func hasScreenCaptureMark(_ url: URL) -> Bool {
        // Spotlight's attribute, written by macOS's screenshot tool.
        getxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", nil, 0, 0, 0) > 0
    }

    /// Whether a new file is a screenshot.
    /// - Parameter url: The file.
    static func isScreenshot(_ url: URL) -> Bool {
        // Marked by macOS, or named like one.
        (hasScreenCaptureMark(url) && looksLikeImage(url)) || looksLikeScreenshot(name: url.lastPathComponent)
    }

    /// Whether a file is an image by its extension.
    /// - Parameter url: The file.
    private static func looksLikeImage(_ url: URL) -> Bool {
        // Its type.
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true
    }

    /// Whether a name is a hidden or unfinished file (downloads and copies in progress).
    /// - Parameter name: The file name.
    static func isTemporary(_ name: String) -> Bool {
        // Hidden.
        if name.hasPrefix(".") { return true }
        // Unfinished downloads and copies.
        let ext = (name as NSString).pathExtension.lowercased()
        // Known suffixes.
        return ["download", "crdownload", "part", "partial", "tmp", "opdownload"].contains(ext)
    }
}

/// Lets other features in this group put files on the shelf (incoming AirDrop files).
enum ShelfInbox {
    /// Posted with file URLs under `urlsKey`.
    static let notification = Notification.Name("io.github.zakiaminn.betternotchout.shelfInbox")
    /// The user-info key holding `[URL]`.
    static let urlsKey = "urls"
    /// The user-info key holding the source's raw value.
    static let sourceKey = "source"

    /// Asks the shelf to add files.
    /// - Parameters:
    ///   - urls: The files.
    ///   - source: How they came.
    static func post(_ urls: [URL], source: ShelfSource) {
        // In-process only.
        NotificationCenter.default.post(
            name: notification, object: nil, userInfo: [urlsKey: urls, sourceKey: source.rawValue])
    }
}
