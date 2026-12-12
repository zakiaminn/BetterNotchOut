// AppKit lists the running apps.
import AppKit

/// Another running app: the one whose window is moved, switched to or typed into.
public struct OtherApp: Equatable, Sendable, Identifiable {
    /// Its process.
    public let processID: pid_t
    /// Its name.
    public let name: String
    /// Its bundle ID, when it has one.
    public let bundleID: String?
    /// Its bundle's path, for the icon.
    public let path: String?

    /// The process identifies it.
    public var id: pid_t {
        // Unique while it runs.
        processID
    }

    /// Describes an app.
    /// - Parameters:
    ///   - processID: Its process.
    ///   - name: Its name.
    ///   - bundleID: Its bundle ID.
    ///   - path: Its bundle's path.
    public init(processID: pid_t, name: String, bundleID: String? = nil, path: String? = nil) {
        // The process.
        self.processID = processID
        // The name.
        self.name = name
        // The bundle ID.
        self.bundleID = bundleID
        // The path.
        self.path = path
    }

    /// Describes a running app.
    /// - Parameter app: The app.
    public init(_ app: NSRunningApplication) {
        // Copied out.
        self.init(
            processID: app.processIdentifier, name: app.localizedName ?? "", bundleID: app.bundleIdentifier,
            path: app.bundleURL?.path)
    }

    /// The app in front, or nil when it's us or nobody.
    @MainActor public static func frontmost() -> OtherApp? {
        // In front and not ours.
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else { return nil }
        // Described.
        return OtherApp(app)
    }

    /// The apps with a Dock icon, without ours: the ones whose windows people switch between.
    @MainActor public static func regular() -> [OtherApp] {
        // Regular apps only; menu bar apps have no windows worth listing.
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }
            .map { OtherApp($0) }
    }
}
