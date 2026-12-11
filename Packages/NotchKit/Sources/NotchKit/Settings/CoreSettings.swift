// Foundation provides TimeInterval.
import Foundation

/// Settings owned by the core (island behavior and app plumbing).
///
/// Features declare their own keys in their own files; see `SettingKey`.
public enum CoreSettings {
    /// Open the island when the pointer rests on it (CORE-04).
    public static let openOnHover = SettingKey<Bool>("island.openOnHover", default: true)
    /// Seconds the pointer must rest on the island before it opens (CORE-04: 0–1.5 s, default 0.25 s).
    public static let hoverOpenDelay = SettingKey<Double>("island.hoverOpenDelay", default: 0.25)
    /// Close the open island when the pointer leaves it (CORE-05).
    public static let closeOnPointerExit = SettingKey<Bool>("island.closeOnPointerExit", default: true)
    /// Seconds after the pointer leaves before the island closes (CORE-05).
    public static let pointerExitCloseDelay = SettingKey<Double>("island.pointerExitCloseDelay", default: 0.35)
    /// Seconds the open island may sit untouched with the pointer elsewhere; 0 means never (CORE-05).
    public static let idleCloseTimeout = SettingKey<Double>("island.idleCloseTimeout", default: 8)
    /// Close the open island when the user clicks anywhere else (CORE-05).
    public static let closeOnClickOutside = SettingKey<Bool>("island.closeOnClickOutside", default: true)
    /// Whether ⌃⌥⌘⎋ force-quits the app (CORE-12).
    public static let emergencyShortcutEnabled = SettingKey<Bool>("app.emergencyShortcutEnabled", default: true)

    /// The range the hover delay slider allows, in seconds.
    public static let hoverOpenDelayRange: ClosedRange<Double> = 0...1.5
    /// The range the pointer-exit delay slider allows, in seconds.
    public static let pointerExitCloseDelayRange: ClosedRange<Double> = 0...1.5
    /// The idle-timeout choices offered in Settings, in seconds (0 = never).
    public static let idleCloseTimeoutChoices: [TimeInterval] = [0, 4, 8, 15, 30, 60]

    /// Every schema migration the core knows about. Empty until a release changes a stored format.
    public static let migrations: [SettingsMigration] = []
}
