// Foundation provides basic types.
import Foundation

/// Where the tab bar sits in the open island (CORE-07).
public enum TabBarPlacement: String, CaseIterable, Sendable, SettingValue {
    /// In the notch row, on the wing left of the notch.
    case besideNotch
    /// In its own row under the notch row.
    case header
    /// In a row along the bottom of the panel.
    case dock
}

/// Tab and header-button settings (CORE-06, CORE-07, CORE-08).
public enum TabSettings {
    /// The tab the island opens on; empty means the last one used (CORE-06).
    public static let defaultTab = SettingKey<String>("tabs.defaultTab", default: "")
    /// Open on the current activity's tab (Now Playing, Timer…) when one is active (CORE-06).
    public static let openOnActivity = SettingKey<Bool>("tabs.openOnActivity", default: true)
    /// The last tab shown, so "last used" survives a restart.
    public static let lastUsedTab = SettingKey<String>("tabs.lastUsed", default: "")
    /// The user's tab order; tabs not listed follow in their own order.
    public static let order = SettingKey<[String]>("tabs.order", default: [])
    /// Tabs moved out of the header into All Tools (everything else is a favorite).
    public static let unfavorited = SettingKey<[String]>("tabs.unfavorited", default: [])
    /// Tabs moved to the menu bar.
    public static let menuBar = SettingKey<[String]>("tabs.menuBar", default: [])
    /// Where the tab bar sits.
    public static let placement = SettingKey<TabBarPlacement>("tabs.placement", default: .besideNotch)
    /// Show each tab's name beside its icon.
    public static let showLabels = SettingKey<Bool>("tabs.showLabels", default: false)

    /// A tab's own panel width, set by dragging the panel corner; 0 uses the panel setting.
    /// - Parameter tabID: The tab.
    public static func width(forTab tabID: String) -> SettingKey<Double> {
        // One key per tab.
        SettingKey("tabs.size.\(tabID).width", default: 0)
    }

    /// A tab's own content height, set by dragging the panel corner; 0 uses the panel setting.
    /// - Parameter tabID: The tab.
    public static func height(forTab tabID: String) -> SettingKey<Double> {
        // One key per tab.
        SettingKey("tabs.size.\(tabID).height", default: 0)
    }

    /// The header buttons shown, in order (CORE-08).
    public static let headerButtons = SettingKey<[String]>(
        "header.buttons", default: [HeaderButtonID.pin, HeaderButtonID.settings])
    /// The buttons the user took off the island by hand, so turning their feature on doesn't bring them back.
    static let hiddenHeaderButtons = SettingKey<[String]>("header.hiddenButtons", default: [])
    /// Show a button's name while the pointer is on it (CORE-08).
    public static let headerHoverLabels = SettingKey<Bool>("header.hoverLabels", default: true)
}
