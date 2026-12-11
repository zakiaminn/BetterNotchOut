// Foundation provides basic types.
import Foundation

/// Live activity settings (CORE-09).
public enum ActivitySettings {
    /// Two activities may share the closed island, one on each side of the notch.
    public static let splitIsland = SettingKey<Bool>("activities.split", default: true)
    /// A popup over an activity leaves a thin line in the activity's color under its text.
    public static let lineUnderPopups = SettingKey<Bool>("activities.lineUnderPopups", default: true)
    /// Resting the pointer on an activity shows its details (the mini player) instead of opening
    /// the panel; a click still opens it.
    public static let hoverShowsDetails = SettingKey<Bool>("activities.hoverShowsDetails", default: true)
}
