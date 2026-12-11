// NotchKit provides the settings page and row types.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Quick Search page in Settings.
extension QuickSearchFeature {
    /// The page: the switch, the default engine, the built-in keywords and the user's engines.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The engines heading.
        let engines = String(localized: "Engines", bundle: .module)
        // The custom heading.
        let custom = String(localized: "Your engines", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "magnifyingglass",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The default engine.
                SettingsRow(
                    id: "defaultEngine", title: String(localized: "Default engine", bundle: .module),
                    section: engines, keywords: ["default", "engine", "duckduckgo", "google", "search"]
                ) {
                    // A menu of every engine.
                    QuickSearchDefaultEngineRow(settings: settings)
                },
                // The built-in keywords.
                SettingsRow(
                    id: "keywords", title: String(localized: "Keywords", bundle: .module), section: engines,
                    keywords: ["keyword", "shortcut", "bang", "youtube", "github", "wikipedia"]
                ) {
                    // A list.
                    QuickSearchKeywordList()
                },
                // The user's engines.
                SettingsRow(
                    id: "customEngines", title: String(localized: "Your engines", bundle: .module), section: custom,
                    keywords: ["custom", "add", "engine", "template", "url"]
                ) {
                    // List and form.
                    QuickSearchCustomEnginesRow(settings: settings)
                },
            ])
    }
}

/// Picks the engine used when no keyword is typed, from the built-in and the user's engines.
struct QuickSearchDefaultEngineRow: View {
    /// The settings store.
    let settings: SettingsStore

    /// A menu.
    var body: some View {
        // Every engine, re-read so new custom engines appear.
        let engines = SearchEngines.all(
            custom: SearchEngines.decodeCustom(settings[QuickSearchSettings.customEngines]),
            builtIn: SearchEngines.builtIn(wikipediaLanguage: SearchEngines.currentWikipediaLanguage))
        // Bound to the setting.
        Picker(selection: settings.binding(QuickSearchSettings.defaultEngine)) {
            // One item per engine.
            ForEach(engines) { engine in
                // Its name.
                Text(verbatim: engine.name).tag(engine.id)
            }
        } label: {
            // The label.
            Text("Default engine", bundle: .module)
            // Why DuckDuckGo.
            Text(
                "Used when you don't type a keyword. DuckDuckGo doesn't keep a profile of your searches.",
                bundle: .module)
        }
        // A pop-up menu.
        .pickerStyle(.menu)
    }
}

/// The built-in engines and the keywords that pick them.
struct QuickSearchKeywordList: View {
    /// Keyword and name per line.
    var body: some View {
        // A small column.
        VStack(alignment: .leading, spacing: 4) {
            // How keywords work.
            Text("Type a keyword and a space before your search, like “yt cats”.", bundle: .module)
                // Dimmed.
                .foregroundStyle(.secondary)
            // One line per engine.
            ForEach(SearchEngines.builtIn(wikipediaLanguage: SearchEngines.currentWikipediaLanguage)) { engine in
                // Keyword, then name.
                HStack {
                    // The keyword, fixed width so names line up.
                    Text(verbatim: engine.keyword)
                        // Monospaced.
                        .font(.body.monospaced())
                        // A column.
                        .frame(width: 36, alignment: .leading)
                    // The name.
                    Text(verbatim: engine.name)
                }
            }
        }
    }
}

/// The user's engines, each removable, and a form to add one.
struct QuickSearchCustomEnginesRow: View {
    /// The settings store.
    let settings: SettingsStore
    /// The new engine's name.
    @State private var name = ""
    /// The new engine's keyword.
    @State private var keyword = ""
    /// The new engine's URL template.
    @State private var template = ""
    /// Why the last Add failed.
    @State private var problem: SearchEngineProblem?

