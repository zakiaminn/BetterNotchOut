// AppKit provides the pasteboard.
import AppKit
// NotchKit provides the Feature protocol and messages.
import NotchKit
// SwiftUI provides the settings rows.
import SwiftUI

/// Lets links and Shortcuts show a message on the island (NOTI-08). The feature's own switch is the
/// permission: while it's off, links and Shortcuts can't do anything (APP-10).
@MainActor
final class IslandMessagesFeature: Feature {
    /// Stable key; also names its settings (`islandMessages.*`).
    static let id: FeatureID = "islandMessages"
    /// Its place in Settings.
    static let group: FeatureGroup = .code
    /// The name in Settings.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Links and Shortcuts", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Lets links and Shortcuts show a message on the island.", bundle: .texts)
    }

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Where messages arrive.
    private let center: IslandMessageCenter

    /// Creates the feature on the app's own center.
    /// - Parameter context: The feature's services.
    convenience init(context: FeatureContext) {
        // The one links and Shortcuts reach.
        self.init(context: context, center: .shared)
    }

    /// Creates the feature.
    /// - Parameters:
    ///   - context: The feature's services.
    ///   - center: Where messages arrive.
    init(context: FeatureContext, center: IslandMessageCenter) {
        // Kept.
        self.context = context
        // Kept.
        self.center = center
    }

    /// Lets messages through.
    func start() async throws {
        // Until the feature stops.
        context.resources.own(
            center.allow { [weak self] message, source in
                // A popup; a newer one waits its turn.
                self?.context.showPopup(message.popup(from: source))
                // Noted, without what.
                self?.context.logger.info("message shown")
            })
        // Noted.
        context.logger.info("links and shortcuts started")
    }

    /// Lets nothing through any more.
    func stop() async {
        // The center refuses again.
        context.resources.releaseAll()
        // Noted.
        context.logger.info("links and shortcuts stopped")
    }

    /// The page: the switch, an example link, and what links can't do.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // The heading.
        let using = String(localized: "How to use it", bundle: .texts)
        // The rows' names.
        let link = String(localized: "Link", bundle: .texts)
        // Shortcuts.
        let shortcuts = String(localized: "Shortcuts", bundle: .texts)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id), title: displayName, systemImage: "link",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The link.
                SettingsRow(id: "link", title: link, section: using, keywords: ["url", "scheme", "link", "message"]) {
                    // An example to copy.
                    ExampleLinkRow(title: link)
                },
                // The action.
                SettingsRow(
                    id: "shortcuts", title: shortcuts, section: using, keywords: ["shortcuts", "action", "automation"]
                ) {
                    // Where to find it.
                    LabeledContent(shortcuts) {
                        // In the Shortcuts app.
                        Text("Add the action “Show Message on the Island”.", bundle: .texts)
                    }
                },
            ])
    }
}

/// A link to copy and change.
struct ExampleLinkRow: View {
    /// The link: every part it can have.
    static let example = "betternotchout://show?title=Hello&message=From%20a%20link&symbol=hand.wave&seconds=4"

    /// The row's name.
    let title: String
    /// Whether it was copied.
    @State private var didCopy = false

    /// The link, a button, and the rules.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 4) {
            // Name and button.
            LabeledContent(title) {
                // Copies it.
                Button {
                    // Emptied.
                    NSPasteboard.general.clearContents()
                    // The link.
                    NSPasteboard.general.setString(Self.example, forType: .string)
                    // Said.
                    didCopy = true
                } label: {
                    // Before and after.
                    didCopy ? Text("Copied", bundle: .texts) : Text("Copy example", bundle: .texts)
                }
            }
            // The link itself.
            Text(verbatim: Self.example).font(.caption.monospaced()).textSelection(.enabled)
            // What it can and can't do.
            Text(
                "Titles can have 120 characters and messages 500, for 1 to 10 seconds. A message only shows words and says where it came from. It can't run anything or open files.",
                bundle: .texts
            )
            // Small and dim.
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
