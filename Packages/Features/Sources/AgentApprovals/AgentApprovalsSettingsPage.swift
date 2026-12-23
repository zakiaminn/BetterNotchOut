// NotchKit provides the settings page.
import NotchKit
// SwiftUI draws the rows.
import SwiftUI

/// The Agent Approvals page in Settings.
extension AgentApprovalsFeature {
    /// The page: the switch, the agents, replies and the standing approvals.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The settings.
        let settings = context.settings
        // The sections.
        let agents = String(localized: "Agents", bundle: .module)
        // Popups.
        let news = String(localized: "Replies", bundle: .module)
        // The list.
        let standing = String(localized: "Always allowed", bundle: .module)
        // The switch first.
        var rows = [context.enabledRow()]
        // An agent each.
        rows += ApprovalAgent.allCases.map { agent in
            // Found by name.
            SettingsRow(
                id: "uses.\(agent.rawValue)", title: agent.displayName, section: agents,
                keywords: ["hook", "permission", "approve", "allow", "deny", agent.rawValue]
            ) {
                // Its switch and state.
                AgentRow(settings: settings, agent: agent, status: .shared)
            }
        }
        // The rest.
        rows += [
            // How it works.
            SettingsRow(
                id: "how", title: String(localized: "How it works", bundle: .module), section: agents,
                keywords: ["hook", "privacy", "timeout", "terminal", "settings.json"]
            ) {
                // In words.
                Text(
                    "Each agent runs a small script that shows its question in the island. If you don't answer within two minutes, or the app isn't running, the agent asks in the terminal as always. Turning this off removes the lines from the agent's settings again.",
                    bundle: .module
                )
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            },
            // Finished replies.
            SettingsRow(
                id: "announcesReplies", title: String(localized: "Say when a reply is done", bundle: .module),
                section: news, keywords: ["popup", "finished", "done", "cost", "sound"]
            ) {
                // Its switch.
                SettingToggleRow(
                    settings: settings, key: AgentApprovalsSettings.announcesReplies,
                    title: String(localized: "Say when a reply is done", bundle: .module),
                    detail: String(
                        localized:
                            "A popup with what the reply cost, at API prices. Its sound is on the Alert Sounds page.",
                        bundle: .module))
            },
            // Not twice.
            SettingsRow(
                id: "quietInFront", title: String(localized: "Not while its terminal is in front", bundle: .module),
                section: news, keywords: ["popup", "quiet", "terminal"]
            ) {
                // Its switch.
                SettingToggleRow(
                    settings: settings, key: AgentApprovalsSettings.quietInFront,
                    title: String(localized: "Not while its terminal is in front", bundle: .module),
                    detail: String(
                        localized: "Questions you can answer in the island always show up.", bundle: .module))
            },
            // The list.
            SettingsRow(
                id: "standing", title: standing, section: standing,
                keywords: ["always", "allow", "revoke", "remove", "standing", "approval"]
            ) {
                // With a button for each.
                StandingApprovalsList(status: .shared)
            },
        ]
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "checkmark.shield",
            order: FeatureSettingsPages.order, rows: rows)
    }
}

/// An agent's switch, with what happened to its settings.
private struct AgentRow: View {
    /// The settings.
    let settings: SettingsStore
    /// The agent.
    let agent: ApprovalAgent
    /// What happened.
    let status: AgentApprovalsStatus

    /// The switch over its state.
    var body: some View {
        // Close together.
        VStack(alignment: .leading, spacing: 4) {
            // The switch.
            SettingToggleRow(
                settings: settings, key: AgentApprovalsSettings.uses(agent), title: agent.displayName, detail: detail)
            // What went wrong.
            if let problem = status.problems[agent] { Text(problem).font(.callout).foregroundStyle(.orange) }
            // Codex wants to hear it from the user.
            if agent == .codex, status.installed.contains(agent) {
                // Once.
                Text(
                    "Codex runs a new hook only after you trust it: type /hooks in Codex once and allow it.",
                    bundle: .module
                )
                .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    /// The state of its hooks.
    private var detail: String {
        // Where they go.
        let file = "~/" + agent.settingsPath
        // Not now.
        guard status.isRunning else { return String(localized: "Uses hooks in \(file).", bundle: .module) }
        // In, or not.
        return status.installed.contains(agent)
            ? String(localized: "The hooks are in \(file).", bundle: .module)
            : String(
                localized: "No hooks in \(file). They are added once the agent has been used here.", bundle: .module)
    }
}

/// The standing approvals, each with a button that takes it back.
private struct StandingApprovalsList: View {
    /// Has the list while the feature runs.
    let status: AgentApprovalsStatus

    /// The list, or why it's empty.
    var body: some View {
        // Something in it.
        if let standing = status.standing, !standing.list.isEmpty {
            // One below the other.
            VStack(alignment: .leading, spacing: 10) {
                // Each.
                ForEach(standing.list) { entry in
                    // The button on the right.
                    HStack(alignment: .firstTextBaseline) {
                        // One below the other.
                        VStack(alignment: .leading, spacing: 2) {
                            // What.
                            Text(verbatim: entry.subject).font(.system(.callout, design: .monospaced)).lineLimit(4)
                                .textSelection(.enabled)
                            // Who, where and how often.
                            Text(
                                "\(entry.agent.displayName), \(entry.tool) in \(UserHome.abbreviated(entry.folder)), used \(entry.uses) times",
                                bundle: .module
                            )
                            .font(.callout).foregroundStyle(.secondary)
                        }
                        // Apart.
                        Spacer()
                        // Not any more.
                        Button(String(localized: "Remove", bundle: .module)) { standing.remove(entry.id) }
                    }
                }
                // More than one.
                if standing.list.count > 1 {
                    // All of them.
                    Button(String(localized: "Remove All", bundle: .module), role: .destructive) {
                        standing.removeAll()
                    }
                }
            }
        } else {
            // How something gets in.
            Text(
                status.isRunning
                    ? "Nothing yet. “Always Allow” in the Agents tab adds exactly one command or file, for one folder."
                    : "Shown while the feature is on.", bundle: .module
            )
            .foregroundStyle(.secondary)
        }
    }
}
