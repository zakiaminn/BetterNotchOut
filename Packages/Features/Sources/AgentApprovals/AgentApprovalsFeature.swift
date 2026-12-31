// AIUsage reads what a reply cost.
import AIUsage
// Foundation provides dates and files.
import Foundation
// NotchKit provides the feature protocol.
import NotchKit
// QuickMessage runs AppleScript.
import QuickMessage
// SwiftUI provides the views' type.
import SwiftUI

/// The feature's settings.
enum AgentApprovalsSettings {
    /// Whether an agent's hooks are installed.
    /// - Parameter agent: The agent.
    static func uses(_ agent: ApprovalAgent) -> SettingKey<Bool> {
        // One switch each.
        SettingKey<Bool>("feature.agents.uses.\(agent.rawValue)", default: true)
    }
    /// Says when a reply is done.
    static let announcesReplies = SettingKey<Bool>("feature.agents.announcesReplies", default: true)
    /// Says so only if the agent's terminal isn't in front.
    static let quietInFront = SettingKey<Bool>("feature.agents.quietInFront", default: true)
}

/// Why the feature can't start.
enum AgentApprovalsError: Error, Equatable, LocalizedError {
    /// The hooks can't reach the app.
    case cannotListen
    /// Another copy of the app has the socket.
    case otherCopy

    /// What to tell the user.
    var errorDescription: String? {
        // By reason.
        switch self {
        // Rare.
        case .cannotListen: String(localized: "the hooks can't reach the app", bundle: .texts)
        // Two copies.
        case .otherCopy: String(localized: "another copy of BetterNotchOut does this already", bundle: .texts)
        }
    }
}

/// Shows the questions of Claude Code and Codex in the island, with buttons to allow or deny, and says when
/// they wait or are done. Off by default.
///
/// The agents run a small script of ours through their hooks. It hands the question to the app and prints
/// the answer. Without an answer the agent asks in the terminal, as always. See
/// docs/adr/0007-agent-hooks-and-approvals.md for the rules this follows.
@MainActor
final class AgentApprovalsFeature: Feature {
    /// Stable key; also names its on/off setting and the script's folder.
    static let id: FeatureID = "agents"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// Shown in Settings → Features.
    static var displayName: String {
        // What it's for.
        String(localized: "Agent Approvals", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // What it does.
        String(
            localized:
                "Questions of Claude Code and Codex in the island: allow or deny without looking for the terminal, and see when a reply is done.",
            bundle: .texts)
    }

    /// What tests change.
    struct Timing: Sendable {
        /// How long a question waits for the user.
        var patience: Duration = .seconds(120)
        /// How long the buttons do nothing at first.
        var guardTime: Duration = .milliseconds(700)
        /// How long an agent gets to finish its log before it's read.
        var logDelay: Duration = .milliseconds(400)
    }

    /// The tab's ID.
    static let tabID = "agents.tab"
    /// The tab of the island's own terminal, which is another feature.
    static let terminalTabID = "terminal.tab"
    /// The activity's ID.
    static let activityID = "agents.question"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Installs the hooks.
    private let installer: HookInstaller
    /// What Settings shows.
    private let status: AgentApprovalsStatus
    /// Finds the way back to the terminal.
    private let jump: TerminalJump
    /// How long things take.
    private let timing: Timing
    /// The app in front (fixed in tests).
    private let frontmost: @MainActor () -> pid_t?
    /// What the island shows.
    let model: ApprovalsModel
    /// Works out what replies cost.
    private let costs = SessionCostReader()
    /// Listens for the hooks, while the feature runs.
    private var server: LocalSocketServer?
    /// The standing approvals, while the feature runs.
    private var standing: StandingApprovals?
    /// Rings when a question has waited long enough.
    private let deadline = DeadlineAlarm()

    /// Stores the context and the user's own home folder.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real ones.
        self.init(
            context: context, home: UserHome.directory,
            folder: FeatureDataFile<Int>(feature: Self.id, name: "x").url.deletingLastPathComponent(), status: .shared)
    }

