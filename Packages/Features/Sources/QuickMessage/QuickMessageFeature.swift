// NotchKit provides the Feature protocol, tabs and permissions.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// Send an iMessage or SMS from the notch (HOME-11).
///
/// The recipient is a typed number or address, or a name looked up in Contacts (which needs
/// Contacts access; the tab offers an "Allow" button, nothing asks at start). Sending runs a small
/// AppleScript for Messages (built from the text, safely escaped) through osascript, off the main
/// thread, and only after the user confirms in the tab. Recipients and messages are never saved.
@MainActor
final class QuickMessageFeature: Feature {
    /// Stable key; also names its on/off setting `feature.quickmessage.enabled`.
    static let id: FeatureID = "quickmessage"
    /// Its place in Settings.
    static let group: FeatureGroup = .notifications
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Quick Message", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Send an iMessage or text message from the notch.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "quickmessage"
    /// How long after the last keystroke in the "To" field a name is looked up.
    static let lookupDelay: Duration = .milliseconds(350)

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Finds contacts by name.
    private let finder: any ContactFinding
    /// Runs the Messages script.
    private let runner: any AppleScriptRunning
    /// What the tab shows; made on start, readable by tests.
    private(set) var model: QuickMessageModel?
    /// The ledger token of the pending name lookup.
    private var pendingLookup: ResourceLedger.Token?

    /// Uses the real address book and osascript; neither is touched until the user types a name or
    /// confirms a send.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real services.
        self.init(context: context, finder: SystemContactFinder(), runner: OSAScriptRunner())
    }

    /// Uses the given services; tests pass a fake address book and a runner that only records.
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - finder: Finds contacts by name.
    ///   - runner: Runs the Messages script.
    init(context: FeatureContext, finder: any ContactFinding, runner: any AppleScriptRunning) {
        // Keep the context.
        self.context = context
        // Keep the finder.
        self.finder = finder
        // Keep the runner.
        self.runner = runner
    }

    /// Registers Contacts with the permissions center and adds the tab; asks for nothing.
    func start() async throws {
        // List Contacts on the Permissions page; registering never prompts.
        context.permissions.register(.contacts)
        // The shared state, starting on the chosen service.
        let model = QuickMessageModel(
            service: context.settings[QuickMessageSettings.service], permissions: context.permissions,
            finder: finder, runner: runner)
        // Keep it.
        self.model = model
        // Typing in "To" moves the pending lookup.
        model.onRecipientChange = { [weak self] in
            // Look the name up a moment after typing stops.
            self?.scheduleLookup()
        }
        // Button work runs in ledger tasks, cancelled on stop.
        let run: @MainActor (@escaping @MainActor () async -> Void) -> Void = { [weak self] operation in
            // Tracked, so stopping cancels it.
            self?.context.resources.task(operation)
        }
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Message", bundle: .texts), systemImage: "message",
                order: 55, preferredHeight: 200
            ) {
                // The composer.
                QuickMessageTabView(model: model, run: run)
            })
    }

    /// Removes the tab and any pending lookup; forgets the recipient and the text.
    func stop() async {
        // Everything start() acquired, newest first.
        context.resources.releaseAll()
        // The pending lookup went with them.
        pendingLookup = nil
        // Stop calling back into this feature.
        model?.onRecipientChange = nil
        // Built again on the next start; nothing typed is kept.
        model = nil
    }

    /// Looks the typed name up a moment after typing stops, replacing any lookup waiting.
    private func scheduleLookup() {
        // Cancel the lookup waiting for the previous keystroke.
        if let pendingLookup { context.resources.release(pendingLookup) }
        // Only names are looked up.
        guard case .name = model?.parsedRecipient else {
            // Nothing pending.
            pendingLookup = nil
            // Done.
            return
        }
        // A one-shot wait, cancelled by the next keystroke or by stop.
        pendingLookup = context.resources.task { [weak self] in
            // Wait, with leeway so macOS can batch the wakeup.
            try? await Task.sleep(for: Self.lookupDelay, tolerance: .milliseconds(100))
            // Another keystroke or stop came first.
            guard !Task.isCancelled else { return }
            // Nothing pending any more.
            self?.pendingLookup = nil
            // Search.
            await self?.model?.lookUp()
        }
    }
}
