// AppIntents puts actions into the Shortcuts app.
import AppIntents
// NotchKit shows messages.
import NotchKit

/// The Shortcuts action that shows a message on the island (NOTI-08). It works only while Links and
/// Shortcuts is on in Settings, and shows words, never anything else.
struct ShowMessageIntent: AppIntent {
    /// Its name in Shortcuts.
    static let title: LocalizedStringResource = "Show Message on the Island"
    /// What it does.
    static let description = IntentDescription(
        "Shows a title and a message beside the notch for a few seconds. Turn on Links and Shortcuts in BetterNotchOut's settings first."
    )
    /// The app stays where it is.
    static let openAppWhenRun = false

    /// The first line.
    @Parameter(title: "Title", description: "At most 120 characters.")
    var messageTitle: String
    /// The rest.
    @Parameter(title: "Message", description: "At most 500 characters.")
    var text: String?
    /// The symbol.
    @Parameter(title: "Symbol", description: "The name of an SF Symbol, like “star.fill”.")
    var symbol: String?
    /// How long.
    @Parameter(title: "Seconds", description: "How long it shows.", default: 4, inclusiveRange: (1, 10))
    var seconds: Double

    /// How it reads in a Shortcut.
    static var parameterSummary: some ParameterSummary {
        // The two that matter first.
        Summary("Show \(\.$messageTitle) with \(\.$text) on the island") {
            // The rest behind the arrow.
            \.$symbol
            // How long.
            \.$seconds
        }
    }

    /// Shows it, or says why not.
    @MainActor
    func perform() async throws -> some IntentResult {
        // Either way.
        do {
            // The same checks as for links.
            try await IslandMessageCenter.shared.run(
                IslandMessage(title: messageTitle, text: text, symbol: symbol, seconds: seconds))
        } catch let error as IslandMessageError {
            // In our words, which Shortcuts shows.
            throw ShowMessageFailure(reason: error.errorDescription ?? "")
        }
        // Nothing to give back.
        return .result()
    }
}

/// Why the message didn't show, the way Shortcuts wants to be told.
struct ShowMessageFailure: Error, CustomLocalizedStringResourceConvertible {
    /// The sentence, already in the user's language.
    let reason: String

    /// As it is.
    var localizedStringResource: LocalizedStringResource {
        // Nothing to translate any more.
        "\(reason)"
    }
}
