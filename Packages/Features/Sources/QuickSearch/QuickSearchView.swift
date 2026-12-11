// NotchUI provides the island's theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The quick search tab: a field, a line saying which engine Return uses, and the engines with
/// their keywords (HOME-09).
struct QuickSearchTabView: View {
    /// The shared state.
    @Bindable var model: QuickSearchModel
    /// The island's look.
    @Environment(\.islandTheme) private var theme
    /// Whether the field has the keyboard.
    @FocusState private var fieldFocused: Bool

    /// Field, status line, engines.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // The field.
            searchField
            // What Return does.
            statusLine
            // Every engine with its keyword.
            engineList
        }
        // Breathing room inside the tab.
        .padding(.horizontal, 12)
        // A little above and below.
        .padding(.vertical, 8)
        // Fill the tab from the top.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Ready to type as soon as the tab opens.
        .onAppear { fieldFocused = true }
    }

    /// The magnifier, the field and the engine's name.
    private var searchField: some View {
        // Side by side.
        HStack(spacing: 8) {
            // A magnifier.
            Image(systemName: "magnifyingglass")
                // Caption size.
                .font(theme.font(.caption))
                // Dimmed.
                .foregroundStyle(theme.secondary)
                // Decorative.
                .accessibilityHidden(true)
            // The query.
            TextField(text: $model.input) {
                // Placeholder.
                Text("Search, or start with a keyword like yt", bundle: .module)
            }
            // No bezel; the row draws its own background.
            .textFieldStyle(.plain)
            // Body size.
            .font(theme.font(.body))
            // White text.
            .foregroundStyle(theme.primary)
            // Takes the keyboard when the tab opens.
            .focused($fieldFocused)
            // Return searches.
            .onSubmit { model.submit() }
            // The engine that will be used.
            if let plan = model.plan {
                // Its name in a capsule.
                Text(verbatim: plan.engine.name)
                    // Caption size, a little heavier.
                    .font(theme.font(.caption).weight(.medium))
                    // White.
                    .foregroundStyle(theme.primary)
                    // Room inside the capsule.
                    .padding(.horizontal, 7)
                    // A little height.
                    .padding(.vertical, 2)
                    // Accent when a keyword chose it, faint otherwise.
                    .background(Capsule().fill(plan.usedKeyword ? theme.accent.opacity(0.5) : theme.subtle))
                    // One line.
                    .lineLimit(1)
            }
        }
        // Room inside the background.
        .padding(.horizontal, 10)
        // A comfortable height.
        .padding(.vertical, 7)
        // A faint rounded background.
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(theme.subtle))
    }

    /// One line saying what Return will do.
    private var statusLine: some View {
        // The sentence for the current plan.
        Text(statusText)
            // Small.
            .font(theme.font(.caption))
            // Dimmed.
            .foregroundStyle(theme.secondary)
            // One line.
            .lineLimit(1)
            // Cut at the end.
            .truncationMode(.tail)
    }

    /// The sentence for the status line.
    private var statusText: String {
        // Nothing typed yet.
        guard let plan = model.plan else {
            // The default engine's name, if any.
            let name = model.defaultEngine?.name ?? ""
            // A hint.
            return String(
                localized: "Return searches \(name). Type a keyword first for another engine.", bundle: .module)
        }
        // A keyword with nothing after it yet.
        guard !plan.query.isEmpty else {
            // Waiting for the query.
            return String(localized: "Type what to search \(plan.engine.name) for.", bundle: .module)
        }
        // The search Return will open.
        return String(localized: "Return searches \(plan.engine.name) for “\(plan.query)”.", bundle: .module)
    }

    /// Every engine and its keyword; clicking one starts the field with its keyword.
    private var engineList: some View {
        // Scrolls sideways when there are many.
        ScrollView(.horizontal) {
            // In a row.
            HStack(spacing: 6) {
                // One chip per engine.
                ForEach(model.engines) { engine in
                    // The chip.
                    Button {
                        // Start with its keyword.
                        model.choose(engine)
                        // Keep typing.
                        fieldFocused = true
                    } label: {
                        // Keyword and name.
                        HStack(spacing: 4) {
                            // The keyword, bold.
                            Text(verbatim: engine.keyword)
                                // Semibold caption.
                                .font(theme.font(.caption).weight(.semibold))
                                // White.
                                .foregroundStyle(theme.primary)
                            // The name.
                            Text(verbatim: engine.name)
                                // Caption.
                                .font(theme.font(.caption))
                                // Dimmed.
                                .foregroundStyle(theme.secondary)
                        }
                        // Room inside the capsule.
                        .padding(.horizontal, 8)
                        // A little height.
                        .padding(.vertical, 3)
                        // A faint capsule.
                        .background(Capsule().fill(theme.subtle))
                        // The whole capsule is clickable.
                        .contentShape(Capsule())
                    }
                    // No bezel.
                    .buttonStyle(.plain)
                    // Read as "Search YouTube".
                    .accessibilityLabel(Text("Search \(engine.name)", bundle: .module))
                }
            }
        }
        // No scroll bar over the island.
        .scrollIndicators(.never)
    }
}
