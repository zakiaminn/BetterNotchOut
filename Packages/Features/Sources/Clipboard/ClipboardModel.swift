// AppKit provides NSImage.
import AppKit
// Observation provides @Observable.
import Observation

/// Which list the clipboard tab shows.
enum ClipboardPane: String, CaseIterable, Sendable, Identifiable {
    /// Everything copied, newest first.
    case history
    /// Saved lists and snippets.
    case saved

    /// Stable identity for pickers.
    var id: String {
        // The raw value.
        rawValue
    }

    /// The picker label.
    var title: String {
        // Per pane.
        switch self {
        // History.
        case .history: return String(localized: "History", bundle: .module)
        // Saved.
        case .saved: return String(localized: "Saved", bundle: .module)
        }
    }
}

/// What the clipboard views ask the feature to do. The feature implements it; the views only
/// read the model and call these.
@MainActor
protocol ClipboardModelDelegate: AnyObject {
    /// Reloads the visible list from the store.
    func reload()
    /// Pastes (or copies, when pasting is off or not allowed) a history clip.
    /// - Parameters:
    ///   - id: The clip.
    ///   - plainText: Paste unformatted text and restore the clipboard afterwards.
    func pick(_ id: Int64, plainText: Bool)
    /// Copies a clip without pasting.
    /// - Parameter id: The clip.
    func copy(_ id: Int64)
    /// Copies text the app made (a smart action's result, a rewrite).
    /// - Parameter text: The text.
    func copyText(_ text: String)
    /// Opens a URL (a link, tel:, mailto:).
    /// - Parameter url: Where to go.
    func open(_ url: URL)
    /// Deletes a clip from history.
    /// - Parameter id: The clip.
    func delete(_ id: Int64)
    /// Pins or unpins a clip (pinned clips survive trimming and clearing).
    /// - Parameter clip: The clip.
    func togglePin(_ clip: ClipSummary)
    /// Saves a clip into a list.
    /// - Parameters:
    ///   - id: The clip.
    ///   - listID: The list.
    func save(_ id: Int64, toList listID: Int64)
    /// Rewrites a clip's text on-device and copies the result.
    /// - Parameters:
    ///   - clip: The clip.
    ///   - style: How.
    func rewrite(_ clip: ClipSummary, style: RewriteStyle)
    /// Pastes a saved item.
    /// - Parameter item: The item.
    func pickSaved(_ item: SavedItem)
    /// Adds a snippet to the selected list.
    /// - Parameters:
    ///   - text: What it pastes.
    ///   - title: Optional title.
    ///   - abbreviation: Optional abbreviation for text expansion.
    func addSnippet(text: String, title: String?, abbreviation: String?)
    /// Saves an edited snippet.
    /// - Parameter item: The item.
    func updateSaved(_ item: SavedItem)
    /// Deletes a saved item.
    /// - Parameter id: The item.
    func deleteSaved(_ id: Int64)
    /// Makes a new list.
    /// - Parameter name: Its name.
    func createList(named name: String)
    /// Deletes a list and its items.
    /// - Parameter id: The list.
    func deleteList(_ id: Int64)
    /// Loads a clip's thumbnail (image clips) or site icon (links).
    /// - Parameter id: The clip.
    func thumbnail(for id: Int64) async -> Data?
    /// Opens System Settings where Accessibility is granted.
    func openAccessibilitySettings()
    /// The tab or strip appeared or went away.
    /// - Parameter visible: Whether it's on screen.
    func visibilityChanged(_ visible: Bool)
    /// Closes the bottom strip.
    func closeStrip()
    /// The search field gained or lost focus (digit shortcuts pause while typing).
    /// - Parameter focused: Whether it has focus.
    func searchFocusChanged(_ focused: Bool)
}

/// What the clipboard tab and the bottom strip show.
@MainActor
@Observable
final class ClipboardModel {
    /// History clips matching the search and filter, newest first.
    var clips: [ClipSummary] = []
    /// The search text.
    var query = "" {
        // Reload when it changes.
        didSet {
            // Only real changes.
            guard query != oldValue else { return }
            // Ask for the new matches.
            delegate?.reload()
        }
    }
    /// Only clips of this kind, or nil for all.
    var kindFilter: ClipKind? {
        // Reload when it changes.
        didSet {
            // Only real changes.
            guard kindFilter != oldValue else { return }
            // Ask for the new matches.
            delegate?.reload()
        }
    }
    /// The visible pane.
    var pane = ClipboardPane.history {
        // Reload when it changes.
        didSet {
            // Only real changes.
            guard pane != oldValue else { return }
            // Load the other pane.
            delegate?.reload()
        }
    }
    /// Saved lists.
    var lists: [SavedList] = []
    /// The list shown in the saved pane.
    var selectedListID: Int64? {
        // Reload when it changes.
        didSet {
            // Only real changes.
            guard selectedListID != oldValue else { return }
            // Load its items.
            delegate?.reload()
        }
    }
    /// The selected list's items.
    var savedItems: [SavedItem] = []
    /// Whether Accessibility is granted, so picks paste rather than only copy.
    var canPaste = false
    /// Whether picking a clip pastes it (off: only copies).
    var pasteOnPick = true
    /// Whether to offer smart actions.
    var smartActionsOn = true
    /// Whether to offer cleaned links.
    var offersCleanLinks = true
    /// Whether on-device rewriting can run (macOS 26 with Apple Intelligence, and switched on).
    var rewriteAvailable = false
    /// Whether capturing is paused.
    var isPaused = false
    /// Whether macOS blocks reading the clipboard ("Paste from Other Apps" set to deny or ask).
    var pasteboardAccessNote: String?
    /// A clip being rewritten, for a spinner.
    var rewritingID: Int64?
    /// A short message (an error, "Copied"), cleared after a moment.
    var message: String?
    /// Who runs the actions.
    weak var delegate: (any ClipboardModelDelegate)?

    /// Whether the history pane has something to show.
    var isEmpty: Bool {
        // No clips.
        clips.isEmpty
    }

    /// Clears everything shown, for when the feature stops.
    func clear() {
        // Lists.
        clips = []
        // Saved.
        savedItems = []
        // Lists.
        lists = []
        // Messages.
        message = nil
        // Spinner.
        rewritingID = nil
    }
}
