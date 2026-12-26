// AppKit opens System Settings.
import AppKit
// NotchUI provides the island's look and work that only runs while it's seen.
import NotchUI
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the views.
import SwiftUI
// SystemBridge provides the presets.
import SystemBridge

/// The page in System Settings where a display's preset is chosen.
@MainActor
enum DisplaySettings {
    /// Its address.
    static let page = URL(string: "x-apple.systempreferences:com.apple.Displays-Settings.extension")

    /// Opens it.
    static func open() {
        // The address is fixed, so it's always there.
        guard let page else { return }
        // In System Settings.
        NSWorkspace.shared.open(page)
    }
}

/// The popup for a display whose preset ends at plain white: what's in the way, what to choose, and where.
struct PresetCard: View {
    /// The card's size.
    static let size = CGSize(width: 440, height: 80)
    /// The strong line, also what VoiceOver says when the popup comes.
    static var title: String {
        // Localized from this feature's own catalog.
        String(localized: "Extra Brightness needs another preset", bundle: .texts)
    }

    /// The preset the display is in.
    let current: DisplayPreset
    /// The one to choose.
    let brighter: DisplayPreset
    /// Opens System Settings.
    let open: @MainActor () -> Void
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The words and a button.
    var body: some View {
        // Side by side.
        HStack(spacing: 12) {
            // The words.
            VStack(alignment: .leading, spacing: 2) {
                // Strong.
                Text(verbatim: Self.title).font(theme.font(.body)).foregroundStyle(theme.primary).lineLimit(1)
                // Quiet.
                Text(verbatim: Self.detail(current: current, brighter: brighter))
                    // Small.
                    .font(theme.font(.caption)).foregroundStyle(theme.secondary).lineLimit(3)
                    // All the lines.
                    .fixedSize(horizontal: false, vertical: true)
            }
            // Between them.
            Spacer(minLength: 0)
            // To System Settings.
            Button(action: open) { Text("Display Settings", bundle: .texts) }
                // Like the others on the island.
                .buttonStyle(IslandPillButtonStyle(isProminent: true))
                // Its words are never cut.
                .fixedSize()
        }
        // Off the edges.
        .padding(.horizontal, 18).padding(.bottom, 6)
        // In the middle of the card.
        .frame(maxHeight: .infinity)
    }

    /// What's in the way and what to choose.
    /// - Parameters:
    ///   - current: The preset the display is in.
    ///   - brighter: The one to choose.
    static func detail(current: DisplayPreset, brighter: DisplayPreset) -> String {
        // The names as System Settings has them.
        String(
            localized:
                "“\(current.name)” ends at \(Int(current.peakNits)) nits. Choose “\(brighter.name)” instead.",
            bundle: .texts)
    }
}

/// Knows whether the window around a view can be seen, or is closed, hidden or under other windows.
@MainActor
final class WindowSight {
    /// A view in that window.
    fileprivate(set) weak var view: NSView?

    /// Whether any of it can be seen.
    var isSeen: Bool {
        // macOS keeps track of that; without a window there's nothing to see.
        view?.window?.occlusionState.contains(.visible) == true
    }
}

/// An empty view that leads to its window.
struct WindowSightView: NSViewRepresentable {
    /// Who wants to know.
    let sight: WindowSight

    /// Makes the view.
    func makeNSView(context: Context) -> NSView {
        // Empty.
        let view = NSView()
        // Its window comes later, so it's asked for each time.
        sight.view = view
        // In the page.
        return view
    }

    /// Nothing about it changes.
    func updateNSView(_ view: NSView, context: Context) {}
}

/// What the settings page knows about the displays.
@MainActor
@Observable
final class BrightnessLimitWatch {
    /// The time between two looks. A look takes about 35 ms of processor time.
    static let interval = Duration.seconds(3)

    /// What's in the way; nil for nothing, or before the first look.
    private(set) var limit: BrightnessLimit?
    /// Whether anything is known yet.
    @ObservationIgnored private var hasLooked = false
    /// Looks at the displays.
    @ObservationIgnored private let survey: ScreenSurvey

