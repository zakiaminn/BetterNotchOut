// Foundation provides Data.
import Foundation
// NotchKit provides SettingKey.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// The Obsidian card's settings (HOME-05).
enum ObsidianSettings {
    /// The vault folder's absolute path; empty until the user picks one.
    static let vaultPath = SettingKey<String>("obsidian.vaultPath", default: "")
    /// The note's path inside the vault, such as "Daily/Today.md"; empty until picked.
    static let notePath = SettingKey<String>("obsidian.notePath", default: "")
}

/// What the Obsidian card shows (HOME-05).
@MainActor
@Observable
final class ObsidianModel {
    /// Where the card is.
    enum Status: Equatable {
        /// No vault or note chosen.
        case notConfigured
        /// Chosen but not read yet.
        case loading
        /// Read; `tasks` holds the checkboxes.
        case ready
        /// Couldn't be read.
        case failed(ObsidianError)
    }

    /// Where the card is.
    private(set) var status: Status = .notConfigured
    /// The note's name, without ".md".
    private(set) var noteName = ""
    /// The note's checkboxes, in order.
    private(set) var tasks: [ObsidianTask] = []
    /// A tick that was refused or failed, shown until the next tick or a new note.
    private(set) var notice: ObsidianError?
    /// Lines with a tick being written, so they can't be clicked twice.
    private(set) var pendingLines: Set<Int> = []

    /// Creates an empty model.
    init() {}

    /// How many boxes are ticked.
    var doneCount: Int {
        // Count the ticked ones.
        tasks.filter(\.isDone).count
    }

    /// Shows the setup state: not chosen, or chosen and about to be read.
    /// - Parameters:
    ///   - configured: Whether a vault and a note are chosen.
    ///   - name: The note's name.
    func reset(configured: Bool, name: String) {
        // Waiting to read, or waiting for the user.
        status = configured ? .loading : .notConfigured
        // The name, so the header shows straight away.
        noteName = name
        // Nothing read yet.
        tasks = []
        // No old notice.
        notice = nil
        // Nothing being written.
        pendingLines = []
    }

    /// Shows a note's contents.
    /// - Parameter data: The note's bytes.
    func show(_ data: Data) {
        // The checkboxes.
        let parsed = ObsidianNote.tasks(in: data)
        // Only write real changes, so the card doesn't redraw for nothing.
        if parsed != tasks { tasks = parsed }
        // Read.
        status = .ready
    }

    /// Shows why the note couldn't be read.
    /// - Parameter error: The reason.
    func show(_ error: ObsidianError) {
        // Nothing to list.
        tasks = []
        // The reason.
        status = .failed(error)
    }

    /// Marks a line as being written.
    /// - Parameter line: The task's line.
    func beginWriting(_ line: Int) {
        // Busy.
        pendingLines.insert(line)
        // A new attempt replaces an old notice.
        notice = nil
    }

    /// Marks a line's write as finished, successful or not.
    /// - Parameters:
    ///   - line: The task's line.
    ///   - error: Why it failed, or nil.
    func endWriting(_ line: Int, error: ObsidianError?) {
        // Not busy any more.
        pendingLines.remove(line)
        // Say why, if it failed.
        notice = error
    }
}