    /// List, then form.
    var body: some View {
        // The saved engines.
        let engines = SearchEngines.decodeCustom(settings[QuickSearchSettings.customEngines])
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // None yet.
            if engines.isEmpty {
                // Say so.
                Text("You haven't added any engines.", bundle: .module)
                    // Dimmed.
                    .foregroundStyle(.secondary)
            }
            // One line per engine.
            ForEach(engines) { engine in
                // Keyword, name, template, remove.
                HStack {
                    // The keyword.
                    Text(verbatim: engine.keyword)
                        // Monospaced.
                        .font(.body.monospaced())
                        // A column.
                        .frame(width: 36, alignment: .leading)
                    // Name over template.
                    VStack(alignment: .leading) {
                        // The name.
                        Text(verbatim: engine.name)
                        // The template.
                        Text(verbatim: engine.template)
                            // Small.
                            .font(.caption)
                            // Dimmed.
                            .foregroundStyle(.secondary)
                            // One line.
                            .lineLimit(1)
                            // Cut in the middle so the "%s" end shows.
                            .truncationMode(.middle)
                    }
                    // Push the button right.
                    Spacer()
                    // Removes it.
                    Button {
                        // Take it out.
                        remove(engine)
                    } label: {
                        // A minus.
                        Image(systemName: "minus.circle")
                    }
                    // No bezel.
                    .buttonStyle(.borderless)
                    // Named for VoiceOver.
                    .accessibilityLabel(Text("Remove \(engine.name)", bundle: .module))
                }
            }
            // The form.
            addForm
        }
    }

    /// Fields for a new engine and the Add button.
    private var addForm: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // Name and keyword side by side.
            HStack {
                // The name.
                TextField(text: $name, prompt: Text("Name", bundle: .module)) {
                    // The label, for VoiceOver.
                    Text("Name", bundle: .module)
                }
                // Bordered, with the hint inside rather than as a form label.
                .textFieldStyle(.roundedBorder)
                // The hint says what the field is.
                .labelsHidden()
                // The keyword.
                TextField(text: $keyword, prompt: Text("Keyword", bundle: .module)) {
                    // The label, for VoiceOver.
                    Text("Keyword", bundle: .module)
                }
                // Bordered, with the hint inside rather than as a form label.
                .textFieldStyle(.roundedBorder)
                // The hint says what the field is.
                .labelsHidden()
                // Short.
                .frame(width: 90)
            }
            // The template, full width.
            TextField(
                text: $template, prompt: Text("URL with \(SearchEngines.placeholder) for the search", bundle: .module)
            ) {
                // The label, for VoiceOver.
                Text("URL with \(SearchEngines.placeholder) for the search", bundle: .module)
            }
            // Bordered, with the hint inside rather than as a form label.
            .textFieldStyle(.roundedBorder)
            // The hint says what the field is.
            .labelsHidden()
            // The example and the button.
            HStack {
                // The problem, or an example.
                if let problem {
                    // What's wrong.
                    Text(problem.message)
                        // Small.
                        .font(.caption)
                        // Orange.
                        .foregroundStyle(.orange)
                } else {
                    // An example template, as typed.
                    Text(verbatim: "https://example.com/search?q=%s")
                        // Small.
                        .font(.caption)
                        // Dimmed.
                        .foregroundStyle(.secondary)
                }
                // Push the button right.
                Spacer()
                // Adds the engine.
                Button {
                    // Check and add.
                    add()
                } label: {
                    // Label.
                    Text("Add Engine", bundle: .module)
                }
                // Off until something is typed.
                .disabled(name.isEmpty && keyword.isEmpty && template.isEmpty)
            }
        }
        // Editing clears an old problem.
        .onChange(of: [name, keyword, template]) { problem = nil }
    }

    /// Checks the form and saves the engine.
    private func add() {
        // The user's engines now.
        let custom = SearchEngines.decodeCustom(settings[QuickSearchSettings.customEngines])
        // Every engine, for the keyword check.
        let all = SearchEngines.all(
            custom: custom, builtIn: SearchEngines.builtIn(wikipediaLanguage: SearchEngines.currentWikipediaLanguage))
        // Validate.
        switch SearchEngines.validate(name: name, keyword: keyword, template: template, existing: all) {
        // Good.
        case .success(let engine):
            // Save it after the others.
            settings[QuickSearchSettings.customEngines] = SearchEngines.encodeCustom(custom + [engine])
            // Clear the form.
            name = ""
            // The keyword too.
            keyword = ""
            // And the template.
            template = ""
        // Not yet.
        case .failure(let reason):
            // Show why.
            problem = reason
        }
    }

    /// Removes an engine, moving the default back to DuckDuckGo if it was the default.
    /// - Parameter engine: The engine.
    private func remove(_ engine: SearchEngine) {
        // Everything except it.
        let remaining = SearchEngines.decodeCustom(settings[QuickSearchSettings.customEngines]).filter {
            // Keep the others.
            $0.id != engine.id
        }
        // Save.
        settings[QuickSearchSettings.customEngines] = SearchEngines.encodeCustom(remaining)
        // A removed default falls back to DuckDuckGo.
        if settings[QuickSearchSettings.defaultEngine] == engine.id {
            // The built-in default.
            settings.reset(QuickSearchSettings.defaultEngine)
        }
    }
}
