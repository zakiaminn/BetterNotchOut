// NotchKit provides SettingKey.
import NotchKit

/// How the Home grid picks its number of columns (HOME-01).
enum HomeColumnMode: String, CaseIterable, Sendable, SettingValue {
    /// As many columns as fit at the minimum card width.
    case automatic
    /// The count the user chose.
    case fixed
}

/// The Home tab's settings.
enum HomeSettings {
    /// The saved card order, sizes and choices, as JSON (`HomeLayout`).
    static let layout = SettingKey<String>("home.layout", default: "")
    /// Automatic or fixed columns.
    static let columnMode = SettingKey<HomeColumnMode>("home.columnMode", default: .automatic)
    /// The column count in fixed mode.
    static let columns = SettingKey<Int>("home.columns", default: 4)
    /// The allowed column counts.
    static let columnRange: ClosedRange<Int> = 1...8
    /// The narrowest a column may be in automatic mode, in points.
    static let minimumCardWidth = SettingKey<Double>("home.minimumCardWidth", default: 120)
    /// The allowed minimum widths.
    static let minimumCardWidthRange: ClosedRange<Double> = 80...240
    /// The height of one grid row, in points.
    static let rowHeight = SettingKey<Double>("home.rowHeight", default: 64)
    /// The allowed row heights.
    static let rowHeightRange: ClosedRange<Double> = 44...140
}
