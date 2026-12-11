// Foundation provides OperatingSystemVersion and ProcessInfo.
import Foundation

/// Whether a system bridge can be used on this Mac right now, and if not, why.
///
/// Features read this before they start, and the permissions/diagnostics UI shows the reason
/// so a user on a new macOS beta sees "unavailable on this macOS" instead of a crash.
public enum BridgeAvailability: Equatable, Sendable {
    /// The bridge loaded and every symbol it needs was found.
    case available
    /// The user (or a maintainer) turned the bridge off with its kill switch.
    case killed
    /// The running macOS is older than the bridge supports.
    case unsupportedSystem(minimum: String)
    /// The framework could not be opened at the expected path.
    case frameworkMissing(path: String)
    /// The framework opened but a required symbol was not exported.
    case symbolMissing(name: String)

    /// True only for `.available`, so call sites can write `if availability.isAvailable`.
    public var isAvailable: Bool {
        // Pattern-match the one case that means "usable".
        if case .available = self {
            // The bridge is ready.
            return true
        }
        // Every other case means the bridge must not be called.
        return false
    }
}

/// Helpers for comparing the running macOS against a bridge's minimum version.
public enum SystemVersion {
    /// Returns true when the running macOS is at least `version`.
    /// - Parameter version: The oldest macOS release the caller supports.
    public static func isAtLeast(_ version: OperatingSystemVersion) -> Bool {
        // Ask the process info for an exact comparison against the running system.
        ProcessInfo.processInfo.isOperatingSystemAtLeast(version)
    }

    /// Formats a version as "major.minor.patch" for logs and diagnostics.
    /// - Parameter version: The version to format.
    public static func describe(_ version: OperatingSystemVersion) -> String {
        // Join the three components with dots.
        "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}
