// SwiftUI provides the environment and the button.
import SwiftUI

extension EnvironmentValues {
    /// Opens Settings at a place: "island", or "island#openOnHover" for a row. The island and the menu bar set it for
    /// everything they show; nil where a view is only drawn.
    @Entry public var openSettingsPlace: (@MainActor (_ place: String?) -> Void)?
}

extension Feature {
    /// Where one of its settings is, for `opensSettings(at:)` and links.
    /// - Parameter rowID: The row's ID on the feature's own page.
    public static func settingsPlace(_ rowID: String) -> String {
        // The page and the row.
        "\(FeatureSettingsContext.pageID(for: id))#\(rowID)"
    }

    /// The way to its page in words, for sentences that can't be clicked: "Calendar & Time → World Clock".
    public static var settingsPath: String {
        // As in the sidebar, and as on the group's page.
        "\(group.title) → \(displayName)"
    }
}

extension View {
    /// Makes a hint lead to the setting it talks about, so nobody has to look for the page.
    /// - Parameter place: Where the setting is; nil while the hint is about something else.
    public func opensSettings(at place: String?) -> some View {
        // A button around it.
        modifier(SettingsHint(place: place))
    }
}

/// A hint that opens Settings when it's clicked.
struct SettingsHint: ViewModifier {
    /// Where it leads.
    let place: String?
    /// Opens it; missing where the hint is only drawn.
    @Environment(\.openSettingsPlace) private var open
    /// Whether the pointer is on it.
    @State private var isHovered = false

    /// The hint, as it was, or as a button.
    func body(content: Content) -> some View {
        // Somewhere to go, and somebody who goes there.
        if let place, let open {
            // All of it can be clicked.
            Button {
                // There.
                open(place)
            } label: {
                // Its words are underlined like a link's.
                content.underline(isHovered)
                    // The gaps too.
                    .contentShape(.rect)
            }
            // Looks like the hint, not like a button.
            .buttonStyle(.plain)
            // Under the pointer.
            .onHover { isHovered = $0 }
            // What a click does.
            .help(Text("Open Settings", bundle: .texts))
        } else {
            // Only words.
            content
        }
    }
}
