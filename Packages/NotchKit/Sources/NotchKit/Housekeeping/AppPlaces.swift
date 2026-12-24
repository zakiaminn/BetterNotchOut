// Foundation provides URLs and FileManager.
import Foundation

/// Where this copy of the app keeps its things on this Mac.
///
/// Everything that clears, resets, exports or uninstalls gets its places from here and never works them out
/// by itself, so tests can hand it made-up ones and nothing real is ever touched.
public struct AppPlaces: Equatable, Sendable {
    /// The user's home folder.
    public let home: URL
    /// The app's own folder in Application Support.
    public let support: URL
    /// The defaults domain its settings are in: the bundle identifier.
    public let defaultsDomain: String
    /// The services its Keychain entries are filed under.
    public let keychainServices: [String]
    /// The app's name for its folders.
    public let folderName: String

    /// Describes the places.
    /// - Parameters:
    ///   - home: The user's home folder.
    ///   - identity: The copy of the app.
    ///   - support: The app's own folder; nil for the usual one in that home folder.
    public init(home: URL, identity: AppIdentity, support: URL? = nil) {
        // Kept.
        self.home = home
        // The usual one, or the one a test made.
        self.support =
            support
            ?? home.appendingPathComponent("Library/Application Support/\(identity.folderName)", isDirectory: true)
        // The app's own domain.
        defaultsDomain = identity.bundleID
        // Its secrets, and Face Unlock's.
        keychainServices = [identity.keychainService, identity.faceUnlockService]
        // For iCloud Drive.
        folderName = identity.folderName
    }

    /// The running copy's places. Outside an app they're all in temporary folders.
    public static var current: AppPlaces {
        // The same folders the features use.
        AppPlaces(
            home: UserHome.directory, identity: .current, support: FeatureDataFile<Int>.defaultDirectory)
    }

    /// iCloud Drive itself, or nil when it's off.
    public var cloudDrive: URL? {
        // The folder exists only while iCloud Drive is on.
        let drive = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        // Off, or never set up.
        return FileManager.default.fileExists(atPath: drive.path) ? drive : nil
    }

    /// The app's folder in iCloud Drive, or nil when it's off. The folder itself may not be there yet.
    public var cloudFolder: URL? {
        // One folder for the synced settings and clips.
        cloudDrive?.appendingPathComponent(folderName, isDirectory: true)
    }

    /// What macOS and the updater keep for the app in the user's Library: caches, web storage, window
    /// states and the settings file itself. None of it is needed once the app is gone.
    public var libraryLeftovers: [URL] {
        // The user's Library.
        let library = home.appendingPathComponent("Library", isDirectory: true)
        // Each of them is named after the app or its updater.
        return [
            "Caches/\(defaultsDomain)", "Caches/\(defaultsDomain).updater",
            "HTTPStorages/\(defaultsDomain)", "HTTPStorages/\(defaultsDomain).binarycookies",
            "HTTPStorages/\(defaultsDomain).updater", "HTTPStorages/\(defaultsDomain).updater.binarycookies",
            "Saved Application State/\(defaultsDomain).savedState",
            "Saved Application State/\(defaultsDomain).updater.savedState",
            "WebKit/\(defaultsDomain)", "Preferences/\(defaultsDomain).updater.plist",
        ].map { library.appendingPathComponent($0) }
    }

    /// Where macOS and the updater put things that can be made again.
    public var systemCaches: [URL] {
        // The app's and its updater's.
        Array(libraryLeftovers.prefix(2))
    }

    /// The file the settings are in.
    public var settingsFile: URL {
        // Written by macOS, never by us.
        home.appendingPathComponent("Library/Preferences/\(defaultsDomain).plist")
    }
}
