// Foundation provides string trimming.
import Foundation
// NotchKit provides the settings store.
import NotchKit
// Observation provides the @Observable macro.
import Observation

/// Where a save stands.
enum QuickNotesStatus: Equatable, Sendable {
    /// Nothing happening.
    case idle
    /// The script is running.
    case saving
    /// The last note reached Notes.
    case saved
    /// The last save failed; the message says why.
    case failed(String)
}

/// The note being written and the "Save to Notes" action (CAL-09).
@MainActor
@Observable
final class QuickNotesModel {
    /// The note being written.
    var draft: String {
        // Typing starts a new note's story.
        didSet {
            // Only real changes count.
            guard draft != oldValue else { return }
            // An old "Saved" or error no longer applies.
            if status != .saving { status = .idle }
            // Let the feature schedule a save of the draft.
            onDraftChange?()
        }
    }
    /// Where the last save stands.
    private(set) var status: QuickNotesStatus = .idle

    /// Where the draft and the folder are kept.
    @ObservationIgnored private let settings: SettingsStore
    /// Runs the Notes script.
    @ObservationIgnored private let runner: any AppleScriptRunning
    /// Runs after every change to the draft, so the feature can save it a moment later.
    @ObservationIgnored var onDraftChange: (@MainActor () -> Void)?

    /// Loads the saved draft.
    /// - Parameters:
    ///   - settings: Where the draft and the folder are kept.
    ///   - runner: Runs the Notes script.
    init(settings: SettingsStore, runner: any AppleScriptRunning) {
        // Keep the store.
        self.settings = settings
        // Keep the runner.
        self.runner = runner
        // The draft from last time.
        draft = settings[QuickNotesSettings.draft]
    }

    /// The Notes folder new notes go to.
    var folder: String {
        // The setting, or the default when blank.
        let name = settings[QuickNotesSettings.folder].trimmingCharacters(in: .whitespacesAndNewlines)
        // Blank means the default.
        return name.isEmpty ? NotesScript.defaultFolder : name
    }

    /// Whether there's something to save and no save running.
    var canSave: Bool {
        // Some text, and not already saving.
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && status != .saving
    }

    /// Writes the draft to the settings store, if it changed.
    func persistDraft() {
        // The store skips writes that change nothing.
        settings[QuickNotesSettings.draft] = draft
    }

    /// Saves the draft as a new note in Notes, then empties it. The script runs off the main
    /// thread; the first time, macOS asks the user to let BetterNotchOut control Notes.
    func save() async {
        // Nothing to save, or already saving.
        guard canSave else { return }
        // Saving.
        status = .saving
        // The script for this text and folder.
        let script = NotesScript.make(text: draft, folder: folder)
        // Run it.
        do {
            // Off the main thread.
            try await runner.run(script)
            // The note is in Notes: start a fresh one.
            draft = ""
            // Forget the saved draft now rather than a moment later.
            persistDraft()
            // Say so.
            status = .saved
        } catch {
            // Keep the text and say why.
            status = .failed(error.localizedDescription)
        }
    }

    /// Throws the draft away.
    func clear() {
        // Empty.
        draft = ""
        // Forget it at once.
        persistDraft()
    }
}
