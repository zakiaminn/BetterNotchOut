// Foundation trims the query.
import Foundation
// NotchKit describes commands.
import NotchKit
// Observation redraws the tab.
import Observation
// Translate runs translations.
import Translate

/// The command palette's settings (INP-02, INP-03, INP-04).
enum PaletteSettings {
    /// Whether files are searched.
    static let searchesFiles = SettingKey<Bool>("palette.files", default: true)
    /// Whether currencies are converted, which fetches the day's rates.
    static let convertsCurrency = SettingKey<Bool>("palette.currency", default: true)
    /// Whether what was run comes first next time.
    static let remembers = SettingKey<Bool>("palette.remembers", default: true)
    /// What was run, as JSON (`[PaletteUse]`), newest first.
    static let history = SettingKey<String>("palette.history", default: "")
}

/// One line of the palette.
@MainActor
struct PaletteRow: Identifiable {
    /// What running a row does to the island.
    enum After {
        /// Closes it first, so the app behind is in front.
        case closes
        /// Leaves it open (another tab, a translation).
        case stays
    }

    /// Its key.
    let id: String
    /// What it is.
    let title: String
    /// More about it, or nil.
    var subtitle: String?
    /// Its symbol.
    let systemImage: String
    /// A file whose icon is shown instead, or nil.
    var iconPath: String?
    /// What Return does, when it isn't obvious.
    var hint: String?
    /// What it does to the island.
    var after = After.closes
    /// Whether it's worth remembering.
    var isCommand = false
    /// Runs it.
    let perform: @MainActor () -> Void
}

/// What the palette shows: the field, the rows and a running translation.
@MainActor
@Observable
final class PaletteModel {
    /// A translation in the palette.
    enum Translating: Equatable {
        /// On its way.
        case running(TextTranslation)
        /// Done.
        case done(TextTranslation, String)
        /// It failed, in the system's words.
        case failed(TextTranslation, String)

        /// What was asked.
        var request: TextTranslation {
            // Each has it.
            switch self {
            case .running(let request), .done(let request, _), .failed(let request, _): request
            }
        }
    }

    /// What's typed.
    var query = "" {
        // Only real changes.
        didSet { if query != oldValue { changed() } }
    }
    /// The rows, best first.
    var rows: [PaletteRow] = []
    /// The chosen row's ID.
    var selection: String?
    /// The translation shown instead of the rows, if any.
    var translating: Translating?
    /// Whether the tab is on screen.
    var isVisible = false
    /// Tells the feature the query changed.
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    /// Tells the feature the tab appeared or went away.
    @ObservationIgnored var visibilityChanged: @MainActor (Bool) -> Void = { _ in }
    /// Return: runs the chosen row.
    @ObservationIgnored var submit: @MainActor () -> Void = {}
    /// A click: runs a row.
    @ObservationIgnored var run: @MainActor (PaletteRow) -> Void = { _ in }
    /// Escape: goes back a step.
    @ObservationIgnored var cancel: @MainActor () -> Void = {}

    /// Replaces the rows, keeping the chosen one unless the query changed.
    /// - Parameters:
    ///   - rows: The new rows.
    ///   - resets: Whether to choose the first one again.
    func show(_ rows: [PaletteRow], resets: Bool) {
        // Shown.
        self.rows = rows
        // Still there.
        let kept = !resets && rows.contains { $0.id == selection }
        // Else the first.
        if !kept { selection = rows.first?.id }
    }

    /// Moves the choice, around the ends.
    /// - Parameter offset: Down (1) or up (-1).
    func move(by offset: Int) {
        // Nothing to choose.
        guard !rows.isEmpty else { return }
        // Where it is.
        let index = rows.firstIndex { $0.id == selection } ?? (offset > 0 ? -1 : 0)
        // Around the ends.
        selection = rows[(index + offset + rows.count) % rows.count].id
    }
}
