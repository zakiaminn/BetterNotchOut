// NotchKit provides the Feature protocol and tabs.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// A tab that lists the user's Apple Shortcuts, with a search field, and runs one on click
/// (HOME-04). Off by default.
///
/// Nothing runs until the tab first shows: then `shortcuts list` runs once and the list is kept
/// until the user refreshes or changes the folder. Runs go through the same `shortcuts` command.
@MainActor
final class ShortcutsFeature: Feature {
    /// Stable key; also names its on/off setting `feature.shortcuts.enabled`.
    static let id: FeatureID = "shortcuts"
    /// Its place in Settings.
    static let group: FeatureGroup = .files
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Shortcuts", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A tab that searches and runs your Apple Shortcuts.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "shortcuts"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Lists and runs the shortcuts.
    private let runner: any ShortcutsRunning
    /// The cached list, made on start.
    private(set) var library: ShortcutsLibrary?
    /// The run feedback, made on start.
    private(set) var runs: ShortcutRuns?

    /// Stores the context and uses the system's `shortcuts` command.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The shared runner.
        self.init(context: context, runner: SystemShortcutsRunner.shared)
    }

    /// Stores the context and a runner; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - runner: Lists and runs the shortcuts (a fake in tests).
    init(context: FeatureContext, runner: any ShortcutsRunning) {
        // Keep the context.
        self.context = context
        // Keep the runner.
        self.runner = runner
    }

    /// Adds the tab; the list loads when it first shows.
    func start() async throws {
        // Background work goes through the ledger, so stop() cancels it.
        let startTask: TaskStarter = { [resources = context.resources] operation in
            // Owned by the ledger.
            resources.task(operation)
        }
        // A fresh, empty list.
        let library = ShortcutsLibrary(runner: runner, startTask: startTask)
        // Keep it.
        self.library = library
        // Fresh run feedback.
        let runs = ShortcutRuns(runner: runner, startTask: startTask, logger: context.logger)
        // Keep it.
        self.runs = runs
        // A new folder means a new list next time the tab shows.
        context.onSettingChange(ShortcutsSettings.folder) { [weak library] _ in
            // Forget the old list.
            library?.reset()
        }
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Shortcuts", bundle: .texts),
                systemImage: "square.2.layers.3d", order: 60, preferredHeight: 200
            ) { [settings = context.settings] in
                // The list, search and run buttons.
                ShortcutsTabView(library: library, runs: runs, folder: settings[ShortcutsSettings.folder])
            })
    }

    /// Removes the tab and stops any list or run still going.
    func stop() async {
        // The tab, the settings watch and every task.
        context.resources.releaseAll()
        // Forget the list.
        library?.reset()
        // And the runs.
        runs?.reset()
        // Made again on the next start.
        library = nil
        // The same for the runs.
        runs = nil
    }
}
