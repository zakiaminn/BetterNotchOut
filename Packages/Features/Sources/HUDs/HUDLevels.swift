// Foundation provides String(localized:).
import Foundation
// NotchKit provides SystemKeyPress and SettingKey.
import NotchKit

/// The HUDs feature's settings.
enum HUDSettings {
    /// Replace the volume overlay.
    static let volume = SettingKey<Bool>("huds.volume", default: true)
    /// Replace the display brightness overlay.
    static let brightness = SettingKey<Bool>("huds.brightness", default: true)
    /// Replace the keyboard backlight overlay.
    static let backlight = SettingKey<Bool>("huds.backlight", default: true)
    /// Show a popup when Caps Lock turns on or off.
    static let capsLock = SettingKey<Bool>("huds.capsLock", default: true)
    /// Draw 16 segments like macOS, or one smooth bar.
    static let style = SettingKey<String>("huds.style", default: HUDStyle.steps.rawValue)
    /// Play the volume feedback sound on each press.
    static let sounds = SettingKey<Bool>("huds.sounds", default: false)
    /// Keep the feedback sound quiet while a Focus is on.
    static let quietInFocus = SettingKey<Bool>("huds.quietInFocus", default: true)
}

/// How a HUD draws its level.
enum HUDStyle: String, CaseIterable, Sendable {
    /// 16 segments, like the macOS overlay.
    case steps
    /// One smooth bar.
    case bar

    /// The segments to draw, or nil for a smooth bar.
    var segments: Int? {
        // Only the stepped style has segments.
        self == .steps ? HUDLevels.steps : nil
    }
}

/// Which special keys the HUDs swallow right now. Read on the event tap's thread, so it's a
/// plain value kept behind a lock.
struct HUDKeyPolicy: Equatable, Sendable {
    /// Volume and mute keys (only while the default output's volume can be changed).
    var volume = false
    /// Display brightness keys (only while the display's brightness can be changed).
    var brightness = false
    /// Keyboard backlight keys (only while a backlit keyboard is found).
    var backlight = false

    /// Whether to swallow a key (and handle it ourselves).
    /// - Parameter key: The key.
    func swallows(_ key: SystemKeyPress.Key) -> Bool {
        // Pick by the key's group.
        switch key {
        // Volume.
        case .volumeUp, .volumeDown, .mute: volume
        // Display brightness.
        case .brightnessUp, .brightnessDown: brightness
        // Keyboard backlight.
        case .backlightUp, .backlightDown, .backlightToggle: backlight
        }
    }

    /// Whether any key is swallowed, so the tap is needed at all.
    var swallowsAny: Bool {
        // Any of the three.
        volume || brightness || backlight
    }
}

/// The arithmetic and wording the HUDs share.
enum HUDLevels {
    /// Steps on the full range, like the macOS overlay.
    static let steps = 16
    /// Steps when Shift and Option are held (quarter steps).
    static let fineSteps = 64
    /// How long a HUD stays up after the last press, in seconds.
    static let duration: TimeInterval = 1.5
    /// The popup group all level HUDs share, so pressing keys updates one popup in place.
    static let group = "huds.level"

    /// The next level one step up or down, snapped to the step grid.
    /// - Parameters:
    ///   - level: The current level, from 0 to 1.
    ///   - up: True for up.
    ///   - fine: True for quarter steps.
    /// - Returns: The new level, from 0 to 1.
    static func step(from level: Float, up: Bool, fine: Bool) -> Float {
        // How many steps span the range.
        let count = Float(fine ? fineSteps : steps)
        // Where the level sits on the grid (a small margin absorbs rounding noise).
        let position = level * count
        // The next grid point above, or below.
        let target = up ? (position + 0.001).rounded(.down) + 1 : (position - 0.001).rounded(.up) - 1
        // Within the range.
        return min(max(target, 0), count) / count
    }

    /// A level as a whole percentage.
    /// - Parameter level: From 0 to 1.
    static func percent(_ level: Float) -> Int {
        // Rounded to the nearest percent.
        Int((level * 100).rounded())
    }

    /// The speaker symbol for a volume.
    /// - Parameters:
    ///   - level: From 0 to 1.
    ///   - muted: Whether the device is muted.
    static func volumeSymbol(level: Float, muted: Bool) -> String {
        // Muted or silent.
        if muted || level <= 0 { return "speaker.slash.fill" }
        // Low.
        if level < 1 / 3 { return "speaker.wave.1.fill" }
        // Middle.
        if level < 2 / 3 { return "speaker.wave.2.fill" }
        // High.
        return "speaker.wave.3.fill"
    }

    /// The sun symbol for a display brightness.
    /// - Parameter level: From 0 to 1.
    static func brightnessSymbol(level: Float) -> String {
        // Dim or bright.
        level < 0.5 ? "sun.min.fill" : "sun.max.fill"
    }

    /// The light symbol for a keyboard backlight.
    /// - Parameter level: From 0 to 1.
    static func backlightSymbol(level: Float) -> String {
        // Dim (or off) or bright.
        level < 0.5 ? "light.min" : "light.max"
    }

    /// What VoiceOver reads for a volume HUD.
    /// - Parameters:
    ///   - level: From 0 to 1.
    ///   - muted: Whether the device is muted.
    static func volumeTitle(level: Float, muted: Bool) -> String {
        // Muted says so.
        if muted { return String(localized: "Muted", bundle: .module) }
        // Else the percentage.
        return String(localized: "Volume \(percent(level))%", bundle: .module)
    }

    /// What VoiceOver reads for a display brightness HUD.
    /// - Parameter level: From 0 to 1.
    static func brightnessTitle(level: Float) -> String {
        // The percentage.
        String(localized: "Brightness \(percent(level))%", bundle: .module)
    }

    /// What VoiceOver reads for a keyboard backlight HUD.
    /// - Parameter level: From 0 to 1.
    static func backlightTitle(level: Float) -> String {
        // The percentage.
        String(localized: "Keyboard brightness \(percent(level))%", bundle: .module)
    }
}
