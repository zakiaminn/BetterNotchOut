// Foundation provides basic types.
import Foundation

/// When the island steps aside for full-screen apps (BEH-03).
public enum FullScreenVisibility: String, CaseIterable, Sendable, SettingValue {
    /// Stay on screen over full-screen apps.
    case show
    /// Hide on a display while any app is full screen there.
    case hideAll
    /// Hide only while the full-screen app is playing video.
    case hideForMedia
}

/// Whether the island shows up in screenshots, recordings and screen sharing (BEH-05).
public enum CapturePrivacy: String, CaseIterable, Sendable, SettingValue {
    /// Captured like any window.
    case visible
    /// Left out of captures; still visible on your screen.
    case hiddenFromCaptures
    /// Left out of captures, and taken off the screen while one is running.
    case hiddenEverywhere
}

/// Behavior and visibility settings (BEH-*), plus the M1 opening extras (CORE-04).
public enum BehaviorSettings {
    /// The resting island isn't drawn until the pointer reaches it; popups still show (BEH-01).
    public static let invisibleUntilHover = SettingKey<Bool>("beh.invisibleUntilHover", default: false)
    /// Hide when the front app's menus reach the island; needs Accessibility (BEH-02).
    public static let hideWhenMenusOverlap = SettingKey<Bool>("beh.hideWhenMenusOverlap", default: false)
    /// Full-screen apps (BEH-03).
    public static let fullScreen = SettingKey<FullScreenVisibility>("beh.fullScreen", default: .hideForMedia)
    /// Leave Mission Control and App Exposé alone by fading out of them (BEH-03).
    public static let hideInMissionControl = SettingKey<Bool>("beh.hideInMissionControl", default: true)
    /// Bundle IDs of apps the island hides in while they're in front (BEH-04).
    public static let hiddenApps = SettingKey<[String]>("beh.hiddenApps", default: [])
    /// Screenshots, recordings and screen sharing (BEH-05).
    public static let capturePrivacy = SettingKey<CapturePrivacy>("beh.capturePrivacy", default: .visible)
    /// Hide the island on displays that are mirrored (BEH-05).
    public static let hideWhileMirroring = SettingKey<Bool>("beh.hideWhileMirroring", default: true)
    /// Two-finger swipes over the island open, close and change tabs (BEH-07).
    public static let swipeGestures = SettingKey<Bool>("beh.swipeGestures", default: true)
    /// Open with a double-click instead of a single click (CORE-04).
    public static let doubleClickToOpen = SettingKey<Bool>("beh.doubleClickToOpen", default: false)
}

/// Settings for multiple displays (CORE-03).
public enum DisplaySettings {
    /// Whether a display shows the island, keyed by its stable UUID. New displays show it.
    /// - Parameter displayKey: `DisplayIdentity.key` of the display.
    public static func enabled(forDisplay displayKey: String) -> SettingKey<Bool> {
        // One switch per display.
        SettingKey("display.\(displayKey).enabled", default: true)
    }

    /// Popups appear only on the display with the pointer, instead of on every display.
    public static let popupsFollowPointer = SettingKey<Bool>("displays.popupsFollowPointer", default: true)
}

/// Settings for development and testing only; not shown in Settings.
public enum DebugSettings {
    /// Treat every display as notch-less, to check the floating pill and clock on a notched Mac:
    /// `defaults write io.github.zakiaminn.betternotchout.dev debug.simulateNoNotch -bool YES`.
    public static let simulateNoNotch = SettingKey<Bool>("debug.simulateNoNotch", default: false)
}
