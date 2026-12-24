// SwiftUI provides the views.
import SwiftUI

/// What changed in this version, from the changelog the app comes with (APP-03).
struct WhatsNewView: View {
    /// This version's part; nil if the changelog says nothing about it.
    let notes: ReleaseNotes?
    /// Closes the window.
    let close: @MainActor () -> Void

    /// A heading, the points and a row of buttons.
    var body: some View {
        // The buttons stay at the bottom.
        VStack(spacing: 0) {
            // Which version.
            WelcomeHeading(
                title: Text("What’s New in BetterNotchOut \(notes?.version ?? AppVersion.short)", bundle: .module),
                detail: Text(verbatim: notes?.introduction ?? ""))
            // The points.
            ScrollView {
                // From the left.
                VStack(alignment: .leading, spacing: 12) {
                    // Nothing's written down for this version.
                    if notes == nil { Text("There's nothing written down for this version.", bundle: .module) }
                    // Each point.
                    ForEach(notes?.points ?? [], id: \.self) { point in
                        // A dot in line with the first line.
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            // The dot.
                            Text(verbatim: "•").foregroundStyle(.secondary).accessibilityHidden(true)
                            // The text with its links and bold words.
                            Text(Self.styled(point)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                // Copy a part.
                .textSelection(.enabled)
                // The whole width.
                .frame(maxWidth: .infinity, alignment: .leading)
                // Off the edges.
                .padding(.horizontal, 44).padding(.vertical, 12)
            }
            // The changelog is written in English and read from the left.
            .environment(\.layoutDirection, .leftToRight)
            // Between the text and the buttons.
            Divider()
            // More, and done.
            HStack {
                // Every version there was.
                if let url = URL(string: "https://github.com/zakiaminn/BetterNotchOut/releases") {
                    // In the browser.
                    Link(destination: url) { Text("All Versions on GitHub", bundle: .module) }
                }
                // Between them.
                Spacer()
                // Closes the window.
                Button(action: close) { Text("Done", bundle: .module) }
                    // Return does it.
                    .keyboardShortcut(.defaultAction)
                    // Easy to hit.
                    .controlSize(.large)
            }
            // As in the tour.
            .padding(.horizontal, 20).padding(.vertical, 14)
        }
        // The window's size.
        .frame(width: WelcomeLayout.size.width, height: WelcomeLayout.size.height)
        // Up to the window's top edge, behind its close button.
        .ignoresSafeArea()
    }

    /// A point with its Markdown, or as it is when that can't be read.
    /// - Parameter point: The Markdown.
    static func styled(_ point: String) -> AttributedString {
        // Links, bold and code; never whole paragraphs.
        (try? AttributedString(
            markdown: point,
            options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            // Plain.
            ?? AttributedString(point)
    }
}
