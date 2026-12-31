// NotchKit provides the settings page.
import NotchKit
// SwiftUI draws the rows.
import SwiftUI

/// The AI Usage page in Settings.
extension AIUsageFeature {
    /// The page: the switch, the agents, warnings and accounts.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // The switch, then everything else.
        let rows = [context.enabledRow()] + agentRows(settings) + warningRows(settings) + accountRows(settings)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "chart.bar.xaxis",
            order: FeatureSettingsPages.order, rows: rows)
    }

    /// Whose logs are read, and what's shown of them.
    /// - Parameter settings: The settings.
    private static func agentRows(_ settings: SettingsStore) -> [SettingsRow] {
        // The section.
        let section = String(localized: "Agents", bundle: .texts)
        // Those most people use; the others wait under "More options".
        let common: Set<AgentTool> = [.claudeCode, .codex, .cursor]
        // A switch for each agent.
        var rows = AgentTool.allCases.map { tool in
            // Found by name.
            SettingsRow(
                id: "reads.\(tool.rawValue)", title: tool.displayName, section: section,
                keywords: ["log", "agent", "cost", "tokens", tool.rawValue], isMore: !common.contains(tool)
            ) {
                // Its switch.
                SettingToggleRow(
                    settings: settings, key: AIUsageSettings.reads(tool), title: tool.displayName, detail: detail(tool))
            }
        }
        // Names of folders.
        rows.append(
            SettingsRow(
                id: "hidesProjects", title: String(localized: "Hide project names", bundle: .texts), section: section,
                keywords: ["privacy", "personal", "screen sharing", "folder"], isMore: true
            ) {
                // Its switch.
                SettingToggleRow(
                    settings: settings, key: AIUsageSettings.hidesProjects,
                    title: String(localized: "Hide project names", bundle: .texts),
                    detail: String(
                        localized: "Shows “Project 1” instead of a folder's name, for screen sharing.", bundle: .texts)
                )
            })
        // How it works.
        rows.append(
            SettingsRow(
                id: "privacy", title: String(localized: "Where the numbers come from", bundle: .texts),
                section: section, keywords: ["privacy", "price", "estimate", "log"], isMore: true
            ) {
                // In words.
                note(
                    Text(
                        "The numbers come from the logs these programs keep on this Mac. They are read here and never sent anywhere. Costs are an estimate at the public API prices, not a bill: with a subscription you pay the same however much you use.",
                        bundle: .texts))
            })
        // Together.
        return rows
    }

    /// What's special about an agent's numbers.
    /// - Parameter tool: The agent.
    private static func detail(_ tool: AgentTool) -> String? {
        // Only where something is.
        switch tool {
        // It says nothing about limits until one is reached.
        case .claudeCode:
            // Honest about it.
            String(localized: "Its log mentions a limit only once it's reached.", bundle: .texts)
        // It has them.
        case .codex: String(localized: "Its log also says how much of each limit is used.", bundle: .texts)
        // It doesn't count.
        case .cursor:
            // A guess.
            String(localized: "A low guess from the length of the text: Cursor doesn't log tokens.", bundle: .texts)
        // The rest is plain.
        case .copilot: String(localized: "GitHub Copilot in the terminal.", bundle: .texts)
        // No folder in its logs.
        case .antigravity: String(localized: "Its log doesn't name the project.", bundle: .texts)
        // Nothing to say.
        case .gemini: nil
        }
    }

    /// When to warn.
    /// - Parameter settings: The settings.
    private static func warningRows(_ settings: SettingsStore) -> [SettingsRow] {
        // The section.
        let section = String(localized: "Limits", bundle: .texts)
        // What people look for.
        let words = ["limit", "warning", "alert", "quota", "reset", "budget"]
        // In order.
        return [
            // Popups.
            SettingsRow(
                id: "warns", title: String(localized: "Warn about limits", bundle: .texts), section: section,
                keywords: words + ["sound"]
            ) {
                // Its switch.
                SettingToggleRow(
                    settings: settings, key: AIUsageSettings.warns,
                    title: String(localized: "Warn about limits", bundle: .texts),
                    detail: String(
                        localized:
                            "A popup when a limit runs low, is used up or starts again. Its sound is on the Alert Sounds page.",
                        bundle: .texts))
            },
            // When it's low.
            SettingsRow(
                id: "lowPercent", title: String(localized: "Running low", bundle: .texts), section: section,
                keywords: words, isMore: true
            ) {
                // A few choices.
                Picker(selection: settings.binding(AIUsageSettings.lowPercent)) {
                    // Percents.
                    ForEach([50, 70, 80, 90, 95], id: \.self) { percent in
                        // How much is used.
                        Text("At \(percent)% used", bundle: .texts).tag(percent)
                    }
                } label: {
                    // What it is.
                    Text("Running low", bundle: .texts)
                }
            },
            // The user's own limit.
            SettingsRow(
                id: "dailyBudget", title: String(localized: "Daily budget", bundle: .texts), section: section,
                keywords: words + ["cost", "dollar"], isMore: true
            ) {
                // An amount.
                DollarRow(
                    settings: settings, key: AIUsageSettings.dailyBudget,
                    title: Text("Daily budget", bundle: .texts),
                    detail: Text(
                        "In dollars, over all agents. It only warns, it doesn't stop anything. 0 for none.",
                        bundle: .texts))
            },
            // Credit.
            SettingsRow(
                id: "lowCredit", title: String(localized: "Low credit", bundle: .texts), section: section,
                keywords: words + ["credit", "balance", "account"], isMore: true
            ) {
                // An amount.
                DollarRow(
                    settings: settings, key: AIUsageSettings.lowCredit, title: Text("Low credit", bundle: .texts),
                    detail: Text("Warn when the credit of an account below falls under this.", bundle: .texts))
            },
            // The menu bar.
            SettingsRow(
                id: "menuBar", title: String(localized: "Show the tightest limit in the menu bar", bundle: .texts),
                section: section, keywords: words + ["menu bar", "icon"]
            ) {
                // Its switch.
                SettingToggleRow(
                    settings: settings, key: AIUsageSettings.showsInMenuBar,
                    title: String(localized: "Show the tightest limit in the menu bar", bundle: .texts),
                    detail: String(
                        localized: "Appears once a limit, a budget or an account's credit is known.", bundle: .texts))
            },
        ]
    }

    /// The accounts.
    /// - Parameter settings: The settings.
    private static func accountRows(_ settings: SettingsStore) -> [SettingsRow] {
        // The section.
        let section = String(localized: "Accounts", bundle: .texts)
        // A key for each company.
        var rows = UsageProvider.allCases.map { provider in
            // Found by name.
            SettingsRow(
                id: "account.\(provider.rawValue)", title: provider.displayName, section: section,
                keywords: ["api", "key", "account", "spend", "credit", provider.rawValue], isMore: true
            ) {
                // Its key.
                ProviderKeyRow(
                    settings: settings, provider: provider, secrets: KeychainStore(),
                    client: ProviderClient(fetcher: URLSessionFetcher()))
            }
        }
        // What happens with a key.
        rows.append(
            SettingsRow(
                id: "accountPrivacy", title: String(localized: "When accounts are checked", bundle: .texts),
                section: section, keywords: ["privacy", "network", "keychain"], isMore: true
            ) {
                // In words.
                note(
                    Text(
                        "Accounts are checked when the tab opens and every 30 minutes. Each key is kept in your Keychain and sent only to its own company. Days and months are counted in UTC, and some companies report costs a few hours late.",
                        bundle: .texts))
            })
        // Together.
        return rows
    }

    /// A paragraph among the rows.
    /// - Parameter text: The words.
    private static func note(_ text: Text) -> some View {
        // Small and dim.
        text.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// An amount in dollars.
private struct DollarRow: View {
    /// The settings.
    let settings: SettingsStore
    /// The amount.
    let key: SettingKey<Double>
    /// What it is.
    let title: Text
    /// More about it.
    let detail: Text

    /// Label and number field.
    var body: some View {
        // The field on the right.
        LabeledContent {
            // A number, never negative.
            TextField(
                value: Binding(get: { settings[key] }, set: { settings[key] = max(0, $0) }),
                format: .currency(code: "USD").precision(.fractionLength(0...2)).presentation(.narrow)
            ) {
                // For VoiceOver.
                title
            }
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .frame(width: 100)
            .multilineTextAlignment(.trailing)
        } label: {
            // What it is.
            title
            // More about it.
            detail
        }
    }
}

/// One company's key: checked with the company first, then kept in the Keychain. Settings only remember
/// that there is one.
struct ProviderKeyRow: View {
    /// The settings.
    let settings: SettingsStore
    /// The company.
    let provider: UsageProvider
    /// Where the key is saved.
    let secrets: any SecretStore
    /// Checks the key.
    let client: ProviderClient

    /// What the user types; cleared once it's saved.
    @State private var draft = ""
    /// What's wrong with it.
    @State private var problem: String?
    /// The key that's being checked.
    @State private var checking: String?

    /// Label, field or state, and buttons.
    var body: some View {
        // Whether there's a key.
        let isSaved = settings[AIUsageSettings.accounts].contains(provider.rawValue)
        // The problem goes below.
        VStack(alignment: .leading, spacing: 4) {
            // The field on the right.
            LabeledContent {
                // Side by side.
                HStack {
                    // There's one.
                    if isSaved {
                        // It's never shown again.
                        Text("Saved in your Keychain", bundle: .texts).foregroundStyle(.secondary)
                        // Out again.
                        Button(String(localized: "Remove", bundle: .texts)) { remove() }
                    } else {
                        // Dots instead of letters.
                        SecureField(text: $draft, prompt: Text("API key", bundle: .texts)) {
                            // For VoiceOver.
                            Text("API key", bundle: .texts)
                        }
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .frame(width: 200)
                        .onSubmit { check() }
                        // Checks it first.
                        Button(
                            checking == nil
                                ? String(localized: "Add", bundle: .texts)
                                : String(localized: "Checking…", bundle: .texts)
                        ) { check() }
                        .disabled(checking != nil || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } label: {
                // Which company.
                Text(provider.displayName)
                // Which key.
                Text(Self.hint(provider))
            }
            // What's wrong.
            if let problem { Text(problem).font(.callout).foregroundStyle(.orange) }
        }
        .task(id: checking) {
            // Nothing to check.
            guard let key = checking else { return }
            // Asked; the answer decides.
            await save(key)
        }
    }

    /// Which key a company needs, and what it tells us.
    /// - Parameter provider: The company.
    static func hint(_ provider: UsageProvider) -> String {
        // Each is different.
        switch provider {
        // Admin keys see costs.
        case .openAI:
            // Other keys don't.
            String(
                localized: "An admin key (sk-admin-…) shows costs. Other keys can only be checked.", bundle: .texts)
        // The same.
        case .anthropic:
            // Other keys don't.
            String(
                localized:
                    "An organization's admin key (sk-ant-admin…) shows costs. Other keys can only be checked.",
                bundle: .texts)
        // Everything.
        case .openRouter: String(localized: "Shows what the key spent and what's left of its limit.", bundle: .texts)
        // Credit only.
        case .deepSeek, .moonshot: String(localized: "Shows the credit that's left.", bundle: .texts)
        // Nothing.
        case .mistral, .groq:
            // Honest about it.
            String(localized: "Offers no costs to normal accounts, so the key is only checked.", bundle: .texts)
        }
    }

    /// Checks what was typed before anyone is asked.
    private func check() {
        // Without spaces around it.
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        // Nothing typed, or one is being checked.
        guard !key.isEmpty, checking == nil else { return }
        // Something else was pasted.
        guard !key.contains(where: { $0.isWhitespace || !$0.isASCII }) else {
            // Said so.
            problem = String(localized: "That doesn't look like an API key.", bundle: .texts)
            // Not sent anywhere.
            return
        }
        // No problem so far.
        problem = nil
        // Checked.
        checking = key
    }

    /// Asks the company and saves the key if it's accepted.
    /// - Parameter key: The key.
    private func save(_ key: String) async {
        // The company's answer.
        do throws(ProviderError) { _ = try await client.report(for: provider, key: key) } catch {
            // The window closed.
            guard !Task.isCancelled else { return }
            // Why not.
            problem = error.message(provider)
            // Another try is possible.
            checking = nil
            // Not saved.
            return
        }
        // Into the Keychain.
        secrets.setSecret(key, for: provider.keychainAccount)
        // Not kept here.
        draft = ""
        // Settings remember that there is one.
        settings[AIUsageSettings.accounts] =
            settings[AIUsageSettings.accounts].filter { $0 != provider.rawValue }
            + [provider.rawValue]
        // Done.
        checking = nil
    }

    /// Deletes the key.
    private func remove() {
        // Out of the Keychain.
        secrets.setSecret(nil, for: provider.keychainAccount)
        // Out of the settings.
        settings[AIUsageSettings.accounts] = settings[AIUsageSettings.accounts].filter { $0 != provider.rawValue }
    }
}