    /// Creates the watch; nothing is read yet.
    /// - Parameter survey: Looks at the displays.
    init(survey: ScreenSurvey) {
        // Kept.
        self.survey = survey
    }

    /// Looks at the displays, with their presets.
    ///
    /// Waiting for a screen's ceiling to change isn't enough here: after another preset was chosen, AppKit goes on
    /// telling the old one's until something bright is on the screen.
    /// - Parameter isSeen: Whether somebody can read the page. If not, only the first look is taken.
    func look(isSeen: Bool) async {
        // Nobody is looking.
        guard isSeen || !hasLooked else { return }
        // Once is enough for a page out of sight.
        hasLooked = true
        // The presets as they are now.
        let found = await survey.look(fresh: true).limit
        // The page is only drawn again when it says something else.
        if found != limit { limit = found }
    }
}

/// Says on the feature's page whether the display can go brighter, and what to do when its preset is in the way.
struct BrightnessLimitRow: View {
    /// How the feature is doing; nil while it's off.
    let model: ExtraBrightnessModel?
    /// What's known about the displays.
    @State private var watch: BrightnessLimitWatch
    /// Whether the page can be seen.
    @State private var sight = WindowSight()

    /// Creates the row.
    /// - Parameters:
    ///   - survey: Looks at the displays.
    ///   - model: How the feature is doing.
    init(survey: ScreenSurvey, model: ExtraBrightnessModel?) {
        // Kept.
        self.model = model
        // Its own, for as long as the page is open.
        _watch = State(initialValue: BrightnessLimitWatch(survey: survey))
    }

    /// The words, kept up to date while they're seen.
    var body: some View {
        // What it means.
        BrightnessLimitNote(limit: watch.limit, wasRefused: model?.wasRefused == true)
            // Leads to the window.
            .background(WindowSightView(sight: sight))
            // The user may be choosing another preset right now.
            .whileVisible(every: BrightnessLimitWatch.interval) { await watch.look(isSeen: sight.isSeen) }
    }
}

/// The words of that row.
struct BrightnessLimitNote: View {
    /// What's in the way; nil for nothing, or while it isn't known.
    let limit: BrightnessLimit?
    /// Whether macOS gave nothing the last time.
    let wasRefused: Bool

    /// A sentence, with a button when there's something to do.
    var body: some View {
        // Below each other.
        VStack(alignment: .leading, spacing: 8) {
            // The symbol and the words.
            Label {
                // What it means.
                Text(verbatim: Self.text(for: limit, wasRefused: wasRefused))
                    // All of it.
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                // Fine, or not.
                Image(systemName: limit == nil && !wasRefused ? "checkmark.circle" : "exclamationmark.triangle")
            }
            // Quieter than a setting.
            .foregroundStyle(.secondary)
            // Something to do.
            if case .preset = limit {
                // Where it's done.
                Button(String(localized: "Open Display Settings", bundle: .texts)) { DisplaySettings.open() }
            }
        }
    }

    /// What it means for the user.
    /// - Parameters:
    ///   - limit: What's in the way.
    ///   - wasRefused: Whether macOS gave nothing the last time.
    static func text(for limit: BrightnessLimit?, wasRefused: Bool) -> String {
        // Each reason.
        switch limit {
        // The user can change it.
        case .preset(let current, let brighter):
            String(
                localized:
                    "Your display is set to “\(current.name)”. That preset ends at \(Int(current.peakNits)) nits, so nothing is left above full brightness. Choose “\(brighter.name)” in System Settings → Displays → Preset to use Extra Brightness.",
                bundle: .texts)
        // Nothing to be done.
        case .noDisplay:
            String(
                localized: "None of your displays can go brighter than macOS lets you. It takes an XDR or HDR display.",
                bundle: .texts)
        // macOS keeps the reason to itself.
        case .macOS,
            nil where wasRefused:
            String(
                localized:
                    "The last time, macOS allowed no extra brightness, so it went off again. That happens when a display is already at its limit, or while macOS holds it back because it's warm.",
                bundle: .texts)
        // Fine, as far as can be told.
        default:
            String(
                localized:
                    "macOS says your display has room for extra brightness. If none is left, Extra Brightness goes off and tells you.",
                bundle: .texts)
        }
    }
}
