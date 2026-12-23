// Foundation provides JSON.
import Foundation

/// What a hook sent: who, from where, and what about.
struct AgentMessage: Sendable {
    /// What it's about.
    enum Event: Sendable {
        /// May it do something?
        case permission(AgentQuestion)
        /// It waits for something that only the terminal can answer.
        case waiting(String)
        /// It has finished its reply, with these last words.
        case finished(String)
    }

    /// The agent.
    var agent: ApprovalAgent
    /// The process that ran the hook.
    var process: pid_t
    /// The app the agent runs in, as far as the hook knows.
    var app: String?
    /// The session.
    var session: String
    /// The folder it works in.
    var folder: String
    /// The session's log.
    var transcript: String?
    /// What it's about.
    var event: Event

    /// Whether the hook waits for an answer.
    var isQuestion: Bool {
        // Only for this one.
        if case .permission = event { true } else { false }
    }

    /// The folder's name.
    var project: String {
        // The last part.
        (folder as NSString).lastPathComponent
    }

    /// Reads a message.
    /// - Parameter data: A line with the agent, the process and the app, then the agent's JSON.
    /// - Returns: Nil for something else, or for an event nobody has to hear about.
    init?(_ data: Data) {
        // The first line.
        guard let end = data.firstIndex(of: UInt8(ascii: "\n")) else { return nil }
        // Its three parts.
        let words = String(decoding: data[..<end], as: UTF8.self).split(
            separator: "\t", omittingEmptySubsequences: false)
        // Who and what.
        guard words.count == 3, let agent = ApprovalAgent(rawValue: String(words[0])), let process = pid_t(words[1]),
            let body = try? JSONSerialization.jsonObject(with: data[data.index(after: end)...]) as? [String: Any],
            let event = Self.event(in: body, of: agent)
        else { return nil }
        // Kept.
        self.agent = agent
        // Kept.
        self.process = process
        // If it's known.
        app = words[2].isEmpty ? nil : String(words[2])
        // Kept.
        session = body["session_id"] as? String ?? ""
        // Kept.
        folder = body["cwd"] as? String ?? ""
        // If it's known.
        transcript = body["transcript_path"] as? String
        // Kept.
        self.event = event
    }

    /// What a hook's JSON is about.
    /// - Parameters:
    ///   - body: The JSON.
    ///   - agent: Whose it is.
    private static func event(in body: [String: Any], of agent: ApprovalAgent) -> Event? {
        // By the hook's name.
        switch body["hook_event_name"] as? String {
        // A tool wants to run.
        case "PermissionRequest":
            // Which one, with what. Input of a shape we don't know can't be shown, so it isn't asked about here.
            guard let tool = body["tool_name"] as? String, let input = body["tool_input"] as? [String: Any] else {
                // The terminal asks.
                return nil
            }
            // A choice or a plan can't be answered with yes or no.
            if let words = AgentQuestion.terminalOnly(tool: tool, input: input) { return .waiting(words) }
            // Yes or no.
            return .permission(AgentQuestion(agent: agent, tool: tool, input: input))
        // Something else that needs the user.
        case "Notification":
            // Permission has its own hook, and having nothing to do is what "finished" says already.
            guard let kind = body["notification_type"] as? String,
                ["elicitation_dialog", "agent_needs_input"].contains(kind)
            else { return nil }
            // In its own words.
            return .waiting(body["message"] as? String ?? "")
        // A reply is done.
        case "Stop":
            // It goes on because another hook said so.
            guard body["stop_hook_active"] as? Bool != true else { return nil }
            // Its last words.
            return .finished(body["last_assistant_message"] as? String ?? "")
        // Not ours.
        default: return nil
        }
    }
}

/// What an agent wants to do.
struct AgentQuestion: Equatable, Sendable {
    /// The kinds of things agents do, for the words and the icon.
    enum Kind: Equatable, Sendable {
        /// Runs a command.
        case command
        /// Changes a file.
        case change
        /// Reads a file.
        case read
        /// Opens a web page or searches.
        case web
        /// Something else.
        case other
    }

    /// The tool's name.
    var tool: String
    /// What it does.
    var kind: Kind
    /// All of what it was given, ready to read. Nothing is left out: this is what the user says yes to.
    var text: String
    /// What a standing approval has to match, exactly.
    var key: String
    /// What a standing approval covers, in words.
    var subject: String

    /// Claude Code's own tools that change a file and name it.
    private static let changes = [
        "Edit": "file_path", "Write": "file_path", "MultiEdit": "file_path", "NotebookEdit": "notebook_path",
    ]

