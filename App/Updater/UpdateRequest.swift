// Foundation provides Bundle and URL.
import Foundation

/// What the app asked for when it started this program.
struct UpdateRequest: Equatable {
    /// Whether nobody clicked: then nothing shows unless there's an update.
    var isQuiet = false
    /// Whether betas count.
    var includesBetas = false
    /// Whether an update may be loaded and installed without asking, when the app quits.
    var installsByItself = false

    /// Reads the arguments. Anything unknown is ignored.
    /// - Parameter arguments: The command line.
    init(arguments: [String]) {
        // The daily check.
        isQuiet = arguments.contains("--quiet")
        // The beta switch.
        includesBetas = arguments.contains("--betas")
        // The automatic switch.
        installsByItself = arguments.contains("--automatic")
    }

    /// The app this program is part of: it's in `Contents/Helpers` there.
    /// - Parameters:
    ///   - url: Where this program is.
    ///   - identifier: This program's identifier.
    /// - Returns: The app, or nil if this copy isn't inside the app it belongs to.
    static func host(of url: URL, identifier: String?) -> Bundle? {
        // Helpers, Contents, and the app.
        let app = url.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // A program that was copied somewhere else must not replace what it finds there.
        guard let bundle = Bundle(url: app), let host = bundle.bundleIdentifier, identifier == "\(host).updater" else {
            // Nothing to update.
            return nil
        }
        // The app.
        return bundle
    }
}
