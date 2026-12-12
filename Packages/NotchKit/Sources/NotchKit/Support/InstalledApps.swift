// AppKit opens apps.
import AppKit
// Foundation lists folders.
import Foundation

/// One app on the Mac.
public struct InstalledApp: Identifiable, Equatable, Hashable, Sendable {
    /// Its name without ".app".
    public let name: String
    /// Where it is.
    public let path: String

    /// The path is the key: two copies of an app are two apps.
    public var id: String { path }

    /// Describes an app.
    /// - Parameters:
    ///   - name: Its name.
    ///   - path: Where it is.
    public init(name: String, path: String) {
        // Kept.
        self.name = name
        // Kept.
        self.path = path
    }

    /// Opens it, or brings it to the front.
    @MainActor public func open() {
        // Through the workspace, like Finder.
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: path), configuration: NSWorkspace.OpenConfiguration())
    }
}

/// Finds the apps on the Mac, for the palette, knocks and the launcher.
public enum InstalledApps {
    /// Where apps live: the system's, everyone's and the user's own folders.
    public static let folders = [
        "/Applications", "/System/Applications", "/System/Applications/Utilities",
        "/System/Library/CoreServices/Applications", NSHomeDirectory() + "/Applications",
    ]

    /// Every app in the folders and one level of subfolders, by name, off the main thread.
    /// - Parameter folders: Where to look.
    public static func all(in folders: [String] = folders) async -> [InstalledApp] {
        // Each path once, even when folders overlap.
        var seen = Set<String>()
        // What's found.
        var apps: [InstalledApp] = []
        // Each folder.
        for folder in folders {
            // Its apps, then its subfolders' apps.
            for entry in entries(in: folder) {
                // An app.
                if entry.hasSuffix(".app") {
                    // New.
                    if seen.insert(entry).inserted { apps.append(app(at: entry)) }
                } else {
                    // One level down, like "/Applications/Adobe Photoshop/Photoshop.app".
                    for inner in entries(in: entry) where inner.hasSuffix(".app") && seen.insert(inner).inserted {
                        // Found.
                        apps.append(app(at: inner))
                    }
                }
            }
        }
        // By name, like Finder.
        return apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A folder's visible entries as paths; empty when it isn't a folder.
    /// - Parameter folder: The folder.
    private static func entries(in folder: String) -> [String] {
        // Unreadable or not a folder: nothing.
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
            // Hidden ones aren't for opening.
            .filter { !$0.hasPrefix(".") }
            // As paths.
            .map { folder + "/" + $0 }
    }

    /// Describes the app at a path.
    /// - Parameter path: The app's path.
    private static func app(at path: String) -> InstalledApp {
        // The name Finder shows, in the user's language.
        let shown = FileManager.default.displayName(atPath: path)
        // Without the extension, which Finder may or may not show.
        return InstalledApp(name: shown.hasSuffix(".app") ? String(shown.dropLast(4)) : shown, path: path)
    }
}
