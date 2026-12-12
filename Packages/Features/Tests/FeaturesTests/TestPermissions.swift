// Foundation provides URL and the lock.
import Foundation
// NotchKit provides the permissions center.
import NotchKit

/// Permission answers a test decides, so features that need Accessibility or Input Monitoring can
/// be tested without macOS being asked anything.
final class TestPermissions: @unchecked Sendable {
    /// The granted permissions, guarded by the lock.
    private var granted: Set<Permission>
    /// Guards `granted`.
    private let lock = NSLock()

    /// Creates the answers.
    /// - Parameter granted: What's granted at first.
    init(granted: Set<Permission> = []) {
        // Kept.
        self.granted = granted
    }

    /// A center that knows the given permissions and has checked them once.
    /// - Parameter known: The permissions a feature asks about.
    @MainActor
    func center(knowing known: [Permission]) async -> PermissionsCenter {
        // An empty center.
        let center = PermissionsCenter()
        // Each permission.
        for permission in known {
            // Answers from here; asking does nothing.
            center.register(
                PermissionDescriptor(
                    permission: permission, title: permission.id, reason: "", settingsURL: URL(fileURLWithPath: "/"),
                    suggestsRestartAfterGrant: false, check: { [self] in state(of: permission) }, request: {}))
        }
        // Checked once.
        await center.refresh()
        // Ready.
        return center
    }

    /// Grants or takes back a permission; the center notices at its next `refresh()`.
    /// - Parameters:
    ///   - permission: The permission.
    ///   - isGranted: Whether it's granted.
    func set(_ permission: Permission, granted isGranted: Bool) {
        // Changed under the lock.
        lock.withLock {
            // In or out.
            if isGranted { granted.insert(permission) } else { granted.remove(permission) }
        }
    }

    /// The answer for a permission.
    /// - Parameter permission: The permission.
    private func state(of permission: Permission) -> PermissionState {
        // Read under the lock.
        lock.withLock { granted.contains(permission) ? .granted : .denied }
    }
}
