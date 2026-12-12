// Foundation provides URL and FileManager.
import Foundation
// NotchKit provides SettingKey.
import NotchKit

/// Where converted, compressed, merged and zipped files go (FILE-10).
enum OutputFolder: String, CaseIterable, Sendable, SettingValue {
    /// Onto the shelf (its own folder).
    case shelf
    /// ~/Downloads.
    case downloads
    /// ~/Desktop.
    case desktop
    /// A folder the user picked.
    case custom
}

/// The shelf's, downloads' and drives' settings.
enum ShelfSettings {
    /// Keep files on the shelf after dragging them out (FILE-01).
    static let keepAfterDragOut = SettingKey<Bool>("shelf.keepAfterDragOut", default: false)
    /// Folders whose new files are added to the shelf (FILE-01).
    static let autoAddFolders = SettingKey<[String]>("shelf.autoAddFolders", default: [])
    /// New screenshots land on the shelf (FILE-04).
    static let screenshots = SettingKey<Bool>("shelf.screenshots", default: false)
    /// Where tool output goes (FILE-10).
    static let outputFolder = SettingKey<OutputFolder>("shelf.outputFolder", default: .shelf)
    /// The custom output folder's path.
    static let customOutputPath = SettingKey<String>("shelf.customOutputPath", default: "")
    /// The image compressor's target size in bytes (FILE-06).
    static let compressTarget = SettingKey<Int>("shelf.compressTarget", default: 1_000_000)
    /// The compressor's choices: 200 KB to 5 MB.
    static let compressChoices = [200_000, 500_000, 1_000_000, 2_000_000, 5_000_000]
    /// The GIF's width in pixels (FILE-09).
    static let gifWidth = SettingKey<Int>("shelf.gifWidth", default: 480)
    /// GIF width choices.
    static let gifWidthChoices = [320, 480, 640, 800]
    /// Receive from nearby LocalSend devices (FILE-03); off until turned on (it listens on the network).
    static let localSend = SettingKey<Bool>("shelf.localSend", default: false)
    /// The name other LocalSend devices see.
    static let localSendName = SettingKey<String>("shelf.localSendName", default: "")
    /// Incoming AirDrop files fly into the shelf (FILE-02); needs the downloads watch.
    static let airDropToShelf = SettingKey<Bool>("downloads.airDropToShelf", default: true)
    /// Offer to install apps from mounted disk images (FILE-12).
    static let offerInstall = SettingKey<Bool>("drives.offerInstall", default: true)
}

/// Resolves output folders.
enum OutputLocation {
    /// The folder for an output setting, or nil for the shelf.
    /// - Parameters:
    ///   - folder: The setting.
    ///   - customPath: The custom folder's path.
    ///   - home: The home folder (a temporary one in tests).
    static func url(for folder: OutputFolder, customPath: String, home: URL) -> URL? {
        // Per choice.
        switch folder {
        // The shelf decides.
        case .shelf: return nil
        // Downloads.
        case .downloads: return home.appending(path: "Downloads")
        // Desktop.
        case .desktop: return home.appending(path: "Desktop")
        // Custom, or the shelf when unset.
        case .custom: return customPath.isEmpty ? nil : URL(fileURLWithPath: customPath)
        }
    }

    /// A file name in `folder` that doesn't exist yet: "name.ext", then "name 2.ext", "name 3.ext"…
    /// - Parameters:
    ///   - name: The wanted name.
    ///   - folder: Where.
    static func unique(_ name: String, in folder: URL) -> URL {
        // The plain name first.
        let first = folder.appending(path: name)
        // Free.
        guard FileManager.default.fileExists(atPath: first.path) else { return first }
        // Split name and extension.
        let base = (name as NSString).deletingPathExtension
        // The extension.
        let ext = (name as NSString).pathExtension
        // Count up.
        for number in 2...10_000 {
            // "name 2.ext".
            let candidate = folder.appending(path: ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            // Free.
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        // Practically unreachable: a unique suffix.
        return folder.appending(path: "\(base) \(UUID().uuidString).\(ext)")
    }
}
