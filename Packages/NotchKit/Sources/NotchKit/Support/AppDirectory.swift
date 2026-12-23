// AppKit provides the workspace, icons and running apps.
import AppKit

/// Finds an app's bundle ID, name and icon from what little a notification says about it.
@MainActor
public protocol AppDirectory: AnyObject {
    /// Learns every installed app's name; until then only running apps are found by name.
    func prepare() async
    /// The bundle ID of an app by its name, or nil when no app is called that.
    /// - Parameter name: The name, as the user sees it.
    func bundleID(named name: String) -> String?
    /// An app's name, or nil when it isn't installed.
    /// - Parameter bundleID: The app.
    func name(of bundleID: String) -> String?
    /// An app's icon, or nil when it isn't installed.
    /// - Parameter bundleID: The app.
    func icon(of bundleID: String) -> NSImage?
    /// Opens an app or brings it to the front.
    /// - Parameter bundleID: The app.
    func open(_ bundleID: String)
    /// An app's process, or nil when it doesn't run.
    /// - Parameter bundleID: The app.
    func processID(of bundleID: String) -> pid_t?
}

/// The apps on this Mac.
@MainActor
public final class SystemAppDirectory: AppDirectory {
    /// The one the app shares, so names and icons are looked up once.
    public static let shared = SystemAppDirectory()

    /// Bundle IDs by lowercase name.
    private var installed: [String: String] = [:]
    /// Whether the folders were read.
    private var isPrepared = false
    /// Icons already drawn.
    private let icons = NSCache<NSString, NSImage>()

    /// Creates a directory; features use `shared`.
    public init() {}

    /// Reads the app folders once.
    public func prepare() async {
        // Once is enough; new apps are found while they run.
        guard !isPrepared else { return }
        // Not twice at the same time either.
        isPrepared = true
        // Their names and bundle IDs, off the main thread.
        installed = await Task.detached(priority: .utility) {
            // Every app.
            var found: [String: String] = [:]
            // One by one; the first with a name keeps it.
            for app in await InstalledApps.all() where found[app.name.lowercased()] == nil {
                // Its bundle ID.
                found[app.name.lowercased()] = Bundle(path: app.path)?.bundleIdentifier
            }
            // All of them.
            return found
        }.value
    }

    /// The bundle ID of an app by its name.
    /// - Parameter name: The name, as the user sees it.
    public func bundleID(named name: String) -> String? {
        // Nothing to look for.
        guard !name.isEmpty else { return nil }
        // Running apps first: the one that just posted something usually runs.
        let running = NSWorkspace.shared.runningApplications.first {
            // Without regard to capitals.
            $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame && $0.bundleIdentifier != nil
        }
        // Else an installed one.
        return running?.bundleIdentifier ?? installed[name.lowercased()]
    }

    /// An app's name.
    /// - Parameter bundleID: The app.
    public func name(of bundleID: String) -> String? {
        // Where it is.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        // Finder's name for it, without ".app".
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// An app's icon.
    /// - Parameter bundleID: The app.
    public func icon(of bundleID: String) -> NSImage? {
        // Already drawn.
        if let icon = icons.object(forKey: bundleID as NSString) { return icon }
        // Where it is.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        // Finder's icon for it.
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        // For next time.
        icons.setObject(icon, forKey: bundleID as NSString)
        // Drawn.
        return icon
    }

    /// Opens an app or brings it to the front.
    /// - Parameter bundleID: The app.
    public func open(_ bundleID: String) {
        // Where it is.
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        // Through the workspace, like Finder.
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// An app's process.
    /// - Parameter bundleID: The app.
    public func processID(of bundleID: String) -> pid_t? {
        // The first copy that runs.
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.processIdentifier
    }
}

/// Apps a test makes up.
@MainActor
public final class MemoryAppDirectory: AppDirectory {
    /// Names by bundle ID.
    private let names: [String: String]
    /// Processes by bundle ID; an app without one doesn't run.
    public var processes: [String: pid_t] = [:]
    /// The apps opened.
    public private(set) var opened: [String] = []

    /// Creates the double.
    /// - Parameter names: Names by bundle ID.
    public init(_ names: [String: String] = [:]) {
        // Kept.
        self.names = names
    }

    /// Nothing to learn.
    public func prepare() async {}

    /// By name.
    public func bundleID(named name: String) -> String? {
        // Without regard to capitals.
        names.first { $0.value.lowercased() == name.lowercased() }?.key
    }

    /// By bundle ID.
    public func name(of bundleID: String) -> String? {
        // As given.
        names[bundleID]
    }

    /// No icons.
    public func icon(of bundleID: String) -> NSImage? {
        // None.
        nil
    }

    /// Remembers it.
    public func open(_ bundleID: String) {
        // Noted.
        opened.append(bundleID)
    }

    /// By bundle ID.
    public func processID(of bundleID: String) -> pid_t? {
        // As the test set it.
        processes[bundleID]
    }
}
