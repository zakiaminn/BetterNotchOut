// AppKit provides the search field and its key presses.
import AppKit
// SwiftUI provides the view types.
import SwiftUI

/// What the search found: plain lines, the best first. A click leads to the setting on its page.
///
/// The lines never hold a setting's control. Nearly everything fits the first letter, and building a few hundred
/// working controls stopped the app for seconds and took hundreds of megabytes.
struct SettingsSearchResultsView: View {
    /// What to look for.
    let text: String
    /// The pages to search.
    let catalog: SettingsCatalog
    /// Knows which line is chosen.
    let navigation: SettingsNavigation

    /// The lines, or a note that there are none.
    var body: some View {
        // Run the search.
        let hits = catalog.search(text)
        // Either way.
        Group {
            // Nothing found: the standard search empty state.
            if hits.isEmpty {
                // "No results for …".
                ContentUnavailableView.search(text: text)
            } else {
                // One line each.
                SettingsHitList(text: text, hits: hits, navigation: navigation)
            }
        }
        // Toolbar title.
        .navigationTitle(Text("Search", bundle: .texts))
    }
}

/// The lines, which can be clicked, or chosen with the arrow keys and opened with Return.
///
/// A lazy stack and not a `List`: with a few hundred lines that change at every letter, a list takes four times as long.
struct SettingsHitList: View {
    /// Around the box, as in the form of a page.
    static let margin: CGFloat = 20
    /// The very top, with the margin above the first line.
    private static let top = "top"

    /// What was typed.
    let text: String
    /// What was found.
    let hits: [SettingsSearchHit]
    /// Which line is chosen, and where one leads.
    let navigation: SettingsNavigation

    /// Only the lines on screen are drawn.
    var body: some View {
        // The first line until the arrow keys say otherwise.
        let chosen = navigation.chosen(in: hits)?.id
        // Keeps the chosen line in view.
        ScrollViewReader { scroller in
            // More than fit.
            ScrollView {
                // One below the other.
                LazyVStack(spacing: 0) {
                    // By their position: another letter only changes the words in the lines that are there already.
                    ForEach(Array(hits.enumerated()), id: \.offset) { position, hit in
                        // What and where.
                        SettingsHitRow(hit: hit, isChosen: hit.id == chosen, isLast: position == hits.count - 1) {
                            // Leaves the search and lights the setting up.
                            navigation.go(to: hit.id)
                        }
                    }
                }
                // In one box, like the settings of a page.
                .background(Color.primary.opacity(0.04), in: .rect(cornerRadius: SettingsHitRow.cornerRadius))
                // As far from the edge as those.
                .padding(Self.margin)
                // Found by the scroller.
                .id(Self.top)
            }
            // Tab gets here from the search field, also without "Keyboard navigation" in System Settings.
            .focusable(interactions: .edit)
            // The chosen line shows where it is.
            .focusEffectDisabled()
            // Up and down, also while a key is held.
            .onKeyPress(keys: [.upArrow, .downArrow], phases: [.down, .repeat]) { press in
                // One line.
                move(by: press.key == .upArrow ? -1 : 1, with: scroller)
                // Not for anybody else.
                return .handled
            }
            // Opens the chosen line.
            .onKeyPress(.return) {
                // On its page.
                navigation.open(hits)
                // Not for anybody else.
                return .handled
            }
            // Ends the search, as in the field.
            .onKeyPress(.escape) {
                // Nothing typed.
                navigation.query = ""
                // Not for anybody else.
                return .handled
            }
            // The same three keys while the keyboard is still in the field.
            .background { SearchFieldKeys(move: { move(by: $0, with: scroller) }, open: { navigation.open(hits) }) }
            // Other results start at the best one again.
            .onChange(of: text) { scroller.scrollTo(Self.top, anchor: .top) }
        }
    }

    /// Chooses the next line, or the one before.
    /// - Parameters:
    ///   - step: One down, or minus one up.
    ///   - scroller: Brings it into view.
    private func move(by step: Int, with scroller: ScrollViewProxy) {
        // As far as there are any.
        navigation.moveChoice(by: step, in: hits)
        // Where it is.
        guard let position = hits.firstIndex(where: { $0.id == navigation.chosenHitID }) else { return }
        // On screen; the first one with the margin above it.
        if position == 0 { scroller.scrollTo(Self.top, anchor: .top) } else { scroller.scrollTo(position) }
        // VoiceOver stays in the field, so it's told.
        AccessibilityNotification.Announcement(hits[position].spoken).post()
    }
}

/// One line: the page's symbol, what the setting is called and where it is.
struct SettingsHitRow: View {
    /// How round the box is.
    static let cornerRadius: CGFloat = 10
    /// How high every line is.
    static let height: CGFloat = 44

