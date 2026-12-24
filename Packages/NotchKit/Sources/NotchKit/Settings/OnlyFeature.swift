// Foundation provides nothing by itself here; SettingKey needs it.
import Foundation

/// The mode in which one feature runs and everything else, the island included, is off (FACE-03).
///
/// It saves energy for people who want just that feature. The other features keep their switches, so
/// they come back as they were when the mode ends.
public enum OnlyFeature {
    /// The feature that runs alone, by its ID; empty while the mode is off.
    public static let key = SettingKey<String>("app.onlyFeature", default: "")

    /// The feature that runs alone, or nil while the mode is off. A feature that's switched off itself
    /// can't be the only one: nothing at all would run.
    /// - Parameter settings: The settings.
    @MainActor
    public static func id(in settings: SettingsStore) -> FeatureID? {
        // Which one.
        let name = settings[key]
        // None, or one that's off.
        guard !name.isEmpty, settings[SettingKey<Bool>("feature.\(name).enabled", default: false)] else { return nil }
        // This one.
        return FeatureID(name)
    }
}
