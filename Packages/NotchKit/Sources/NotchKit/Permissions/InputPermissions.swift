// CoreGraphics provides the Input Monitoring check and request.
import CoreGraphics
// Foundation provides FileManager and URL.
import Foundation

/// The permissions keyboard, mouse and Focus features need.
extension Permission {
    /// Privacy & Security → Input Monitoring: needed to see key presses.
    public static let inputMonitoring = Permission("inputMonitoring")
    /// Privacy & Security → Full Disk Access: needed to read the Focus mode list.
    public static let fullDiskAccess = Permission("fullDiskAccess")
}

/// How the app explains those permissions on the Permissions page.
extension PermissionsCenter {
    /// Input Monitoring: activity counts, typing sounds (TIME-10, TIME-12) and brightness keys for other displays (DISP-03).
    static let inputMonitoringDescriptor = PermissionDescriptor(
        permission: .inputMonitoring,
        title: String(localized: "Input Monitoring", bundle: .module),
        reason: String(
            localized:
                "Lets BetterNotchOut notice key presses for typing sounds, activity counts, modifier-key knocks, the dictation key and brightness keys for other displays. What you type is never recorded or sent.",
            bundle: .module),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")
            ?? URL(fileURLWithPath: "/System/Applications/System Settings.app"),
        suggestsRestartAfterGrant: true,
        check: {
            // The window server answers without prompting.
            CGPreflightListenEventAccess() ? .granted : .denied
        },
        request: {
            // Shows macOS's prompt (and adds the app to the list) the first time.
            _ = CGRequestListenEventAccess()
        })

    /// Full Disk Access: the Focus mode list (TIME-09) and the uninstaller (SYS-12), later notification history.
    static let fullDiskAccessDescriptor = PermissionDescriptor(
        permission: .fullDiskAccess,
        title: String(localized: "Full Disk Access", bundle: .module),
        reason: String(
            localized:
                "Lets BetterNotchOut read which Focus modes you have and which one is on, list notifications you missed, show new messages with a reply field, and find the files sandboxed apps leave behind when you uninstall one. Nothing is sent anywhere.",
            bundle: .module),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")
            ?? URL(fileURLWithPath: "/System/Applications/System Settings.app"),
        suggestsRestartAfterGrant: false,
        check: {
            // The Focus database folder is readable only with Full Disk Access.
            FocusDatabase.isReadable() ? .granted : .denied
        },
        request: {
            // There's no prompt for Full Disk Access; the user grants it in System Settings.
        })
}

/// Where macOS keeps the Focus (Do Not Disturb) state. Readable only with Full Disk Access.
public enum FocusDatabase {
    /// `~/Library/DoNotDisturb/DB`.
    public static var directory: URL {
        // Under the user's Library.
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/DoNotDisturb/DB")
    }

    /// Whether the folder can be listed (that is, Full Disk Access is granted).
    public static func isReadable() -> Bool {
        // Listing fails with a permission error without access.
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) != nil
    }
}
