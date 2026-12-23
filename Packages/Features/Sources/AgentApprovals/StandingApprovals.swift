// Foundation provides files.
import Foundation
// NotchKit writes private files.
import NotchKit
// Observation updates the Settings page.
import Observation

/// Something an agent may always do: exactly this, in exactly this folder.
struct StandingApproval: Codable, Equatable, Identifiable, Sendable {
    /// Tells entries apart.
    var id = UUID()
    /// Which agent.
    var agent: ApprovalAgent
    /// In which folder.
    var folder: String
    /// Which tool.
    var tool: String
    /// With what: see `AgentQuestion.key`.
    var key: String
    /// What it covers, in words.
    var subject: String
    /// When the user allowed it.
    var added: Date
    /// How often it answered.
    var uses = 0

    /// Whether it covers a question.
    /// - Parameters:
    ///   - question: The question.
    ///   - message: Its message.
    func covers(_ question: AgentQuestion, from message: AgentMessage) -> Bool {
        // Exactly the same, with nothing left open.
        agent == message.agent && folder == message.folder && tool == question.tool && key == question.key
            && !folder.isEmpty && !key.isEmpty
    }
}

/// The list of standing approvals, in a file that only the user can read.
@MainActor
@Observable
final class StandingApprovals {
    /// The list, newest first.
    private(set) var list: [StandingApproval]
    /// The file.
    @ObservationIgnored private let file: URL

    /// Reads the list.
    /// - Parameter folder: Our folder.
    init(folder: URL) {
        // Next to the script.
        file = folder.appendingPathComponent("standing-approvals.json")
        // A damaged file means none.
        list =
            (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([StandingApproval].self, from: $0) } ?? []
    }

    /// Allows something from now on.
    /// - Parameters:
    ///   - question: What.
    ///   - message: Its message.
    ///   - now: The current time.
    func add(_ question: AgentQuestion, from message: AgentMessage, now: Date = Date()) {
        // The entry.
        let entry = StandingApproval(
            agent: message.agent, folder: message.folder, tool: question.tool, key: question.key,
            subject: question.subject, added: now)
        // Nothing to go by, or known already.
        guard entry.covers(question, from: message), !list.contains(where: { $0.covers(question, from: message) })
        else { return }
        // On top.
        list.insert(entry, at: 0)
        // Saved.
        save()
    }

    /// Takes one back.
    /// - Parameter id: Which one.
    func remove(_ id: UUID) {
        // Gone.
        list.removeAll { $0.id == id }
        // Saved.
        save()
    }

    /// Takes all of them back.
    func removeAll() {
        // Gone.
        list = []
        // Saved.
        save()
    }

    /// Looks whether a question is allowed already, and counts it.
    /// - Parameters:
    ///   - question: The question.
    ///   - message: Its message.
    func allows(_ question: AgentQuestion, from message: AgentMessage) -> Bool {
        // The entry that covers it.
        guard let index = list.firstIndex(where: { $0.covers(question, from: message) }) else { return false }
        // Once more.
        list[index].uses += 1
        // Saved.
        save()
        // Allowed.
        return true
    }

    /// Writes the list.
    private func save() {
        // An empty list needs no file.
        guard !list.isEmpty else {
            // Gone.
            try? FileManager.default.removeItem(at: file)
            // Done.
            return
        }
        // As JSON.
        guard let data = try? JSONEncoder().encode(list) else { return }
        // For the user only.
        try? ConfigFileEditor.makePrivateFolder(file.deletingLastPathComponent())
        // The file as well.
        try? ConfigFileEditor.writePrivately(data, to: file)
    }
}
