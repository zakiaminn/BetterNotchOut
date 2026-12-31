// EventKit provides the change notification.
import EventKit
// NotchKit provides the Feature protocol, tabs, cards, permissions and secrets.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// Due and overdue tasks from Apple Reminders or Todoist, with quick-add, complete and a choice
/// of list or project (CAL-07).
///
/// Starts without Reminders access: the tab offers an "Allow access" button that shows macOS's own
/// prompt. Loads only while the tab or card is on screen, and reloads when EventKit reports a
/// change. Todoist is only contacted when the user picked it and saved a personal API token,
/// which lives in the Keychain.
@MainActor
final class RemindersFeature: Feature {
    /// Stable key; also names its on/off setting `feature.reminders.enabled`.
    static let id: FeatureID = "reminders"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Reminders", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "Due reminders from Apple Reminders or Todoist, with quick add and complete.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "reminders"
    /// The Home card's ID.
    static let cardID = "reminders.due"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// The reminders database.
    private let store: any ReminderStoring
    /// Sends Todoist requests.
    private let fetcher: any HTTPFetching
    /// Where the Todoist token is kept.
    private let secrets: any SecretStore
    /// What the tab and card show; made on start.
    private var model: RemindersModel?

    /// Uses the real database, network and Keychain; nothing is opened until it's needed.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real services.
        self.init(
            context: context, store: EventKitReminderStore(), fetcher: URLSessionFetcher(),
            secrets: KeychainStore())
    }

    /// Uses the given services; tests pass fakes.
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - store: The reminders database.
    ///   - fetcher: Sends Todoist requests.
    ///   - secrets: Where the Todoist token is kept.
    init(context: FeatureContext, store: any ReminderStoring, fetcher: any HTTPFetching, secrets: any SecretStore) {
        // Keep the context.
        self.context = context
        // Keep the database.
        self.store = store
        // Keep the fetcher.
        self.fetcher = fetcher
        // Keep the secrets.
        self.secrets = secrets
    }

    /// Adds the tab and card and starts listening for changes; loads nothing yet.
    func start() async throws {
        // List Reminders on the Permissions page; registering never prompts.
        context.permissions.register(.reminders)
        // The shared state.
        let model = RemindersModel(
            settings: context.settings, permissions: context.permissions, store: store,
            client: TodoistClient(fetcher: fetcher), secrets: secrets)
        // Keep it.
        self.model = model
        // Button and notification work runs in ledger tasks, cancelled on stop.
        model.run = { [weak self] operation in
            // Tracked, so stopping cancels it.
            self?.context.resources.task(operation)
        }
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Reminders", bundle: .texts),
                systemImage: "checklist.checked",
                order: 45, preferredHeight: 200
            ) {
                // The full list.
                RemindersTabView(model: model)
            })
        // The Home card, on Home by default once the feature is on.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Reminders", bundle: .texts),
                systemImage: "checklist.checked", order: 45, showsByDefault: true, defaultSpan: .large,
                minimumSpan: .small, maximumSpan: HomeCardSpan(columns: 4, rows: 4)
            ) { span in
                // The tasks that fit.
                RemindersCardView(model: model, span: span)
            })
        // EventKit posts this when any app changes reminders; no polling.
        context.resources.observe(.EKEventStoreChanged) { [weak self] in
            // Reload if visible.
            self?.model?.storeChanged()
        }
        // Access granted or taken away in System Settings.
        context.resources.own(
            context.permissions.onChange { [weak self] in
                // Reopen the database and reload if visible.
                self?.model?.permissionsChanged()
            })
        // Switching between Apple Reminders and Todoist.
        context.onSettingChange(RemindersSettings.source) { [weak self] _ in
            // Load from the new source.
            self?.model?.sourceChanged()
        }
        // The lock screen and the desktop widgets can show what's due. A widget counts as a view: tasks
        // are loaded when the first one appears.
        context.offerGlance(
            \.reminders,
            GlanceSource(
                read: { [weak model] in
                    // As they were loaded.
                    model?.tasks.map { ReminderGlance(id: $0.id, title: $0.title, due: $0.due, hasTime: $0.hasTime) }
                },
                onVisibility: { [weak model] isVisible in
                    // Shown or not.
                    if isVisible { model?.viewAppeared() } else { model?.viewDisappeared() }
                }))
    }

    /// Removes the tab, the card, the observers and any running load.
    func stop() async {
        // Everything start() acquired, newest first.
        context.resources.releaseAll()
        // Built again on the next start.
        model = nil
        // Close the database so it holds nothing while off.
        await store.reset()
    }
}
