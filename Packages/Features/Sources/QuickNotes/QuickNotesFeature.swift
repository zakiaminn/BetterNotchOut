// NotchKit provides the Feature protocol, tabs and Home cards.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// Jot a thought on the notch and save it to Apple Notes (CAL-09).
///
/// The draft is kept in settings until it's saved, so it survives closing the island and
/// restarting. Saving runs a small AppleScript (built from the text, safely escaped) through
/// osascript, off the main thread; the first save shows macOS's Automation prompt for Notes.
/// Nothing runs until the user presses "Save to Notes".
@MainActor
final class QuickNotesFeature: Feature {
    /// Stable key; also names its on/off setting `feature.quicknotes.enabled`.
    static let id: FeatureID = "quicknotes"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Quick Notes", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Jot a thought on the notch and save it to Apple Notes.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "quicknotes"
    /// The Home card's ID.
    static let cardID = "quicknotes.draft"
    /// How long after the last keystroke the draft is written to settings.
    static let draftSaveDelay: Duration = .seconds(1)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Runs the Notes script.
    private let runner: any AppleScriptRunning
    /// What the tab and the card show; made on start, readable by tests.
    private(set) var model: QuickNotesModel?
    /// The ledger token of the pending draft write.
    private var pendingDraftWrite: ResourceLedger.Token?

    /// Uses osascript; nothing runs until the user saves.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real runner.
        self.init(context: context, runner: OSAScriptRunner())
    }

    /// Uses the given runner; tests pass one that only records the script.
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - runner: Runs the Notes script.
    init(context: FeatureContext, runner: any AppleScriptRunning) {
        // Keep the context.
        self.context = context
        // Keep the runner.
        self.runner = runner
    }

    /// Loads the draft and adds the tab and the card.
    func start() async throws {
        // The saved draft.
        let model = QuickNotesModel(settings: context.settings, runner: runner)
        // Keep it.
        self.model = model
        // Each keystroke moves the pending draft write.
        model.onDraftChange = { [weak self] in
            // Write the draft a moment after typing stops.
            self?.scheduleDraftWrite()
        }
        // Saving runs in a ledger task, cancelled on stop.
        let save: @MainActor () -> Void = { [weak self] in
            // Tracked, so stopping cancels the wait.
            self?.context.resources.task {
                // Run the script.
                await model.save()
            }
        }
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Quick Notes", bundle: .texts), systemImage: "note.text",
                order: 50, preferredHeight: 170
            ) {
                // The editor.
                QuickNotesTabView(model: model, save: save)
            })
        // The Home card, on Home by default once the feature is on.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Quick Notes", bundle: .texts), systemImage: "note.text",
                order: 50, showsByDefault: true, defaultSpan: .wide, minimumSpan: .wide,
                maximumSpan: HomeCardSpan(columns: 4, rows: 3)
            ) { span in
                // A small editor.
                QuickNotesCardView(model: model, span: span, save: save)
            })
    }

    /// Writes the draft and removes the tab, the card and any pending work.
    func stop() async {
        // Don't lose the last keystrokes.
        model?.persistDraft()
        // Everything start() acquired, newest first.
        context.resources.releaseAll()
        // The pending write went with them.
        pendingDraftWrite = nil
        // Stop calling back into this feature.
        model?.onDraftChange = nil
        // Built again on the next start.
        model = nil
    }

    /// Writes the draft to settings a moment after typing stops, so each keystroke doesn't redraw
    /// every view that reads settings.
    private func scheduleDraftWrite() {
        // Cancel the write waiting for the previous keystroke.
        if let pendingDraftWrite { context.resources.release(pendingDraftWrite) }
        // A one-shot wait, cancelled by the next keystroke or by stop.
        pendingDraftWrite = context.resources.task { [weak self] in
            // Wait, with leeway so macOS can batch the wakeup.
            try? await Task.sleep(for: Self.draftSaveDelay, tolerance: .milliseconds(250))
            // Another keystroke or stop came first.
            guard !Task.isCancelled else { return }
            // Write it.
            self?.model?.persistDraft()
            // Nothing pending any more.
            self?.pendingDraftWrite = nil
        }
    }
}
