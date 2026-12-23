// AIUsage writes amounts.
import AIUsage
// NotchUI provides the island's look.
import NotchUI
// SwiftUI draws.
import SwiftUI

/// The agent's icon beside the notch.
struct AgentSymbol: View {
    /// The agent.
    let agent: ApprovalAgent
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// A prompt in a circle.
    var body: some View {
        // The same for both; the name is below.
        Image(systemName: "terminal.fill").font(theme.font(.pill)).foregroundStyle(theme.accent)
            .accessibilityLabel(Text(verbatim: agent.displayName))
    }
}

/// How long a question stays before it goes back to the terminal.
struct QuestionCountdown: View {
    /// When it goes.
    let deadline: Date
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Minutes and seconds.
    var body: some View {
        // The system counts, once a second and only while it's on screen.
        Text(timerInterval: min(Date(), deadline)...deadline, countsDown: true)
            .font(theme.font(.pill)).monospacedDigit().foregroundStyle(theme.secondary)
            .multilineTextAlignment(.trailing).frame(maxWidth: 44)
            .help(Text("After this the question goes back to the terminal", bundle: .module))
    }
}

/// What an agent wants to do, in a few words.
enum QuestionWords {
    /// The line above the text.
    /// - Parameter pending: The question.
    static func title(_ pending: PendingQuestion) -> String {
        // Who and where.
        let (name, project) = (pending.message.agent.displayName, pending.message.project)
        // By kind.
        switch pending.question.kind {
        // A command.
        case .command: return String(localized: "\(name) wants to run this in \(project)", bundle: .module)
        // A file.
        case .change: return String(localized: "\(name) wants to change this in \(project)", bundle: .module)
        // A file.
        case .read: return String(localized: "\(name) wants to read this in \(project)", bundle: .module)
        // The web.
        case .web: return String(localized: "\(name) wants to look this up in \(project)", bundle: .module)
        // Anything else has its tool's name.
        case .other:
            // As the agent calls it.
            return String(localized: "\(name) wants to use \(pending.question.tool) in \(project)", bundle: .module)
        }
    }
}

/// A question under the notch, with its buttons.
struct QuestionStrip: View {
    /// Whether the buttons work.
    let model: ApprovalsModel
    /// The question.
    let question: PendingQuestion
    /// Answers it.
    let act: @MainActor (AgentApprovalsFeature.Action, UUID) -> Void
    /// Opens the tab with the whole text.
    let review: @MainActor () -> Void
    /// Goes to the terminal.
    let goTo: @MainActor (TerminalPlace) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Who, what and the buttons.
    var body: some View {
        // Whether all of it can be read here.
        let fits = ApprovalLayout.lines(for: question.question.text) != nil
        // From top to bottom.
        VStack(alignment: .leading, spacing: 5) {
            // On one line.
            HStack(spacing: 6) {
                // Who and where.
                Text(QuestionWords.title(question)).lineLimit(1).truncationMode(.middle)
                // Apart.
                Spacer(minLength: 0)
                // Others are waiting.
                if model.pending.count > 1 {
                    // How many.
                    Text("1 of \(model.pending.count)", bundle: .module).foregroundStyle(theme.secondary)
                }
            }
            .font(theme.font(.caption).weight(.semibold))
            // The text itself; the size doesn't follow the settings, since it was measured.
            Text(verbatim: question.question.text)
                .font(.system(size: ApprovalLayout.fontSize * theme.layoutScale, design: .monospaced))
                .lineLimit(fits ? ApprovalLayout.lines + 1 : 2)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // The buttons.
            HStack(spacing: 8) {
                // No.
                Button(String(localized: "Deny", bundle: .module)) { act(.deny, question.id) }
                    .buttonStyle(IslandPillButtonStyle()).disabled(!model.isArmed)
                // Yes, or a look at all of it first.
                if fits {
                    // This once.
                    Button(String(localized: "Allow", bundle: .module)) { act(.allow, question.id) }
                        .buttonStyle(IslandPillButtonStyle(isProminent: true)).disabled(!model.isArmed)
                } else {
                    // In the tab.
                    Button(String(localized: "Review…", bundle: .module), action: review)
                        .buttonStyle(IslandPillButtonStyle(isProminent: true))
                }
                // Apart.
                Spacer(minLength: 0)
                // The way there.
                TerminalButton(place: question.place, goTo: goTo)
            }
        }
        .foregroundStyle(theme.primary)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }
}

/// A button that goes to an agent's terminal, if it's known.
struct TerminalButton: View {
    /// Where.
    let place: TerminalPlace?
    /// Goes there.
    let goTo: @MainActor (TerminalPlace) -> Void

    /// Nothing if there's nowhere to go.
    var body: some View {
        // Known.
        if let place {
            // The words say where it leads.
            Button(String(localized: "Go to Terminal", bundle: .module)) { goTo(place) }.buttonStyle(
                IslandPillButtonStyle())
        }
    }
}

