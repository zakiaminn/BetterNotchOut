// SystemBridge provides the banners.
import SystemBridge

/// A place on the screen can be a setting.
extension BannerPlace: SettingValue {}

/// Which system banners a feature shows in its own way, so notification mirroring leaves them out:
/// an incoming call belongs to the call island, a new message to the one with a reply field.
@MainActor
public final class BannerClaims {
    /// The one the app shares.
    public static let shared = BannerClaims()

    /// What each feature claims.
    private var claims: [FeatureID: @MainActor (ScreenBanner) -> Bool] = [:]

    /// Creates an empty list; the app uses `shared`, tests make their own.
    public init() {}

    /// Claims banners for a feature, in place of what it claimed before.
    /// - Parameters:
    ///   - feature: The feature.
    ///   - matches: Which banners.
    public func claim(for feature: FeatureID, _ matches: @escaping @MainActor (ScreenBanner) -> Bool) {
        // Kept.
        claims[feature] = matches
    }

    /// Gives a feature's banners back.
    /// - Parameter feature: The feature.
    public func release(_ feature: FeatureID) {
        // Forgotten.
        claims[feature] = nil
    }

    /// Whether some feature shows a banner itself.
    /// - Parameter banner: The banner.
    public func isClaimed(_ banner: ScreenBanner) -> Bool {
        // Any of them.
        claims.values.contains { $0(banner) }
    }
}
