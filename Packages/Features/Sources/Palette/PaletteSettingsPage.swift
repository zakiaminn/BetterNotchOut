// NotchKit provides the settings page and rows.
import NotchKit
// SwiftUI provides the button and explanation.
import SwiftUI

extension PaletteFeature {
    /// The Command Palette page in Settings.
    /// - Parameter context: The settings context.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The store.
        let settings = context.settings
        // The sections.
        let keyboard = String(localized: "Keyboard", bundle: .module)
        // What it finds.
        let results = String(localized: "Results", bundle: .module)
        // Row titles.
        let open = String(localized: "Open the palette", bundle: .module)
        // Files.
        let files = String(localized: "Search files", bundle: .module)
        // Money.
        let currency = String(localized: "Convert currencies", bundle: .module)
        // The past.
        let remembers = String(localized: "Show what I use most first", bundle: .module)
        // Forgetting.
        let clear = String(localized: "Clear what it remembers", bundle: .module)
        // What to type.
        let examples = String(localized: "Things to try", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "command",
            order: FeatureSettingsPages.order,
            rows: [
                // On or off.
                context.enabledRow(),
                // The shortcut.
                SettingsRow(id: "open", title: open, section: keyboard, keywords: ["shortcut", "hotkey"]) {
                    // Recordable.
                    FeatureShortcutRow(openShortcut, title: open)
                },
                // What to type.
                SettingsRow(
                    id: "examples", title: examples, section: keyboard,
                    keywords: ["calculator", "units", "translate", "search"]
                ) {
                    // Each kind once.
                    Text(
                        "⌘K opens it while the island is open. Try “15% of 80”, “90 f to c”, “50 usd in eur”, “yt lofi”, or “good morning to french”.",
                        bundle: .module
                    )
                    // Smaller.
                    .font(.callout)
                    // Quieter.
                    .foregroundStyle(.secondary)
                },
                // Files.
                SettingsRow(id: "files", title: files, section: results, keywords: ["spotlight", "documents"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: PaletteSettings.searchesFiles, title: files,
                        detail: String(
                            localized: "Asks this Mac's Spotlight index for names in your home folder.", bundle: .module
                        ))
                },
                // Money.
                SettingsRow(id: "currency", title: currency, section: results, keywords: ["exchange rate", "money"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: PaletteSettings.convertsCurrency, title: currency,
                        detail: String(
                            localized:
                                "Fetches the European Central Bank's daily rates from frankfurter.dev when you convert money. What you type isn't sent.",
                            bundle: .module))
                },
                // The past.
                SettingsRow(id: "remembers", title: remembers, section: results, keywords: ["history", "recent"]) {
                    // On or off.
                    SettingToggleRow(
                        settings: settings, key: PaletteSettings.remembers, title: remembers,
                        detail: String(localized: "Kept on this Mac only.", bundle: .module))
                },
                // Forgetting.
                SettingsRow(id: "clear", title: clear, section: results, keywords: ["history", "recent", "reset"]) {
                    // A button.
                    LabeledContent(clear) {
                        // Right away.
                        Button(String(localized: "Clear", bundle: .module)) { settings[PaletteSettings.history] = "" }
                    }
                },
            ])
    }
}