/// What a popup says about an agent.
struct AgentNewsCard: View {
    /// Who and where.
    let title: String
    /// Its words.
    let words: String
    /// What it cost.
    let cost: SessionCost?
    /// Where the agent runs.
    let place: TerminalPlace?
    /// Goes there.
    let goTo: @MainActor (TerminalPlace) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Words over the cost and the button.
    var body: some View {
        // From top to bottom.
        VStack(alignment: .leading, spacing: 4) {
            // Who.
            Text(verbatim: title).font(theme.font(.caption).weight(.semibold)).lineLimit(1)
            // What.
            Text(verbatim: words).font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(2)
            // At the bottom.
            Spacer(minLength: 0)
            // On one line.
            HStack {
                // The money.
                if let cost { Text(CostText.line(cost)).font(theme.font(.caption)).foregroundStyle(theme.secondary) }
                // Apart.
                Spacer(minLength: 0)
                // The way there.
                TerminalButton(place: place, goTo: goTo)
            }
        }
        .foregroundStyle(theme.primary)
        .padding(.horizontal, 16)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Writes what a session cost.
enum CostText {
    /// "$0.42 for this reply, $3.10 in all"
    /// - Parameter cost: The cost.
    static func line(_ cost: SessionCost) -> String {
        // Both numbers.
        String(
            localized: "\(UsageText.money(cost.reply)) for this reply, \(UsageText.money(cost.total)) in all",
            bundle: .module)
    }
}

/// The tab: the question with all of its text, or the last replies.
struct AgentsTab: View {
    /// What to show.
    let model: ApprovalsModel
    /// Answers a question.
    let act: @MainActor (AgentApprovalsFeature.Action, UUID) -> Void
    /// Goes to a terminal.
    let goTo: @MainActor (TerminalPlace) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One or the other.
    var body: some View {
        // Either.
        Group {
            // Someone asks.
            if let current = model.current {
                // All of it.
                QuestionReview(model: model, question: current, act: act, goTo: goTo).id(current.id)
            } else if model.replies.isEmpty {
                // Nothing yet.
                IslandNote(
                    Text(
                        "Questions of Claude Code and Codex show up here, and so do their last replies. Each agent's switch is in Settings.",
                        bundle: .module))
            } else {
                // The last replies.
                ScrollView(.vertical, showsIndicators: false) {
                    // One below the other.
                    LazyVStack(spacing: 8) { ForEach(model.replies) { ReplyRow(reply: $0, goTo: goTo) } }
                }
            }
        }
        .islandTabLayout()
        // The click that opened the tab mustn't answer anything.
        .onAppear { model.rearm() }
    }
}

/// A question with all of its text.
private struct QuestionReview: View {
    /// Whether the buttons work.
    let model: ApprovalsModel
    /// The question.
    let question: PendingQuestion
    /// Answers it.
    let act: @MainActor (AgentApprovalsFeature.Action, UUID) -> Void
    /// Goes to the terminal.
    let goTo: @MainActor (TerminalPlace) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Who, everything it was given, and the buttons.
    var body: some View {
        // The text.
        let text = question.question.text
        // How long it is.
        let lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).count
        // From top to bottom.
        VStack(alignment: .leading, spacing: 6) {
            // On one line.
            HStack(spacing: 8) {
                // Who and where.
                Text(QuestionWords.title(question)).font(theme.font(.body).weight(.semibold)).lineLimit(1)
                // Apart.
                Spacer(minLength: 0)
                // So that nobody misses what's further down.
                if lines > 1 {
                    // How many.
                    Text("\(lines) lines", bundle: .module).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                }
                // The time that's left.
                QuestionCountdown(deadline: question.deadline)
            }
            // Everything, both ways.
            ScrollView(.vertical) {
                // As it is.
                Text(verbatim: text).font(.system(size: 12 * theme.layoutScale, design: .monospaced))
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading).padding(8)
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(theme.subtle))
            // The buttons.
            HStack(spacing: 8) {
                // No.
                Button(String(localized: "Deny", bundle: .module)) { act(.deny, question.id) }
                    .buttonStyle(IslandPillButtonStyle())
                // Yes.
                Button(String(localized: "Allow", bundle: .module)) { act(.allow, question.id) }
                    .buttonStyle(IslandPillButtonStyle(isProminent: true))
                // Yes from now on.
                Button(always) { act(.always, question.id) }
                    .buttonStyle(IslandPillButtonStyle())
                    .help(
                        Text(
                            "Only exactly this, only in this folder. You can take it back in Settings → Agent Approvals.",
                            bundle: .module))
                // Apart.
                Spacer(minLength: 0)
                // The way there.
                TerminalButton(place: question.place, goTo: goTo)
            }
            .disabled(!model.isArmed)
        }
        .foregroundStyle(theme.primary)
    }

    /// What the third button covers.
    private var always: String {
        // A file can change in other ways next time.
        question.question.kind == .change
            ? String(localized: "Always Allow Changes to This File", bundle: .module)
            : String(localized: "Always Allow Exactly This", bundle: .module)
    }
}

/// One finished reply.
private struct ReplyRow: View {
    /// The reply.
    let reply: FinishedReply
    /// Goes to the terminal.
    let goTo: @MainActor (TerminalPlace) -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Words on the left, the button on the right.
    var body: some View {
        // Side by side.
        HStack(alignment: .top, spacing: 10) {
            // One below the other.
            VStack(alignment: .leading, spacing: 2) {
                // Who, where and when.
                HStack(spacing: 6) {
                    // Who and where.
                    Text(verbatim: "\(reply.message.agent.displayName) · \(reply.message.project)")
                        .font(theme.font(.body).weight(.semibold))
                    // When.
                    Text(reply.time, style: .time).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                }
                // Its last words.
                if !reply.words.isEmpty { Text(verbatim: reply.words).font(theme.font(.caption)).lineLimit(2) }
                // The money.
                if let cost = reply.cost {
                    // Both numbers.
                    Text(CostText.line(cost)).font(theme.font(.caption)).foregroundStyle(theme.secondary)
                }
            }
            .lineLimit(1)
            // Apart.
            Spacer(minLength: 0)
            // The way there.
            TerminalButton(place: reply.place, goTo: goTo)
        }
        .foregroundStyle(theme.primary)
    }
}