    /// Stores the services; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - home: The home folder with the agents' settings.
    ///   - folder: Our own folder for the script and the socket.
    ///   - status: What Settings shows.
    ///   - jump: Finds the way back to the terminal.
    ///   - timing: How long things take.
    ///   - frontmost: The app in front.
    init(
        context: FeatureContext, home: URL, folder: URL, status: AgentApprovalsStatus,
        jump: TerminalJump = TerminalJump(),
        timing: Timing = Timing(), frontmost: @escaping @MainActor () -> pid_t? = { OtherApp.frontmost()?.processID }
    ) {
        // Kept.
        self.context = context
        // Both folders.
        installer = HookInstaller(home: home, folder: folder)
        // Kept.
        self.status = status
        // Kept.
        self.jump = jump
        // Kept.
        self.timing = timing
        // Kept.
        self.frontmost = frontmost
        // Empty.
        model = ApprovalsModel(delay: timing.guardTime)
    }

    /// Listens, installs the hooks and adds the tab.
    func start() async throws {
        // The list.
        let standing = StandingApprovals(folder: installer.folder)
        // The script, before anyone can call it.
        try installer.installScript()
        // Listens before the hooks are there.
        try listen()
        // Kept.
        self.standing = standing
        // For Settings.
        (status.standing, status.isRunning) = (standing, true)
        // The hooks.
        for agent in ApprovalAgent.allCases {
            // Now.
            updateHooks(of: agent)
            // And when the user changes the switch.
            context.onSettingChange(AgentApprovalsSettings.uses(agent)) { [weak self] _ in self?.updateHooks(of: agent)
            }
        }
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Agents", bundle: .texts), systemImage: "checkmark.shield",
                order: 92,
                preferredHeight: 230
            ) { [weak self, model] in
                // Its view.
                AgentsTab(model: model, act: { self?.act($0, on: $1) }, goTo: { self?.goTo($0) })
            })
    }

    /// Hangs up on every question and takes the hooks out, unless the app only quits.
    func stop() async {
        // Every question goes to its terminal.
        for question in model.pending { question.connection.reply() }
        // Nobody is listening any more.
        server?.stop()
        // A second copy that never got to listen has nothing to take away.
        if server != nil, !context.isQuitting {
            // The agents' settings are theirs again.
            for agent in ApprovalAgent.allCases { removeHooks(of: agent) }
            // The script goes as well.
            installer.removeScript()
        }
        // Forgotten.
        (server, standing) = (nil, nil)
        // No waiting.
        deadline.cancel()
        // Nothing shown.
        model.reset()
        // For Settings.
        (status.standing, status.isRunning) = (nil, false)
        // Everything registered.
        context.resources.releaseAll()
    }

    // MARK: Hooks

    /// Takes our hooks out of both agents' settings, wherever they still are.
    /// - Parameters:
    ///   - places: Where things are.
    ///   - settings: Not needed.
    /// - Returns: The files that couldn't be changed.
    static func undoOutsideChanges(places: AppPlaces, settings: SettingsStore) async -> [String] {
        // With the backups in our folder.
        let installer = HookInstaller(
            home: places.home, folder: places.support.appendingPathComponent(id.rawValue, isDirectory: true))
        // The script goes, whatever happens to the files.
        defer { installer.removeScript() }
        // Each agent.
        return ApprovalAgent.allCases.compactMap { agent in
            // Out, or already out.
            do { try installer.uninstall(agent) } catch {
                // Why not.
                return (error as? ConfigFileEditor.Problem ?? .unreadable).message(file: "~/" + agent.settingsPath)
            }
            // Fine.
            return nil
        }
    }

    /// Starts listening.
    private func listen() throws {
        // Every message comes here.
        let server = LocalSocketServer(path: installer.socket) { [weak self] connection in
            // Something we don't know: no answer.
            guard let message = AgentMessage(connection.message) else { return connection.reply() }
            // Where it came from, while the hook is still there to be asked.
            let place = TerminalJump.place(of: message.process, app: message.app)
            // Only a question waits. Everything else goes on at once, even if the app is busy.
            if !message.isQuestion { connection.reply() }
            // On the main thread.
            Task { @MainActor in
                // The feature stopped meanwhile.
                guard let self, self.server != nil else { return connection.reply() }
                // Ours.
                self.receive(message, at: place, over: connection)
            }
        }
        // From now on.
        do { try server.start() } catch LocalSocketServer.Problem.inUse {
            // Two copies.
            throw AgentApprovalsError.otherCopy
        } catch {
            // The reason, for a report.
            context.logger.error("can't listen for hooks: \(String(describing: error), privacy: .public)")
            // Something else.
            throw AgentApprovalsError.cannotListen
        }
        // Kept.
        self.server = server
    }

    /// Installs or removes an agent's hooks, as its switch says.
    /// - Parameter agent: The agent.
    private func updateHooks(of agent: ApprovalAgent) {
        // Off, or never used on this Mac: its folder isn't ours to make.
        guard context.settings[AgentApprovalsSettings.uses(agent)], installer.isPresent(agent) else {
            // Out.
            return removeHooks(of: agent)
        }
        // In.
        change(agent) { try installer.install(agent) }
    }

    /// Removes an agent's hooks.
    /// - Parameter agent: The agent.
    private func removeHooks(of agent: ApprovalAgent) {
        // Out.
        change(agent) { try installer.uninstall(agent) }
    }

    /// Changes an agent's settings and notes how that went.
    /// - Parameters:
    ///   - agent: The agent.
    ///   - work: The change.
    private func change(_ agent: ApprovalAgent, _ work: () throws -> Void) {
        // No problem so far.
        status.problems[agent] = nil
        // Tried.
        do { try work() } catch {
            // Said in Settings.
            status.problems[agent] =
                (error as? ConfigFileEditor.Problem ?? .unreadable).message(file: "~/" + agent.settingsPath)
            // For a report.
            context.logger.error(
                "hooks of \(agent.rawValue, privacy: .public) not changed: \(String(describing: error), privacy: .public)"
            )
        }
        // As it is now.
        if installer.isInstalled(agent) { status.installed.insert(agent) } else { status.installed.remove(agent) }
    }

    // MARK: Messages

    /// Takes in what a hook sent.
    /// - Parameters:
    ///   - message: What.
    ///   - place: Where the agent runs.
    ///   - connection: The hook; still there only if it asked something.
    private func receive(_ message: AgentMessage, at place: TerminalPlace?, over connection: LocalSocketConnection) {
        // An agent that's switched off: no answer.
        guard context.settings[AgentApprovalsSettings.uses(message.agent)] else { return connection.reply() }
        // Nothing of the question itself goes into the log.
        context.logger.info("hook from \(message.agent.rawValue, privacy: .public)")
        // By event.
        switch message.event {
        // Yes or no.
        case .permission(let question):
            // The user said yes to exactly this before.
            if standing?.allows(question, from: message) == true { return send(.allow, to: connection) }
            // Asked.
            ask(question, from: message, at: place, over: connection)
        // Only the terminal can answer.
        case .waiting(let words):
            // Said.
            announceWaiting(message, words: AgentQuestion.visible(words), place: place)
        // Done.
        case .finished(let words):
            // Said, with its cost.
            finish(message, words: AgentQuestion.visible(words), place: place)
        }
    }

    /// Shows a question.
    /// - Parameters:
    ///   - question: What.
    ///   - message: Who asks.
    ///   - place: Where the agent runs.
    ///   - connection: The hook.
    private func ask(
        _ question: AgentQuestion, from message: AgentMessage, at place: TerminalPlace?,
        over connection: LocalSocketConnection
    ) {
        // Two minutes from now.
        let seconds = Double(timing.patience.components.seconds) + Double(timing.patience.components.attoseconds) / 1e18
        // Everything together.
        let pending = PendingQuestion(
            message: message, question: question, place: place, deadline: Date().addingTimeInterval(seconds),
            connection: connection)
        // The agent was answered in the terminal, or stopped.
        connection.onHangUp { [weak self] in
            // On the main thread.
            Task { @MainActor in
                // Not ours any more.
                self?.model.remove(pending.id)
                // The next one.
                self?.updateIsland()
            }
        }
        // Shown.
        model.add(pending)
        // On the island.
        updateIsland()
        // With a sound, if the user wants sounds.
        context.playAlertSound(.agents)
    }

    /// Shows the first question, or nothing.
    private func updateIsland() {
        // Goes back to the terminal in time.
        if let next = model.pending.map(\.deadline).min() {
            // The next one.
            deadline.arm(at: .now + .seconds(max(0, next.timeIntervalSinceNow))) { [weak self] in self?.expire() }
        } else {
            // None.
            deadline.cancel()
        }
        // Nothing to ask.
        guard let current = model.current else { return context.hideActivity(id: Self.activityID) }
        // At the sizes the user has chosen.
        let layout = ApprovalLayout(
            scale: IslandServices.minimalScale(in: context.settings),
            textScale: context.settings[AppearanceSettings.textSize].scale)
        // Under the notch, with its buttons.
        context.showActivity(
            LiveActivity(
                id: Self.activityID, priority: .agentApproval, tabID: Self.tabID, wingWidth: ApprovalLayout.wing,
                leading: { AgentSymbol(agent: current.message.agent) },
                trailing: { QuestionCountdown(deadline: current.deadline) },
                minimal: { AgentSymbol(agent: current.message.agent) },
                belowHeight: layout.height(for: current.question),
                below: { [weak self, model] in
                    // The question.
                    AnyView(
                        QuestionStrip(
                            model: model, question: current, act: { self?.act($0, on: $1) },
                            review: { self?.context.openTab(Self.tabID) }, goTo: { self?.goTo($0) }
                        )
                        // Its own buttons for each question.
                        .id(current.id))
                },
                takesClicks: true))
    }

    /// Gives questions back to the terminal whose time is up.
    private func expire() {
        // All that are due.
        for question in model.pending where question.deadline.timeIntervalSinceNow <= 0.05 {
            // No answer means that the agent asks itself.
            model.remove(question.id)?.connection.reply()
        }
        // The next one.
        updateIsland()
    }

    // MARK: Answers

    /// What a button does.
    enum Action: Equatable {
        /// Yes, this once.
        case allow
        /// Yes, and the same from now on.
        case always
        /// No.
        case deny
    }

    /// Answers a question. Only the buttons call this: there's no command, link or shortcut for it.
    /// - Parameters:
    ///   - action: The button.
    ///   - id: The question the button belonged to.
    func act(_ action: Action, on id: UUID) {
        // Not in the first moment, and only the question that's shown.
        guard model.isArmed, let current = model.current, current.id == id else { return }
        // Remembered first, so that the next one doesn't have to ask.
        if action == .always { standing?.add(current.question, from: current.message) }
        // Sent.
        send(action == .deny ? .deny : .allow, to: current.connection)
        // Off the island.
        model.remove(id)
        // The next one.
        updateIsland()
    }

    /// The two answers an agent understands.
    enum Answer {
        /// Go on.
        case allow
        /// Don't.
        case deny

        /// The answer in JSON, on one line; the same for both agents.
        var data: Data {
            // By answer.
            switch self {
            // Nothing more to say.
            case .allow:
                // As documented.
                Data(
                    #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
                        .utf8)
            // The agent reads the reason; in English, like all of its instructions.
            case .deny:
                // As documented.
                Data(
                    #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"The user denied this."}}}"#
                        .utf8)
            }
        }
    }

    /// Sends an answer.
    /// - Parameters:
    ///   - answer: The answer.
    ///   - connection: The hook.
    private func send(_ answer: Answer, to connection: LocalSocketConnection) {
        // One line, then we hang up.
        connection.reply(answer.data)
    }

    // MARK: News

    /// Says that an agent waits for something only its terminal can answer.
    /// - Parameters:
    ///   - message: Who waits.
    ///   - words: For what.
    ///   - place: Where the agent runs.
    private func announceWaiting(_ message: AgentMessage, words: String, place: TerminalPlace?) {
        // The user sees it already.
        guard !isInFront(place) else { return }
        // Who.
        let name = message.agent.displayName
        // With a way to go there.
        context.showPopup(
            IslandPopup(
                systemImage: "questionmark.bubble", title: String(localized: "\(name) needs you", bundle: .texts),
                duration: 12, alert: .agents,
                card: IslandPopupCard(size: CGSize(width: 380, height: 84)) { [weak self] in
                    // What it says.
                    AgentNewsCard(title: "\(name) · \(message.project)", words: words, cost: nil, place: place) {
                        // There.
                        self?.goTo($0)
                    }
                }))
    }

    /// Notes a finished reply and says so.
    /// - Parameters:
    ///   - message: Who finished.
    ///   - words: Its last words.
    ///   - place: Where the agent runs.
    private func finish(_ message: AgentMessage, words: String, place: TerminalPlace?) {
        // In the background.
        context.resources.task { [weak self, costs, timing] in
            // The last lines of the log come a moment later.
            try? await Task.sleep(for: timing.logDelay)
            // The cost.
            let cost = await Self.cost(of: message, with: costs)
            // The feature stopped meanwhile.
            guard let self, !Task.isCancelled else { return }
            // On one line.
            let line = words.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            // For the tab.
            let reply = FinishedReply(message: message, words: line, cost: cost, place: place, time: Date())
            // Remembered.
            self.model.add(reply)
            // Said.
            self.announce(reply)
        }
    }

    /// What a session cost, worked out away from the main thread.
    /// - Parameters:
    ///   - message: Whose.
    ///   - reader: Reads the log.
    nonisolated private static func cost(of message: AgentMessage, with reader: SessionCostReader) async -> SessionCost?
    {
        // Without a log there's nothing to say.
        guard let path = message.transcript, path.hasPrefix("/"), path.hasSuffix(".jsonl") else { return nil }
        // From the log.
        return await reader.cost(of: URL(fileURLWithPath: path), tool: message.agent.tool)
    }

    /// Says that a reply is done.
    /// - Parameter reply: The reply.
    private func announce(_ reply: FinishedReply) {
        // Not wanted, or seen already.
        guard context.settings[AgentApprovalsSettings.announcesReplies], !isInFront(reply.place) else { return }
        // Who.
        let name = reply.message.agent.displayName
        // With its cost, if that's known.
        let title =
            reply.cost.map {
                // The reply's own.
                String(localized: "\(name) is done · \(UsageText.money($0.reply))", bundle: .texts)
            } ?? String(localized: "\(name) is done", bundle: .texts)
        // More of it under the pointer.
        context.showPopup(
            IslandPopup(
                systemImage: "checkmark.circle", title: title, duration: 5, alert: .agents,
                card: IslandPopupCard(size: CGSize(width: 380, height: 84), expandsOnHover: true) { [weak self] in
                    // What it says.
                    AgentNewsCard(
                        title: "\(name) · \(reply.message.project)", words: reply.words, cost: reply.cost,
                        place: reply.place
                    ) {
                        // There.
                        self?.goTo($0)
                    }
                }))
    }

    /// Goes to an agent's terminal.
    /// - Parameter place: Where the agent runs.
    private func goTo(_ place: TerminalPlace) {
        // Another app.
        guard place.isOwn else { return jump.go(to: place) }
        // The island's own terminal, ready to type.
        context.openTab(Self.terminalTabID, takesTyping: true)
    }

    /// Whether the user is looking at an agent's terminal, and doesn't want to hear what's in it.
    /// - Parameter place: Where the agent runs.
    private func isInFront(_ place: TerminalPlace?) -> Bool {
        // Wanted, known and in front.
        guard context.settings[AgentApprovalsSettings.quietInFront], let place else { return false }
        // The same app.
        return frontmost() == place.app
    }
}
