// NotchKit provides the settings.
import NotchKit
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws.
import SwiftUI

/// What the list on the right shows.
enum UsageList: String, CaseIterable, Sendable {
    /// By project.
    case projects
    /// By model.
    case models
    /// By agent.
    case tools
    /// Accounts with companies.
    case accounts

    /// Its name.
    var title: String {
        // Short, for a segment.
        switch self {
        // Folders.
        case .projects: String(localized: "Projects", bundle: .module)
        // Models.
        case .models: String(localized: "Models", bundle: .module)
        // Agents.
        case .tools: String(localized: "Agents", bundle: .module)
        // Companies.
        case .accounts: String(localized: "Accounts", bundle: .module)
        }
    }
}

/// The tab: today's cost with its forecast, the last days and the limits on the left, a list on the right.
struct AIUsageTab: View {
    /// What to show.
    let model: AIUsageModel
    /// The settings.
    let settings: SettingsStore
    /// Told when the tab appears and goes away.
    let onVisibilityChange: @MainActor (Bool) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Both sides, or why there's nothing.
    var body: some View {
        // One or the other.
        Group {
            // With numbers.
            if let summary = model.summary {
                // Nothing to read and nobody to ask.
                if model.tools.isEmpty, model.accounts.isEmpty {
                    // Why.
                    IslandNote(
                        Text(
                            "No coding agent has written a log on this Mac yet. Once you use Claude Code, Codex, Cursor, Copilot, Antigravity or Gemini CLI, its cost shows up here.",
                            bundle: .module))
                } else {
                    // Side by side.
                    HStack(alignment: .top, spacing: 18) {
                        // Today.
                        TodayColumn(summary: summary, limits: model.limits).frame(width: 196)
                        // The list.
                        UsageListColumn(model: model, summary: summary, settings: settings)
                    }
                }
            } else {
                // The first look can take a minute.
                HStack(spacing: 8) {
                    // Something moves.
                    ProgressView().controlSize(.small)
                    // What's going on.
                    IslandNote(Text("Reading the logs of your coding agents…", bundle: .module))
                }
            }
        }
        .islandTabLayout()
        .onAppear { onVisibilityChange(true) }
        .onDisappear { onVisibilityChange(false) }
    }
}