    /// What was found.
    let hit: SettingsSearchHit
    /// Whether Return would open it.
    let isChosen: Bool
    /// Whether nothing comes below it.
    let isLast: Bool
    /// Goes there.
    let open: @MainActor () -> Void

    /// The line.
    var body: some View {
        // Side by side.
        HStack(spacing: 10) {
            // The page's symbol.
            Image(systemName: hit.systemImage)
                // Quiet.
                .foregroundStyle(.secondary)
                // The words line up.
                .frame(width: 22)
            // Two short lines.
            VStack(alignment: .leading, spacing: 1) {
                // What it's called.
                Text(verbatim: hit.title)
                // Where it is.
                Text(verbatim: hit.place)
                    // Small.
                    .font(.subheadline)
                    // Quiet.
                    .foregroundStyle(.secondary)
            }
            // Every line is as high as the others.
            .lineLimit(1)
            // Pushed apart.
            Spacer(minLength: 8)
            // It leads somewhere, as in System Settings.
            Image(systemName: "chevron.forward")
                // Quieter.
                .foregroundStyle(.tertiary)
        }
        // Inside the box.
        .padding(.horizontal, 10)
        // Every line the same.
        .frame(height: Self.height)
        // Between two lines, from where the words begin.
        .overlay(alignment: .bottom) { if !isLast { Divider().padding(.leading, 42).padding(.trailing, 10) } }
        // The one Return opens, in the color that a setting lights up in.
        .background(isChosen ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: Self.cornerRadius))
        // Also between the words.
        .contentShape(.rect)
        // One click.
        .onTapGesture(perform: open)
        // One thing for VoiceOver.
        .accessibilityElement(children: .ignore)
        // Without the symbols.
        .accessibilityLabel(Text(verbatim: hit.spoken))
        // Pressable, and maybe the chosen one.
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        // Pressed.
        .accessibilityAction(.default, open)
    }
}

extension SettingsSearchHit {
    /// Whether it leads to a page as a whole: the page itself, or the switch at its top that has the same name.
    var isPage: Bool {
        // Nothing above it, or only its own name again.
        path.isEmpty || path == [title]
    }

    /// Where it is, in words: "Behavior › Opening". A page says that it's one.
    var place: String {
        // The page, and the heading on it.
        isPage ? String(localized: "Page", bundle: .texts) : path.joined(separator: " › ")
    }

    /// What VoiceOver says: the title and the place, without the "›".
    var spoken: String {
        // With short pauses.
        ([title] + (isPage ? [place] : path)).joined(separator: ", ")
    }
}

/// Hears the arrow keys and Return while the keyboard is in the window's search field.
///
/// The field belongs to SwiftUI, which has nothing for the arrow keys there: ↓ would jump into the list of pages.
struct SearchFieldKeys: NSViewRepresentable {
    /// One down, or minus one up.
    let move: @MainActor (Int) -> Void
    /// Opens the chosen line.
    let open: @MainActor () -> Void

    /// Makes the view that listens.
    func makeNSView(context: Context) -> SearchFieldListener {
        // Draws nothing.
        SearchFieldListener()
    }

    /// Hands over what the keys do now.
    func updateNSView(_ view: SearchFieldListener, context: Context) {
        // With the results on screen.
        (view.move, view.open) = (move, open)
    }
}

/// An empty view that listens as long as it's in a window.
final class SearchFieldListener: NSView {
    /// One down, or minus one up.
    var move: @MainActor (Int) -> Void = { _ in }
    /// Opens the chosen line.
    var open: @MainActor () -> Void = {}
    /// The listener, for this app's own key presses only.
    private var monitor: Any?

    /// Starts listening, or stops when the results go away.
    override func viewDidMoveToWindow() {
        // As usual.
        super.viewDidMoveToWindow()
        // From another window, or for good.
        if let monitor { NSEvent.removeMonitor(monitor) }
        // Gone.
        monitor = nil
        // Not on screen.
        guard window != nil else { return }
        // Every key press in the app, before it gets anywhere.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Kept, or passed on.
            self?.take(event) == true ? nil : event
        }
    }

    /// Moves the choice or opens it, if the key was pressed in this window's search field.
    /// - Parameter event: The key press.
    /// - Returns: Whether the field should never hear of it.
    func take(_ event: NSEvent) -> Bool {
        // In this window, and in a text.
        guard event.window === window, let editor = window?.firstResponder as? NSTextView,
            // The search field's.
            editor.delegate is NSSearchField,
            // Not while somebody picks a character from an input method's list.
            !editor.hasMarkedText(),
            // The key alone; with ⇧ or ⌘ it selects and moves in the text.
            event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift])
        else { return false }
        // Which key.
        switch event.specialKey {
        // The next line.
        case .downArrow: move(1)
        // The one before.
        case .upArrow: move(-1)
        // Return, also the one beside the digits.
        case .carriageReturn, .enter: open()
        // For the field.
        default: return false
        }
        // Done.
        return true
    }
}
