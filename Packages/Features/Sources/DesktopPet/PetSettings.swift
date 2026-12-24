// Foundation provides localized strings.
import Foundation
// NotchKit provides typed settings.
import NotchKit

/// How large the pet is.
enum PetSize: String, SettingValue, CaseIterable {
    /// Two points for a pixel.
    case small
    /// Three.
    case medium
    /// Four.
    case large

    /// The points for each pixel.
    var scale: CGFloat {
        // One each.
        switch self {
        // Two.
        case .small: 2
        // Three.
        case .medium: 3
        // Four.
        case .large: 4
        }
    }
}

/// How often the pet does something.
enum PetPace: String, SettingValue, CaseIterable {
    /// Every few minutes.
    case calm
    /// About once a minute.
    case normal
    /// More often.
    case lively

    /// How much longer or shorter its breaks are.
    var factor: Double {
        // One each.
        switch self {
        // Twice as long.
        case .calm: 2.2
        // As they are.
        case .normal: 1
        // Half.
        case .lively: 0.5
        }
    }
}

/// Settings of the pet. The pet itself is in a file.
enum PetSettings {
    /// Whether it's out on the screen. Its room is always open.
    static let isOut = SettingKey<Bool>("desktopPet.isOut", default: true)
    /// How large it is.
    static let size = SettingKey<PetSize>("desktopPet.size", default: .medium)
    /// Whether it lives on the desktop, behind all windows.
    static let isBehind = SettingKey<Bool>("desktopPet.isBehindWindows", default: false)
    /// How often it does something.
    static let pace = SettingKey<PetPace>("desktopPet.pace", default: .normal)
    /// Whether it stays where it is.
    static let isPinned = SettingKey<Bool>("desktopPet.isPinned", default: false)
    /// Whether it's quiet during a Focus.
    static let quietInFocus = SettingKey<Bool>("desktopPet.quietInFocus", default: true)
    /// Whether it's quiet during a Pomodoro.
    static let quietInPomodoro = SettingKey<Bool>("desktopPet.quietInPomodoro", default: true)
    /// Whether it sleeps at night.
    static let bedtime = SettingKey<Bool>("desktopPet.bedtime", default: true)
    /// Whether it may climb onto windows.
    static let rides = SettingKey<Bool>("desktopPet.rides", default: false)
    /// Whether it may go to other displays.
    static let visits = SettingKey<Bool>("desktopPet.visits", default: false)
    /// Where it was last, from 0 to 1.
    static let place = SettingKey<Double>("desktopPet.place", default: 0.8)
    /// The display it was on.
    static let display = SettingKey<String>("desktopPet.display", default: "")
}
