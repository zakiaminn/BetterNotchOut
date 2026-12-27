// SystemBridge provides the banners.
import SystemBridge
// os provides the lock shared with the thread that looks at the banners.
import os

/// A place on the screen can be a setting.
extension BannerPlace: SettingValue {}

/// Which system banners a feature shows in its own way, so notification mirroring leaves them out:
/// an incoming call belongs to the call island, a new message to the one with a reply field.
///
/// The rules that hide banners ask on the bridge's own thread, so any thread may.
public final class BannerClaims: Sendable {
    /// The one the app shares.
    public static let shared = BannerClaims()

    /// What a feature claims.
    private struct Claim {
        /// How the feature shows it.
        let form: BannerHandover.Form
        /// Which banners.
        let matches: @Sendable (ScreenBanner) -> Bool
    }

    /// The claims by feature.
    private let claims = OSAllocatedUnfairLock<[FeatureID: Claim]>(initialState: [:])

    /// Creates an empty list; the app uses `shared`, tests make their own.
    public init() {}

    /// Claims banners for a feature, in place of what it claimed before.
    /// - Parameters:
    ///   - feature: The feature.
    ///   - form: How the feature shows them.
    ///   - matches: Which banners.
    public func claim(
        for feature: FeatureID, as form: BannerHandover.Form, _ matches: @escaping @Sendable (ScreenBanner) -> Bool
    ) {
        // Kept.
        claims.withLock { $0[feature] = Claim(form: form, matches: matches) }
    }

    /// Gives a feature's banners back.
    /// - Parameter feature: The feature.
    public func release(_ feature: FeatureID) {
        // Forgotten.
        claims.withLock { $0[feature] = nil }
    }

    /// How the feature that claims a banner shows it; nil when none does.
    /// - Parameter banner: The banner.
    public func form(of banner: ScreenBanner) -> BannerHandover.Form? {
        // Asked outside the lock.
        let claims = claims.withLock { Array($0.values) }
        // Any of them.
        return claims.first { $0.matches(banner) }?.form
    }

    /// Whether some feature shows a banner itself.
    /// - Parameter banner: The banner.
    public func isClaimed(_ banner: ScreenBanner) -> Bool {
        // In whatever form.
        form(of: banner) != nil
    }
}
