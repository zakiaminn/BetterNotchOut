// CoreLocation provides the location authorization.
import CoreLocation
// Foundation provides URL.
import Foundation

extension Permission {
    /// Privacy & Security → Location Services: macOS hides Wi-Fi names without it.
    public static let location = Permission("location")
}

extension PermissionDescriptor {
    /// Location, asked for only to read the Wi-Fi network's name. No position is ever requested.
    public static let location = PermissionDescriptor(
        permission: .location,
        title: String(localized: "Location", bundle: .module),
        reason: String(
            localized:
                "macOS tells only apps with Location access which Wi-Fi network you're on. BetterNotchOut reads the network's name and never your position.",
            bundle: .module),
        settingsURL: URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")
            ?? URL(fileURLWithPath: "/System/Applications/System Settings.app"),
        suggestsRestartAfterGrant: false,
        check: {
            // The system's answer; it doesn't prompt.
            await MainActor.run { locationState(CLLocationManager().authorizationStatus) }
        },
        request: {
            // macOS shows no prompt without a reason in the Info.plist.
            guard UsageReason.isDeclared(UsageReason.location) else { return }
            // Shows the prompt and waits for the answer.
            await LocationPrompt.shared.ask()
        })

    /// Reads a Core Location status: authorized is granted, never asked is unknown, anything else
    /// is denied.
    /// - Parameter status: The status Core Location reports.
    static func locationState(_ status: CLAuthorizationStatus) -> PermissionState {
        // One case per answer.
        switch status {
        // Allowed.
        case .authorizedAlways, .authorized: .granted
        // Never asked: the prompt can still be shown.
        case .notDetermined: .unknown
        // Refused or restricted: only System Settings can change it.
        default: .denied
        }
    }
}

extension UsageReason {
    /// Location's reason key.
    public static let location = "NSLocationUsageDescription"
}

/// Shows macOS's location prompt once and waits for the answer.
@MainActor
private final class LocationPrompt: NSObject, CLLocationManagerDelegate {
    /// The one instance: the prompt goes away with its manager.
    static let shared = LocationPrompt()

    /// Asks macOS.
    private var manager: CLLocationManager?
    /// Who waits for the answer.
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// Asks, and returns once the user answered.
    func ask() async {
        // The manager, kept while the prompt shows.
        let manager = manager ?? CLLocationManager()
        // Only a first question gets an answer.
        guard manager.authorizationStatus == .notDetermined else { return }
        // Kept.
        self.manager = manager
        // Hear the answer.
        manager.delegate = self
        // Wait for it.
        await withCheckedContinuation { continuation in
            // In line.
            waiting.append(continuation)
            // The prompt.
            manager.requestAlwaysAuthorization()
        }
    }

    /// The user answered (also called once when the delegate is set).
    /// - Parameter manager: Unused; the status is read from our own.
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        // Delivered on the main thread, where the manager was made.
        MainActor.assumeIsolated {
            // Not answered yet.
            guard self.manager?.authorizationStatus != .notDetermined else { return }
            // Everyone waiting.
            let waiting = waiting
            // Nobody left.
            self.waiting = []
            // Go on.
            for continuation in waiting { continuation.resume() }
            // The manager isn't needed any more.
            self.manager = nil
        }
    }
}