/// Today's cost, what's normal, the last two weeks and the limits.
private struct TodayColumn: View {
    /// The totals.
    let summary: UsageSummary
    /// The limits, the tightest first.
    let limits: [UsageLimit]
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// From top to bottom.
    var body: some View {
        // Scrolls if there are many limits.
        ScrollView(.vertical, showsIndicators: false) {
            // Left-aligned.
            VStack(alignment: .leading, spacing: 6) {
                // The number that matters.
                VStack(alignment: .leading, spacing: 1) {
                    // What it is: a sum at list prices, not a bill.
                    Text("Today, at API prices", bundle: .module)
                        .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                    // Large.
                    Text(UsageText.money(summary.today))
                        .font(.system(size: 26, weight: .semibold, design: theme.fontDesign.design)).monospacedDigit()
                        .contentTransition(.numericText())
                    // Compared with other days.
                    if let line = Self.outlook(summary) {
                        // Small.
                        Text(line).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    // What's missing from the sum.
                    if summary.unpricedToday > 0 {
                        // Honest about it.
                        Text(
                            "Without \(UsageText.tokens(summary.unpricedToday)) tokens of models with no known price",
                            bundle: .module
                        )
                        .font(theme.font(.caption)).foregroundStyle(theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                // The last two weeks.
                DayBars(days: summary.days, usual: summary.usual).frame(height: 34)
                // Each limit.
                ForEach(limits) { LimitRow(limit: $0) }
            }
            .foregroundStyle(theme.primary)
        }
    }

    /// "About $20 by tonight, normally $15."
    /// - Parameter summary: The totals.
    static func outlook(_ summary: UsageSummary) -> String? {
        // Only with enough days.
        guard let usual = summary.usual, let forecast = summary.forecast else { return nil }
        // Both numbers.
        return String(
            localized: "About \(UsageText.money(forecast)) by tonight, normally \(UsageText.money(usual))",
            bundle: .module)
    }
}

/// A bar for each of the last days, today's in the accent color, with a line for a normal day.
private struct DayBars: View {
    /// The days, oldest first.
    let days: [UsageSummary.Day]
    /// A normal day.
    let usual: Double?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The bars.
    var body: some View {
        // The longest bar fills the height.
        let most = max(days.map(\.cost).max() ?? 0, usual ?? 0, 0.01)
        // From the bottom up.
        GeometryReader { proxy in
            // With the line behind.
            ZStack(alignment: .bottom) {
                // A normal day.
                if let usual {
                    // Thin.
                    Rectangle().fill(theme.secondary.opacity(0.5)).frame(height: 0.5)
                        .offset(y: -proxy.size.height * usual / most)
                }
                // The days.
                HStack(alignment: .bottom, spacing: 3) {
                    // Each one.
                    ForEach(days) { day in
                        // Today stands out; an empty day is a dot.
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(day.id == days.last?.id ? theme.accent : theme.primary.opacity(0.35))
                            .frame(height: max(2, proxy.size.height * day.cost / most))
                            .help(
                                "\(day.start.formatted(date: .abbreviated, time: .omitted)): \(UsageText.money(day.cost))"
                            )
                    }
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Cost of the last \(days.count) days", bundle: .module))
        .accessibilityValue(days.map { UsageText.money($0.cost) }.joined(separator: ", "))
    }
}

/// One limit with its bar.
private struct LimitRow: View {
    /// The limit.
    let limit: UsageLimit
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Name and number over a bar.
    var body: some View {
        // Close together.
        VStack(alignment: .leading, spacing: 2) {
            // On one line.
            HStack {
                // Which one.
                Text(limit.name).foregroundStyle(theme.secondary)
                // Apart.
                Spacer(minLength: 4)
                // How much.
                Text(LimitMenuBarItem.title(for: limit)).monospacedDigit()
            }
            .font(theme.font(.caption)).lineLimit(1)
            // As a bar.
            IslandMeter(level: limit.used)
        }
        .help(LimitMenuBarItem.line(for: limit, now: Date()))
        .accessibilityElement(children: .combine)
    }
}

/// The list with its switches.
struct UsageListColumn: View {
    /// What to show.
    let model: AIUsageModel
    /// The totals.
    let summary: UsageSummary
    /// The settings.
    let settings: SettingsStore
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Switches over lines.
    var body: some View {
        // Which list; accounts only if there are any.
        let chosen = UsageList(rawValue: settings[AIUsageSettings.list]) ?? .projects
        // Never an empty choice.
        let list = chosen == .accounts && model.accounts.isEmpty ? .projects : chosen
        // The lines.
        VStack(alignment: .leading, spacing: 6) {
            // The switches.
            HStack(spacing: 8) {
                // Which list.
                Picker(String(localized: "List", bundle: .module), selection: settings.binding(AIUsageSettings.list)) {
                    // Each one.
                    ForEach(UsageList.allCases.filter { $0 != .accounts || !model.accounts.isEmpty }, id: \.rawValue) {
                        // By name.
                        Text($0.title).tag($0.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                // Over how many days; companies have their own.
                if list != .accounts {
                    // A small menu.
                    Picker(
                        String(localized: "Time", bundle: .module), selection: settings.binding(AIUsageSettings.period)
                    ) {
                        // Since midnight.
                        Text("Today", bundle: .module).tag(UsagePeriod.today.rawValue)
                        // A week.
                        Text("7 days", bundle: .module).tag(UsagePeriod.week.rawValue)
                        // A month.
                        Text("30 days", bundle: .module).tag(UsagePeriod.month.rawValue)
                    }
                    .fixedSize()
                }
            }
            .labelsHidden()
            .controlSize(.small)
            // The lines.
            ScrollView(.vertical, showsIndicators: false) {
                // Close together.
                LazyVStack(alignment: .leading, spacing: 5) { lines(of: list) }
            }
        }
        .foregroundStyle(theme.primary)
    }

    /// The lines of a list.
    /// - Parameter list: Which one.
    @ViewBuilder
    private func lines(of list: UsageList) -> some View {
        // By list.
        switch list {
        // Folders, with their models.
        case .projects:
            // Their names.
            let names = Self.projectNames(summary.projects.map(\.id), hidden: settings[AIUsageSettings.hidesProjects])
            // None yet.
            if summary.projects.isEmpty { empty }
            // Each one.
            ForEach(summary.projects.prefix(30)) { ShareRow(name: names[$0.id] ?? "", detail: Self.mix($0), share: $0) }
        // Models.
        case .models:
            // None yet.
            if summary.models.isEmpty { empty }
            // Each one.
            ForEach(summary.models) { ShareRow(name: $0.id, detail: nil, share: $0) }
        // Agents, with their models.
        case .tools:
            // None yet.
            if summary.tools.isEmpty { empty }
            // Each one.
            ForEach(summary.tools) {
                // By name.
                ShareRow(name: AgentTool(rawValue: $0.id)?.displayName ?? $0.id, detail: Self.mix($0), share: $0)
            }
            // Cursor's numbers aren't what the others are.
            if summary.tools.contains(where: { $0.id == AgentTool.cursor.rawValue }) {
                // Why.
                IslandNote(
                    Text(
                        "Cursor doesn't write token counts down, so its line is a low guess from the length of the text.",
                        bundle: .module))
            }
        // Companies.
        case .accounts:
            // Each one.
            ForEach(model.accounts, id: \.self) { provider in
                // What it says.
                AccountRow(provider: provider, report: model.reports[provider], problem: model.problems[provider])
            }
        }
    }

    /// What an empty list says.
    private var empty: some View {
        // Nothing happened.
        IslandNote(Text("Nothing used in this time.", bundle: .module))
    }

    /// The models of a line: "claude-opus-5-6 82%, claude-haiku-5-5 18%".
    /// - Parameter share: The line.
    static func mix(_ share: UsageSummary.Share) -> String {
        // The most used first.
        share.models.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(3).map { model, tokens in
            // With its part.
            "\(model) \(UsageText.percent(Double(tokens) / Double(max(share.tokens, 1))))"
        }.joined(separator: ", ")
    }

    /// The names of some projects: the folder's own name, with the one above it if two are the same.
    /// - Parameters:
    ///   - folders: The folders, in the list's order.
    ///   - hidden: Whether to show numbers instead.
    static func projectNames(_ folders: [String], hidden: Bool) -> [String: String] {
        // How often each name comes up.
        let names = Dictionary(grouping: folders) { ($0 as NSString).lastPathComponent }
        // The number of the next hidden one.
        var number = 0
        // Each folder.
        return folders.reduce(into: [:]) { result, folder in
            // Not known: some agents don't write it down.
            guard !folder.isEmpty else {
                // Said so.
                result[folder] = String(localized: "Unknown project", bundle: .module)
                // The next one.
                return
            }
            // A number instead of a name.
            guard !hidden else {
                // One up.
                number += 1
                // In the list's order.
                result[folder] = String(localized: "Project \(number)", bundle: .module)
                // The next one.
                return
            }
            // Its own name.
            let name = (folder as NSString).lastPathComponent
            // Only one of them.
            guard names[name]?.count ?? 0 > 1 else {
                result[folder] = name
                return
            }
            // With the folder above.
            result[folder] = "\(((folder as NSString).deletingLastPathComponent as NSString).lastPathComponent)/\(name)"
        }
    }
}

/// One line of a list: a name, its models and its cost.
private struct ShareRow: View {
    /// The name.
    let name: String
    /// The models, or nil.
    let detail: String?
    /// The numbers.
    let share: UsageSummary.Share
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// In one line.
    var body: some View {
        // Numbers on the right.
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // Which one.
            Text(name).font(theme.font(.body)).lineLimit(1).truncationMode(.middle).layoutPriority(1)
            // Its models.
            if let detail {
                // Dim, and the first to be cut.
                Text(detail).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(1)
            }
            // Apart.
            Spacer(minLength: 4)
            // How many tokens.
            Text(UsageText.tokens(share.tokens)).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                .monospacedDigit().fixedSize()
            // What they cost; a dash if no price is known.
            Text(share.unpriced == share.tokens ? "–" : UsageText.money(share.cost)).font(theme.font(.body))
                .monospacedDigit().fixedSize()
        }
        .help([name, detail ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"))
        .accessibilityElement(children: .combine)
    }
}

/// One company's line.
private struct AccountRow: View {
    /// The company.
    let provider: UsageProvider
    /// What it says.
    let report: ProviderReport?
    /// Why it says nothing.
    let problem: ProviderError?
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Name and numbers.
    var body: some View {
        // Close together.
        VStack(alignment: .leading, spacing: 1) {
            // On one line.
            HStack(alignment: .firstTextBaseline) {
                // Which one.
                Text(provider.displayName).font(theme.font(.body))
                // Apart.
                Spacer(minLength: 4)
                // What it says.
                Text(Self.text(report)).font(theme.font(.caption)).foregroundStyle(theme.secondary).monospacedDigit()
            }
            // What's wrong.
            if let problem { IslandNote(Text(problem.message(provider))) }
        }
        .accessibilityElement(children: .combine)
    }

    /// The numbers in words.
    /// - Parameter report: What the company says.
    static func text(_ report: ProviderReport?) -> String {
        // Not asked yet.
        guard let report else { return "…" }
        // The key works, and that's all.
        guard report.hasNumbers else { return String(localized: "Key works, no cost available", bundle: .module) }
        // The currency.
        let currency = report.currency
        // Whatever is known.
        return [
            // Today.
            report.today.map {
                // With the amount.
                String(localized: "\(UsageText.money($0, currency: currency)) today", bundle: .module)
            },
            // This month.
            report.month.map {
                // With the amount.
                String(localized: "\(UsageText.money($0, currency: currency)) this month", bundle: .module)
            },
            // What's left.
            report.left.map {
                // With the amount.
                String(localized: "\(UsageText.money($0, currency: currency)) left", bundle: .module)
            },
        ].compactMap { $0 }.joined(separator: " · ")
    }
}
