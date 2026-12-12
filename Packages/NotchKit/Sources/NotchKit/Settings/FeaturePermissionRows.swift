// SwiftUI provides the row views.
import SwiftUI

/// Rows a feature's own page can show for the permissions it needs.
extension FeatureSettingsContext {
    /// One row per permission a feature needs: its state, why it's needed, and buttons to ask
    /// macOS, open the right System Settings pane and restart when the grant needs it.
    ///
    /// Put these on a feature's page so a missing permission is plain to see and fix there.
    /// - Parameters:
    ///   - needed: The permissions, in the order to show them.
    ///   - section: The group heading.
    public func permissionRows(_ needed: [Permission], section: String) -> [SettingsRow] {
        // The center, captured by each row.
        let permissions = permissions
        // A row for each permission the app knows about.
        return needed.compactMap { permissions.descriptor(for: $0) }.map { descriptor in
            // The row, findable by "permission" and its name.
            SettingsRow(
                id: "permission.\(descriptor.permission.id)", title: descriptor.title, section: section,
                keywords: ["permission", "privacy", descriptor.title]
            ) {
                // The same row the Permissions page shows.
                PermissionRow(descriptor: descriptor, center: permissions)
            }
        }
    }
}
