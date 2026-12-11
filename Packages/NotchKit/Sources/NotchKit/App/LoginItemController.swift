// Observation provides the @Observable macro.
import Observation
// ServiceManagement provides SMAppService (the modern login-item API).
import ServiceManagement

/// Open at login, through `SMAppService.mainApp` (CORE-11).
///
/// macOS owns the state (the user can also change it in System Settings → General → Login
/// Items), so this reads it from the system instead of storing its own copy.
@MainActor
@Observable
public final class LoginItemController {
    /// The last status macOS reported.
    public private(set) var status: SMAppService.Status
    /// The last error from registering or unregistering, shown in Settings.
    public private(set) var lastError: String?

    /// Reads the current status.
    public init() {
        // Ask macOS.
        status = SMAppService.mainApp.status
    }

    /// True when the app opens at login.
    public var isEnabled: Bool {
        // Only `.enabled` means it will launch.
        status == .enabled
    }

    /// True when macOS is waiting for the user to approve the login item in System Settings.
    public var needsApproval: Bool {
        // macOS reports this after register() until the user allows it.
        status == .requiresApproval
    }

    /// Re-reads the status (e.g. when the Settings window appears).
    public func refresh() {
        // Ask macOS again.
        status = SMAppService.mainApp.status
    }

    /// Turns open-at-login on or off.
    /// - Parameter enabled: The new switch position.
    public func setEnabled(_ enabled: Bool) {
        // Clear an old error.
        lastError = nil
        // Register or unregister with macOS.
        do {
            // Pick the call.
            if enabled {
                // Add the login item.
                try SMAppService.mainApp.register()
            } else {
                // Remove the login item.
                try SMAppService.mainApp.unregister()
            }
            // Log the change.
            Log.app.info("open at login: \(enabled)")
        } catch {
            // Keep the message for Settings.
            lastError = error.localizedDescription
            // Log it.
            Log.app.error("login item change failed: \(error.localizedDescription, privacy: .public)")
        }
        // Show what macOS now reports.
        refresh()
    }

    /// Opens System Settings → General → Login Items.
    public func openSystemSettings() {
        // ServiceManagement provides the deep link.
        SMAppService.openSystemSettingsLoginItems()
    }
}
