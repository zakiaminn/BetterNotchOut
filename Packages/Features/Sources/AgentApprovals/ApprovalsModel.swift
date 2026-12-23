// AIUsage knows what a session cost.
import AIUsage
// AppKit measures text.
import AppKit
// NotchKit provides the connection to the hook.
import NotchKit
// Observation updates the views.
import Observation

/// A question that waits for the user.
struct PendingQuestion: Identifiable, Sendable {
    /// Tells questions apart.
    let id = UUID()
    /// Who asks.
    let message: AgentMessage
    /// What.
    let question: AgentQuestion
    /// Where the agent runs.
    let place: TerminalPlace?
    /// When it goes back to the terminal.
    let deadline: Date
    /// The hook that waits for the answer.
    let connection: LocalSocketConnection
}

/// A reply that an agent finished.
struct FinishedReply: Identifiable, Sendable {
    /// Tells replies apart.
    let id = UUID()
    /// Who finished.
    let message: AgentMessage
    /// Its last words, on one line.
    let words: String
    /// What it cost, if that's known.
    let cost: SessionCost?
    /// Where the agent runs.
    let place: TerminalPlace?
    /// When.
    let time: Date
}

/// What the island shows about agents.
@MainActor
@Observable
final class ApprovalsModel {
    /// The questions, oldest first. Only the first one can be answered.
    fileprivate(set) var pending: [PendingQuestion] = []
    /// The last replies, newest first.
    fileprivate(set) var replies: [FinishedReply] = []
    /// Whether the buttons work: not in the first moment after something new appears, when a click was
    /// meant for whatever was there before.
    fileprivate(set) var isArmed = false

    /// Arms the buttons after a moment.
    @ObservationIgnored private let alarm = DeadlineAlarm()
    /// How long that is.
    @ObservationIgnored private let delay: Duration

    /// How many replies are remembered.
    private static let remembered = 20

    /// Creates an empty model.
    /// - Parameter delay: How long the buttons do nothing at first.
    init(delay: Duration) {
        // Kept.
        self.delay = delay
    }

    /// The question that's shown.
    var current: PendingQuestion? {
        // The oldest: it has the least time left.
        pending.first
    }

    /// Adds a question.
    /// - Parameter question: The question.
    func add(_ question: PendingQuestion) {
        // At the end.
        pending.append(question)
        // It's the one that's shown.
        if pending.count == 1 { rearm() }
    }

    /// Takes a question away.
    /// - Parameter id: Which one.
    /// - Returns: The question, or nil if it's gone already.
    @discardableResult
    func remove(_ id: UUID) -> PendingQuestion? {
        // Its place.
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return nil }
        // Taken out.
        let question = pending.remove(at: index)
        // Another one is shown now.
        if index == 0 { rearm() }
        // For its answer.
        return question
    }

    /// Adds a finished reply.
    /// - Parameter reply: The reply.
    func add(_ reply: FinishedReply) {
        // One per session is enough.
        replies.removeAll { $0.message.session == reply.message.session && !$0.message.session.isEmpty }
        // On top.
        replies.insert(reply, at: 0)
        // Not forever.
        if replies.count > Self.remembered { replies.removeLast(replies.count - Self.remembered) }
    }

    /// Makes the buttons wait again.
    func rearm() {
        // Not yet.
        isArmed = false
        // Nothing to answer.
        guard !pending.isEmpty else { return alarm.cancel() }
        // In a moment.
        alarm.arm(at: .now + delay) { [weak self] in self?.isArmed = true }
    }

    /// Back to nothing.
    func reset() {
        // No questions.
        pending = []
        // No replies.
        replies = []
        // Nothing to click.
        isArmed = false
        // No waiting.
        alarm.cancel()
    }
}

/// How a question fits under the notch.
struct ApprovalLayout {
    /// The room each side of the notch gets.
    static let wing: CGFloat = 92
    /// The size of the text that's asked about, in points.
    static let fontSize: CGFloat = 11
    /// The most lines that are shown without a review.
    static let lines = 3
    /// The narrowest the strip gets at full size, on a display without a notch.
    static let narrowest: CGFloat = 282
    /// The space on both sides of the text.
    static let sides: CGFloat = 32
    /// The space above, below and between the rows, and in the buttons. The Minimal layout doesn't shrink it.
    static let gaps: CGFloat = 38

    /// The Minimal layout's scale, or 1.
    var scale: CGFloat = 1
    /// The scale of the user's text size.
    var textScale: CGFloat = 1

    /// How many lines some text needs, or nil if it needs more than there are.
    ///
    /// The answer is on the safe side: what's shown must be all there is.
    /// - Parameter text: The text.
    func lines(for text: String) -> Int? {
        // Far too long to measure.
        guard text.utf8.count < 1000 else { return nil }
        // As it's drawn.
        let font = NSFont.monospacedSystemFont(ofSize: Self.fontSize * scale, weight: .regular)
        // At the narrowest.
        let width = Self.narrowest * scale - Self.sides
        /// How high some text gets.
        func height(_ text: String) -> CGFloat {
            // As wide as it may be.
            (text as NSString).boundingRect(
                with: CGSize(width: width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin],
                attributes: [.font: font]
            ).height
        }
        // Compared with a single line; an empty line at the end counts as well.
        let count = Int((height(text + "x") / height("x")).rounded())
        // Or too many.
        return count <= Self.lines ? count : nil
    }

    /// The height of the strip under the notch, before the island applies the Minimal layout's scale.
    /// - Parameter question: What's asked.
    func height(for question: AgentQuestion) -> CGFloat {
        /// A line's height.
        /// - Parameter font: Its font.
        func line(_ font: NSFont) -> CGFloat {
            // Whole points, and a little more for the other typefaces.
            (font.ascender - font.descender + font.leading).rounded(.up) + 1
        }
        // The title and the buttons follow the text size.
        let words = line(.systemFont(ofSize: Self.fontSize * scale * textScale))
        // The text itself doesn't. A long one shows its beginning.
        let text =
            line(.monospacedSystemFont(ofSize: Self.fontSize * scale, weight: .regular))
            * CGFloat(lines(for: question.text) ?? 2)
        // The island multiplies by the scale, so it's taken out here.
        return ((Self.gaps + 2 * words + text) / scale).rounded(.up)
    }
}

/// What the Settings page shows of the running feature.
@MainActor
@Observable
final class AgentApprovalsStatus {
    /// The one the app uses.
    static let shared = AgentApprovalsStatus()
    /// Whether the feature runs.
    var isRunning = false
    /// The agents whose settings have our entries.
    var installed: Set<ApprovalAgent> = []
    /// Why an agent's settings couldn't be changed.
    var problems: [ApprovalAgent: String] = [:]
    /// The standing approvals, while the feature runs.
    var standing: StandingApprovals?

    /// Creates an empty one; tests use their own.
    init() {}
}
