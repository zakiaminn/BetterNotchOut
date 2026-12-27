// Foundation provides URL.
import Foundation

/// A macOS privacy permission a feature may need.
///
/// A struct rather than an enum, so a later milestone can add `Permission.camera` in its own file
/// without touching this one.
public struct Permission: Hashable, Sendable, Comparable, Identifiable, CustomStringConvertible {
    /// A stable key, e.g. "accessibility".
    public let id: String

    /// Creates a permission identifier.
    /// - Parameter id: A stable key.
    public init(_ id: String) {
        // Store the key.
        self.id = id
    }

    /// Orders permissions alphabetically by key, for stable lists.
    public static func < (lhs: Permission, rhs: Permission) -> Bool {
        // Compare keys.
        lhs.id < rhs.id
    }

    /// The key, for logs.
    public var description: String {
        // Just the key.
        id
    }

    /// Privacy & Security → Accessibility. The only permission asked for at first launch; every
    /// other one waits until the user turns on a feature that needs it.
    public static let accessibility = Permission("accessibility")
}

/// Whether a permission is granted.
public enum PermissionState: String, Sendable, Equatable {
    /// Not checked yet, or no check is registered for it.
    case unknown
    /// The user allowed it.
    case granted
    /// The user hasn't allowed it (or turned it off).
    case denied
}

/// Everything the permissions center needs to know about one permission.
public struct PermissionDescriptor: Sendable, Identifiable {
    /// Which permission this describes.
    public let permission: Permission
    /// Its name as shown in Settings, e.g. "Accessibility".
    public let title: String
    /// One plain sentence on why the app asks for it.
    public let reason: String
    /// The System Settings pane where the user grants it.
    public let settingsURL: URL
    /// Whether macOS only applies a new grant after the app restarts.
    public let suggestsRestartAfterGrant: Bool
    /// Whether macOS keeps telling a running app about an earlier refusal, also after the user turned the
    /// switch on in System Settings. Then only a restart helps.
    public let keepsRefusalUntilRestart: Bool
    /// Checks the current state; runs off the main thread.
    public let check: @Sendable () async -> PermissionState
    /// Shows macOS's own prompt, where one exists.
    public let request: @Sendable () async -> Void

    /// The descriptor's identity is its permission.
    public var id: Permission {
        // One descriptor per permission.
        permission
    }

    /// Creates a descriptor.
    /// - Parameters:
    ///   - permission: Which permission.
    ///   - title: Display name.
    ///   - reason: Why the app needs it.
    ///   - settingsURL: The System Settings deep link.
    ///   - suggestsRestartAfterGrant: Whether to offer "Restart app" after granting.
    ///   - keepsRefusalUntilRestart: Whether a refusal lasts as long as the app runs, whatever the user changes.
    ///   - check: Reads the current state.
    ///   - request: Shows the system prompt.
    public init(
        permission: Permission,
        title: String,
        reason: String,
        settingsURL: URL,
        suggestsRestartAfterGrant: Bool,
        keepsRefusalUntilRestart: Bool = false,
        check: @escaping @Sendable () async -> PermissionState,
        request: @escaping @Sendable () async -> Void
    ) {
        // Store which permission.
        self.permission = permission
        // Store the display name.
        self.title = title
        // Store the reason.
        self.reason = reason
        // Store the deep link.
        self.settingsURL = settingsURL
        // Store the restart hint.
        self.suggestsRestartAfterGrant = suggestsRestartAfterGrant
        // Store how long a refusal lasts.
        self.keepsRefusalUntilRestart = keepsRefusalUntilRestart
        // Store the checker.
        self.check = check
        // Store the prompt.
        self.request = request
    }

    /// Whether a restart of the app can be what's missing.
    /// - Parameter state: What the app knows about the permission right now.
    func offersRestart(in state: PermissionState) -> Bool {
        // Always for some, and for others only after a refusal.
        suggestsRestartAfterGrant || (keepsRefusalUntilRestart && state == .denied)
    }
}
