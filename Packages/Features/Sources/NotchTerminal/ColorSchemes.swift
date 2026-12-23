// AppKit provides colors.
import AppKit
// NotchKit stores settings.
import NotchKit
// SwiftTerm has its own kind of color.
import SwiftTerm

/// The colors of the terminal.
enum ColorScheme: String, CaseIterable, SettingValue {
    /// White on the island's own background.
    case island
    /// Catppuccin Mocha.
    case catppuccin
    /// Dracula.
    case dracula
    /// Gruvbox, dark.
    case gruvbox
    /// Nord.
    case nord
    /// One Dark.
    case oneDark
    /// Solarized, dark.
    case solarizedDark
    /// Solarized, light.
    case solarizedLight
    /// Tokyo Night.
    case tokyoNight

    /// Its name. The names of other people's schemes aren't translated.
    var displayName: String {
        // By scheme.
        switch self {
        // Ours.
        case .island: String(localized: "Island", bundle: .module)
        // Its name.
        case .catppuccin: "Catppuccin Mocha"
        // Its name.
        case .dracula: "Dracula"
        // Its name.
        case .gruvbox: "Gruvbox Dark"
        // Its name.
        case .nord: "Nord"
        // Its name.
        case .oneDark: "One Dark"
        // Its name.
        case .solarizedDark: "Solarized Dark"
        // Its name.
        case .solarizedLight: "Solarized Light"
        // Its name.
        case .tokyoNight: "Tokyo Night"
        }
    }

    /// The colors of a scheme.
    struct Palette {
        /// The background; nil shows the island's own.
        var background: UInt32?
        /// Text without a color of its own.
        var foreground: UInt32
        /// The cursor.
        var cursor: UInt32
        /// Selected text's background.
        var selection: UInt32
        /// Black, red, green, yellow, blue, magenta, cyan and white, then the same in bright.
        var ansi: [UInt32]
    }

    /// Its colors, as published by the people who made them.
    var palette: Palette {
        // By scheme.
        switch self {
        // Apple's system colors on black.
        case .island:
            Palette(
                background: nil, foreground: 0xF2F2F2, cursor: 0xF2F2F2, selection: 0x4A4A50,
                ansi: [
                    0x1C1C1E, 0xFF6961, 0x30D158, 0xFFD60A, 0x409CFF, 0xDA8FFF, 0x64D2FF, 0xD1D1D6,
                    0x7C7C80, 0xFF8A84, 0x5FE07F, 0xFFE34D, 0x70B6FF, 0xE5B0FF, 0x93E1FF, 0xFFFFFF,
                ])
        // Mocha.
        case .catppuccin:
            Palette(
                background: 0x1E1E2E, foreground: 0xCDD6F4, cursor: 0xF5E0DC, selection: 0x585B70,
                ansi: [
                    0x45475A, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xBAC2DE,
                    0x585B70, 0xF38BA8, 0xA6E3A1, 0xF9E2AF, 0x89B4FA, 0xF5C2E7, 0x94E2D5, 0xA6ADC8,
                ])
        // Dracula.
        case .dracula:
            Palette(
                background: 0x282A36, foreground: 0xF8F8F2, cursor: 0xF8F8F2, selection: 0x44475A,
                ansi: [
                    0x21222C, 0xFF5555, 0x50FA7B, 0xF1FA8C, 0xBD93F9, 0xFF79C6, 0x8BE9FD, 0xF8F8F2,
                    0x6272A4, 0xFF6E6E, 0x69FF94, 0xFFFFA5, 0xD6ACFF, 0xFF92DF, 0xA4FFFF, 0xFFFFFF,
                ])
        // Dark.
        case .gruvbox:
            Palette(
                background: 0x282828, foreground: 0xEBDBB2, cursor: 0xEBDBB2, selection: 0x504945,
                ansi: [
                    0x282828, 0xCC241D, 0x98971A, 0xD79921, 0x458588, 0xB16286, 0x689D6A, 0xA89984,
                    0x928374, 0xFB4934, 0xB8BB26, 0xFABD2F, 0x83A598, 0xD3869B, 0x8EC07C, 0xEBDBB2,
                ])
        // Nord.
        case .nord:
            Palette(
                background: 0x2E3440, foreground: 0xD8DEE9, cursor: 0xD8DEE9, selection: 0x434C5E,
                ansi: [
                    0x3B4252, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x88C0D0, 0xE5E9F0,
                    0x4C566A, 0xBF616A, 0xA3BE8C, 0xEBCB8B, 0x81A1C1, 0xB48EAD, 0x8FBCBB, 0xECEFF4,
                ])
        // One Dark.
        case .oneDark:
            Palette(
                background: 0x282C34, foreground: 0xABB2BF, cursor: 0x528BFF, selection: 0x3E4451,
                ansi: [
                    0x282C34, 0xE06C75, 0x98C379, 0xE5C07B, 0x61AFEF, 0xC678DD, 0x56B6C2, 0xABB2BF,
                    0x5C6370, 0xE06C75, 0x98C379, 0xE5C07B, 0x61AFEF, 0xC678DD, 0x56B6C2, 0xFFFFFF,
                ])
        // Dark.
        case .solarizedDark:
            Palette(
                background: 0x002B36, foreground: 0x839496, cursor: 0x839496, selection: 0x073642,
                ansi: Self.solarized)
        // The same colors on a light background.
        case .solarizedLight:
            Palette(
                background: 0xFDF6E3, foreground: 0x657B83, cursor: 0x657B83, selection: 0xEEE8D5,
                ansi: Self.solarized)
        // Night.
        case .tokyoNight:
            Palette(
                background: 0x1A1B26, foreground: 0xC0CAF5, cursor: 0xC0CAF5, selection: 0x283457,
                ansi: [
                    0x15161E, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xA9B1D6,
                    0x414868, 0xF7768E, 0x9ECE6A, 0xE0AF68, 0x7AA2F7, 0xBB9AF7, 0x7DCFFF, 0xC0CAF5,
                ])
        }
    }

    /// Both Solarized schemes share these.
    private static let solarized: [UInt32] = [
        0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
        0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3,
    ]

    /// Colors a terminal.
    /// - Parameter view: The terminal.
    @MainActor
    func apply(to view: TerminalView) {
        // The colors.
        let palette = palette
        // The sixteen that programs ask for by number.
        view.installColors(palette.ansi.map(Self.terminalColor))
        // Text.
        view.nativeForegroundColor = Self.color(palette.foreground)
        // Its background, or nothing over the island's own. Black, since programs may ask for it.
        view.nativeBackgroundColor =
            palette.background.map(Self.color) ?? NSColor(srgbRed: 0, green: 0, blue: 0, alpha: 0)
        // The cursor.
        view.caretColor = Self.color(palette.cursor)
        // Selected text.
        view.selectedTextBackgroundColor = Self.color(palette.selection)
    }

    /// A color for AppKit.
    /// - Parameter value: Red, green and blue, like 0xFF8800.
    static func color(_ value: UInt32) -> NSColor {
        // Each a byte.
        NSColor(
            srgbRed: CGFloat(value >> 16 & 0xFF) / 255, green: CGFloat(value >> 8 & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    /// A color for SwiftTerm.
    /// - Parameter value: Red, green and blue, like 0xFF8800.
    static func terminalColor(_ value: UInt32) -> SwiftTerm.Color {
        // Each a byte.
        SwiftTerm.Color(
            red8: UInt16(value >> 16 & 0xFF), green8: UInt16(value >> 8 & 0xFF), blue8: UInt16(value & 0xFF))
    }
}
