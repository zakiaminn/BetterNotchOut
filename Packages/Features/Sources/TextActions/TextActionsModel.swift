// NotchKit describes settings.
import NotchKit
// Observation redraws the bar.
import Observation
// Translate runs translations.
import Translate

/// The text actions' settings (INP-07).
enum TextActionsSettings {
    /// Whether the bar appears by itself after selecting text.
    static let appears = SettingKey<Bool>("textActions.appears", default: true)
    /// The actions turned off, by name; new ones are on.
    static let hidden = SettingKey<[String]>("textActions.hidden", default: [])
    /// Apps where the bar never appears by itself.
    static let ignoredApps = SettingKey<[String]>("textActions.ignoredApps", default: [])
}

/// Something to do with selected text.
enum TextAction: String, CaseIterable, Identifiable, Sendable {
    /// Copies it.
    case copy
    /// Searches the web for it.
    case search
    /// Looks it up in the dictionary.
    case lookUp
    /// Translates it.
    case translate

    /// The name is the key.
    var id: String { rawValue }

    /// What it's called.
    var title: String {
        // By kind.
        switch self {
        // Copy.
        case .copy: String(localized: "Copy", bundle: .module)
        // Search.
        case .search: String(localized: "Search", bundle: .module)
        // Look up.
        case .lookUp: String(localized: "Look Up", bundle: .module)
        // Translate.
        case .translate: String(localized: "Translate", bundle: .module)
        }
    }

    /// Its symbol.
    var systemImage: String {
        // By kind.
        switch self {
        // Two pages.
        case .copy: "doc.on.doc"
        // A glass.
        case .search: "magnifyingglass"
        // A book.
        case .lookUp: "character.book.closed"
        // Speech.
        case .translate: "character.bubble"
        }
    }

    /// Whether it makes sense for a text: dictionaries know words, not paragraphs.
    /// - Parameter text: The text.
    func suits(_ text: String) -> Bool {
        // By kind.
        switch self {
        // Anything.
        case .copy: true
        // Engines cut off long ones anyway.
        case .search: text.count <= 300
        // A few words.
        case .lookUp: text.split(whereSeparator: \.isWhitespace).count <= 4
        // Where macOS can.
        case .translate: TextTranslation.isAvailable
        }
    }
}

/// What the bar shows.
@MainActor
@Observable
final class TextActionsModel {
    /// A translation in the bar.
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

    /// The selected text.
    var text = ""
    /// The actions offered.
    var actions: [TextAction] = []
    /// The translation shown, if any.
    var translating: Translating? {
        // The bar grows or shrinks around it.
        didSet { if translating != oldValue { resized() } }
    }
    /// Whether the pointer is on the bar, which keeps it there.
    var isHovered = false
    /// Does something with the text.
    @ObservationIgnored var perform: @MainActor (TextAction) -> Void = { _ in }
    /// Copies the translation.
    @ObservationIgnored var copyTranslation: @MainActor () -> Void = {}
    /// Tells the panel the bar's size changed.
    @ObservationIgnored var resized: @MainActor () -> Void = {}
}
