// SwiftUI provides the rows.
import SwiftUI

extension CoreSettingsPages {
    /// The Language page (APP-04): 12 or 24 hours, and which language, if the app has more than one.
    /// - Parameter languages: The languages the app has.
    static func language(languages: [Languages.Shipped] = Languages.shipped) -> SettingsPage {
        // Both are among the app's own settings.
        let choice = LanguageChoice()
        // The hours.
        let hours = SettingsRow(
            id: "hourCycle", title: String(localized: "Time format", bundle: .texts),
            keywords: ["12", "24", "clock", "am", "pm", "hours"]
        ) { HourCycleRow(choice: choice) }
        // With one language there's nothing to choose, so neither the page nor the search speaks of languages.
        guard languages.count > 1 else {
            // The same page, so links to it stay right.
            return SettingsPage(
                id: CorePageID.language, title: String(localized: "12 or 24 Hours", bundle: .texts),
                systemImage: "clock", order: 5, rows: [hours])
        }
        // With several.
        return SettingsPage(
            id: CorePageID.language, title: String(localized: "Language & Time", bundle: .texts),
            systemImage: "globe", order: 5,
            rows: [
                // The language, which is also found by its own name.
                SettingsRow(
                    id: "language", title: String(localized: "Language", bundle: .texts),
                    keywords: ["translation", "locale", "region"] + languages.map(\.name)
                ) { LanguageRow(choice: choice, languages: languages) },
                // The time format.
                hours,
                // Translating.
                SettingsRow(
                    id: "translate", title: String(localized: "Help with a translation", bundle: .texts),
                    keywords: ["contribute", "github", "correct", "mistake"]
                ) { TranslateRow() },
            ])
    }
}

/// A button that appears when a choice needs a restart.
private struct RestartToApply: View {
    /// Whether the running app differs from the choice.
    let isNeeded: Bool

    /// A note and the button, or nothing.
    var body: some View {
        // Only then.
        if isNeeded {
            // Side by side.
            HStack {
                // Why.
                Text("BetterNotchOut has to restart to use it.", bundle: .texts)
                    // Quiet.
                    .font(.callout).foregroundStyle(.secondary)
                // To the other side.
                Spacer()
                // At once; everything is saved anyway.
                Button {
                    AppLifecycle.restart()
                } label: {
                    Text("Restart Now", bundle: .texts)
                }
            }
        }
    }
}

/// The language picker.
struct LanguageRow: View {
    /// Where the choice is kept.
    let choice: LanguageChoice
    /// What there is to choose from.
    let languages: [Languages.Shipped]
    /// What the app speaks right now.
    var current = Languages.current
    /// The chosen one, for the picker; empty for the Mac's.
    @State private var selected: String?

    /// The language after the next start.
    private var next: String {
        // The chosen one, or whichever of the Mac's languages the app has.
        let wanted = selected ?? choice.language ?? ""
        // Asked the same way macOS will.
        return wanted.isEmpty
            ? Bundle.preferredLocalizations(from: languages.map(\.id), forPreferences: Self.languagesOfTheMac).first
                ?? "en" : wanted
    }

    /// The Mac's languages, without the app's own choice.
    private static var languagesOfTheMac: [String] {
        // The settings all apps share.
        UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[LanguageChoice.languagesKey]
            as? [String] ?? ["en"]
    }

    /// The picker, what to expect from the translation, and a button to restart.
    var body: some View {
        // Changes are written at once.
        Picker(
            selection: Binding {
                // What's stored, until the user changes it here.
                selected ?? choice.language ?? ""
            } set: { code in
                // For the picker.
                selected = code
                // For macOS.
                choice.setLanguage(code.isEmpty ? nil : code)
            }
        ) {
            // The usual one.
            Text("Same as the Mac", bundle: .texts).tag("")
            // Apart.
            Divider()
            // Each in its own words, so everybody finds theirs.
            ForEach(languages) { Text(verbatim: $0.name).tag($0.id) }
        } label: {
            // What it is.
            Text("Language", bundle: .texts)
            // Honest about the quality.
            if let language = languages.first(where: { $0.id == next }), language.isMachineMade {
                // Nobody has read it yet.
                Text("Translated by a machine. Nobody has checked it yet.", bundle: .texts)
            }
        }
        // Now or later.
        RestartToApply(isNeeded: next != current)
    }
}

/// 12 or 24 hours.
private struct HourCycleRow: View {
    /// Where the choice is kept.
    let choice: LanguageChoice
    /// The chosen one, once the user changed it here.
    @State private var selected: LanguageChoice.HourCycle?
    /// What was chosen when the page opened.
    @State private var before: LanguageChoice.HourCycle?

    /// The picker and a button to restart.
    var body: some View {
        // Changes are written at once.
        Picker(
            selection: Binding {
                // What's stored, until the user changes it here.
                selected ?? choice.hourCycle
            } set: { cycle in
                // To know whether anything changed.
                before = before ?? choice.hourCycle
                // For the picker.
                selected = cycle
                // For macOS.
                choice.setHourCycle(cycle)
            }
        ) {
            // As in System Settings.
            Text("Same as the Mac", bundle: .texts).tag(LanguageChoice.HourCycle.automatic)
            // With a noon to tell them apart.
            Text("12 hours", bundle: .texts).tag(LanguageChoice.HourCycle.twelve)
            // Without.
            Text("24 hours", bundle: .texts).tag(LanguageChoice.HourCycle.twentyFour)
        } label: {
            // What it is.
            Text("Time format", bundle: .texts)
            // Where it shows.
            Text("For every time in BetterNotchOut. Other apps aren't changed.", bundle: .texts)
        }
        // Now or later.
        RestartToApply(isNeeded: before != nil && before != selected)
    }
}

/// How people can correct a translation or add one.
private struct TranslateRow: View {
    /// The instructions.
    private let guide = URL(string: "https://github.com/zakiaminn/BetterNotchOut/tree/main/App/Languages")

    /// A sentence and a link.
    var body: some View {
        // The usual row.
        LabeledContent {
            // In the browser.
            if let guide { Link(destination: guide) { Text("Open on GitHub", bundle: .texts) } }
        } label: {
            // What it is.
            Text("Help with a translation", bundle: .texts)
            // How easy it is.
            Text("Each language is one text file. Corrections and new languages are welcome.", bundle: .texts)
        }
    }
}