    /// Reads a tool's input.
    /// - Parameters:
    ///   - agent: Who asks.
    ///   - tool: The tool's name.
    ///   - input: What it was given.
    init(agent: ApprovalAgent, tool: String, input: [String: Any]) {
        // Shown as it is, without tricks.
        self.tool = Self.visible(tool).replacingOccurrences(of: "\n", with: " ")
        // The agents' own shell. Other programs' tools can have a command as well, but it runs somewhere else.
        if tool == "Bash", let command = input["command"] as? String {
            // Runs something.
            kind = .command
            // In Claude Code the description is its own words about the command, and not what runs. In Codex it
            // can be the question itself: which server a command wants to reach.
            let input = agent == .claude ? input.filter { $0.key != "description" } : input
            // The command itself, then everything that's special about how it runs.
            text = Self.visible(
                ([command] + Self.lines(input.filter { $0.key != "command" })).joined(separator: "\n"))
            // Exactly the same command, run the same way.
            key = Self.canonical(input)
            // The same words.
            subject = text
        } else if agent == .claude, let name = Self.changes[tool], let file = input[name] as? String {
            // Changes something.
            kind = .change
            // The file, then what changes.
            text = Self.visible(([file] + Self.lines(input.filter { $0.key != name })).joined(separator: "\n"))
            // Any change to exactly this file.
            key = file
            // The file.
            subject = Self.visible(file)
        } else {
            // By name.
            kind = agent != .claude ? .other : tool == "Read" ? .read : tool.hasPrefix("Web") ? .web : .other
            // Name by name.
            subject = Self.visible(Self.lines(input).joined(separator: "\n"))
            // The tool's name comes first: for most tools it says what happens. Reading is in the title.
            text = kind == .read ? subject : self.tool + (subject.isEmpty ? "" : "\n" + subject)
            // Exactly the same input.
            key = Self.canonical(input)
        }
    }

    /// The question of a tool that needs more than yes or no.
    /// - Parameters:
    ///   - tool: The tool's name.
    ///   - input: What it was given.
    /// - Returns: The question's words, or nil if yes or no is enough.
    static func terminalOnly(tool: String, input: [String: Any]) -> String? {
        // By name.
        switch tool {
        // A choice.
        case "AskUserQuestion":
            // The first question.
            return (input["questions"] as? [[String: Any]])?.first?["question"] as? String ?? ""
        // A plan: saying yes also means choosing how to go on.
        case "ExitPlanMode": return String(localized: "The plan is ready.", bundle: .module)
        // Everything else.
        default: return nil
        }
    }

    /// Inputs as lines: "name: value", longer ones below their name.
    /// - Parameter input: The inputs.
    private static func lines(_ input: [String: Any]) -> [String] {
        // Always in the same order.
        input.sorted { $0.key < $1.key }.map { name, value in
            // Text as it is, everything else as JSON.
            let text = value as? String ?? canonical(value)
            // Its own lines if it has some.
            return text.contains(where: \.isNewline) ? "\(name):\n\(text)" : "\(name): \(text)"
        }
    }

    /// The same text for the same value, always.
    /// - Parameter value: A value from JSON.
    private static func canonical(_ value: Any) -> String {
        // In order, on one line.
        (try? JSONSerialization.data(
            withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]))
            .map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// Text in which nothing can hide: characters that can't be seen, or that turn the direction of the text
    /// around, are written as codes.
    /// - Parameter text: The text.
    static func visible(_ text: String) -> String {
        // Character by character, below the level at which some of them melt together.
        text.unicodeScalars.reduce(into: "") { result, scalar in
            // By kind.
            switch scalar.properties.generalCategory {
            // Line breaks and tabs can be seen.
            case .control where scalar == "\n" || scalar == "\t": result.unicodeScalars.append(scalar)
            // Parts of an emoji, harmless and common.
            case _ where Self.joins(scalar, after: result.unicodeScalars.last):
                // As it is.
                result.unicodeScalars.append(scalar)
            // Everything that hides or moves text.
            case .control, .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
                // Its code.
                result += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            // Letters and marks that aren't drawn, and the empty Braille sign.
            case _ where scalar.properties.isDefaultIgnorableCodePoint || scalar == "\u{2800}":
                // Its code.
                result += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            // A space that isn't one.
            case .spaceSeparator where scalar != " ":
                // Its code.
                result += "\\u{\(String(scalar.value, radix: 16, uppercase: true))}"
            // Letters and signs.
            default: result.unicodeScalars.append(scalar)
            }
        }
    }

    /// Whether a character that can't be seen belongs to the emoji in front of it: one that asks for colors, or
    /// one that ties two emoji together.
    /// - Parameters:
    ///   - scalar: The character.
    ///   - last: What's in front of it.
    private static func joins(_ scalar: Unicode.Scalar, after last: Unicode.Scalar?) -> Bool {
        // Digits count as emoji too, but nothing needs to follow those.
        guard let last, scalar == "\u{FE0F}" || scalar == "\u{200D}" else { return false }
        // A real one, or one that has its colors already.
        return last.properties.isEmoji && !last.isASCII || last == "\u{FE0F}" && scalar == "\u{200D}"
    }
}
