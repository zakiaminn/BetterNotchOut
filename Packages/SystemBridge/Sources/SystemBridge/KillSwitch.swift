// Foundation provides UserDefaults.
import Foundation

/// A per-bridge off switch stored in user defaults.
///
/// Every bridge that calls a private framework owns one. If an update to macOS makes a private
/// call misbehave, a user can turn the bridge off without a new build:
///
///     defaults write io.github.zakiaminn.betternotchout SystemBridge.SkyLight.disabled -bool YES
///
/// The features built on that bridge then see `.killed` and stay off.
public struct KillSwitch: Sendable, Equatable {
    /// The bridge's short name, e.g. "SkyLight".
    public let bridgeName: String

    /// Creates the kill switch for one bridge.
    /// - Parameter bridgeName: The bridge's short name, used to build the defaults key.
    public init(bridgeName: String) {
        // Remember the name so the key can be derived from it.
        self.bridgeName = bridgeName
    }

    /// The user-defaults key that holds this switch, e.g. `SystemBridge.SkyLight.disabled`.
    public var defaultsKey: String {
        // Namespace the key so it never collides with app settings.
        "SystemBridge.\(bridgeName).disabled"
    }

    /// Returns true when the bridge has been switched off.
    /// - Parameter defaults: The defaults database to read; tests pass a private suite.
    public func isEngaged(in defaults: UserDefaults = .standard) -> Bool {
        // A missing key reads as false, so bridges are on unless someone turned them off.
        defaults.bool(forKey: defaultsKey)
    }

    /// Turns the bridge off or back on.
    /// - Parameters:
    ///   - engaged: True to switch the bridge off.
    ///   - defaults: The defaults database to write.
    public func setEngaged(_ engaged: Bool, in defaults: UserDefaults = .standard) {
        // Only store a value while engaged, so "on" leaves no trace in defaults.
        if engaged {
            // Record that the bridge is off.
            defaults.set(true, forKey: defaultsKey)
        } else {
            // Remove the key so the default (on) applies again.
            defaults.removeObject(forKey: defaultsKey)
        }
    }
}
