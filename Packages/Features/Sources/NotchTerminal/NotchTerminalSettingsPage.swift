// NotchKit provides the settings page.
import NotchKit
// SwiftUI draws the rows.
import SwiftUI

/// The Terminal page in Settings.
extension NotchTerminalFeature {
    /// The page: the switch, its looks, the keyboard and the user's terminal app.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // How it looks.
        let looks = String(localized: "Looks", bundle: .module)
        // How it's used.
        let use = String(localized: "Use", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "apple.terminal",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch first.
                context.enabledRow(),
                // The colors.
                SettingsRow(
                    id: "scheme", title: String(localized: "Colors", bundle: .module), section: looks,
                    keywords: ["scheme", "theme", "color"] + ColorScheme.allCases.map(\.displayName)
                ) {
                    // One of several.
                    ChoicePickerRow(
                        settings: settings, key: TerminalSettings.scheme,
                        title: String(localized: "Colors", bundle: .module),
                        choices: ColorScheme.allCases.map { SettingChoice($0, $0.displayName) })
                },
                // The font.
                SettingsRow(
                    id: "font", title: String(localized: "Font", bundle: .module), section: looks,
                    keywords: ["nerd font", "powerline", "powerlevel10k", "icons", "family"]
                ) {
                    // One of the installed ones.
                    FontRow(settings: settings)
                },
                // Its size.
                SettingsRow(
                    id: "fontSize", title: String(localized: "Text size", bundle: .module), section: looks,
                    keywords: ["zoom", "bigger", "smaller"]
                ) {
                    // A slider.
                    NumberSliderRow(
                        settings: settings, key: TerminalSettings.fontSize,
                        title: String(localized: "Text size", bundle: .module), range: TerminalSettings.sizes, step: 1,
                        format: NumberSliderRow.points)
                },
                // The Meta key.
                SettingsRow(
                    id: "optionIsMeta", title: String(localized: "Use ⌥ as the Meta key", bundle: .module),
                    section: use,
                    keywords: ["option", "alt", "meta", "emacs", "keyboard"]
                ) {
                    // Its switch.
                    SettingToggleRow(
                        settings: settings, key: TerminalSettings.optionIsMeta,
                        title: String(localized: "Use ⌥ as the Meta key", bundle: .module),
                        detail: String(
                            localized:
                                "For Emacs and similar programs. Characters that need ⌥, such as @ or [ on some keyboards, can't be typed then.",
                            bundle: .module))
                },
                // The other terminal.
                SettingsRow(
                    id: "app", title: String(localized: "Your terminal app", bundle: .module), section: use,
                    keywords: ["iterm", "ghostty", "warp", "kitty", "folder", "open"]
                ) {
                    // One of the installed ones.
                    TerminalAppRow(settings: settings)
                },
                // The keys.
                SettingsRow(
                    id: "keys", title: String(localized: "Keys", bundle: .module), section: use,
                    keywords: ["shortcut", "clear", "copy", "paste", "find", "zoom", "esc"]
                ) {
                    // In words.
                    Text(
                        "⌘K clears, ⌘C copies, ⌘V pastes, ⌘F finds, ⌘+ and ⌘− change the text size, and ⌘W closes the island. While you type in the terminal, Esc goes to the shell and the island stays open until you click elsewhere.",
                        bundle: .module
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                },
                // What becomes of the shell.
                SettingsRow(
                    id: "shell", title: String(localized: "The shell", bundle: .module), section: use,
                    keywords: ["zsh", "quit", "background", "process"]
                ) {
                    // In words.
                    Text(
                        "The shell starts when you first open the tab and keeps running while the island is closed. It ends when you quit the app or turn this off, and so does everything that still runs in it.",
                        bundle: .module
                    )
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                },
            ])
    }
}

/// Picks one of the installed fonts.
private struct FontRow: View {
    /// The settings.
    let settings: SettingsStore
    /// The fonts, looked up once when the row is shown.
    @State private var families: [String] = []

    /// The list, and what's used without a choice.
    var body: some View {
        // The one that's picked automatically.
        let nerdFont = TerminalFonts.nerdFont(in: families)
        // A menu.
        Picker(selection: settings.binding(TerminalSettings.font)) {
            // Automatic.
            Text("Automatic", bundle: .module).tag("")
            // Apart.
            Divider()
            // Each.
            ForEach(families, id: \.self) { Text(verbatim: $0).tag($0) }
        } label: {
            // Its name.
            Text("Font", bundle: .module)
            // What automatic means here.
            if let nerdFont {
                // The one with icons.
                Text("Automatic uses \(nerdFont), which has the icons that many prompts need.", bundle: .module)
            } else if !families.isEmpty {
                // How to get one.
                Text(
                    "Prompts like Powerlevel10k need the icons of a Nerd Font. None is installed; once one is, Automatic uses it.",
                    bundle: .module)
            }
        }
        .onAppear { families = TerminalFonts.families() }
    }
}

/// Picks one of the installed terminal apps.
private struct TerminalAppRow: View {
    /// The settings.
    let settings: SettingsStore
    /// The apps, looked up once when the row is shown.
    @State private var apps: [TerminalApps.App] = []

    /// The list.
    var body: some View {
        // A menu.
        Picker(selection: settings.binding(TerminalSettings.app)) {
            // Each.
            ForEach(apps) { Text(verbatim: $0.name).tag($0.id) }
        } label: {
            // Its name.
            Text("Your terminal app", bundle: .module)
            // What it's for.
            Text("Opens the folder you're in when you click the window button in the tab.", bundle: .module)
        }
        .onAppear { apps = TerminalApps.installed() }
    }
}
