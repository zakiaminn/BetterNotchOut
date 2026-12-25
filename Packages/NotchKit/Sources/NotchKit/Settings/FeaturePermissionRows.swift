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
        // What the feature brings along, since the center may not know it while the feature is off.
        let own = type.permissionDescriptors
        // A row for each permission the app or the feature knows about.
        return needed.compactMap { permission in
            // The center's word comes first.
            permissions.descriptor(for: permission) ?? own.first { $0.permission == permission }
        }.map { descriptor in
            // The row, findable by "permission" and its name.
            SettingsRow(
                id: "permission.\(descriptor.permission.id)", title: descriptor.title, section: section,
                keywords: ["permission", "privacy", descriptor.title]
            ) {
                // The same row the Permissions page shows.
                PermissionRow(descriptor: descriptor, center: permissions)
                    // Somebody looks at it, so its state has to be known, and its button has to work.
                    .task {
                        // Already known.
                        guard permissions.descriptor(for: descriptor.permission) == nil else { return }
                        // Checked with the others from now on.
                        permissions.register(descriptor)
                        // And right away. This doesn't ask.
                        await permissions.refresh()
                    }
            }
        }
    }
}
