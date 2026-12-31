// CoreGraphics provides CGEventType.
import CoreGraphics
// NotchKit provides the Feature protocol, the event tap and the focus session.
import NotchKit
// SwiftUI provides the tab's view.
import SwiftUI

/// Activity's settings (TIME-10). Keys start with `activity.`.
enum ActivitySettings {
    /// The Move goal, in meters of pointer travel.
    static let moveGoal = SettingKey<Double>("activity.moveGoal", default: 100)
    /// The Type goal, in keys.
    static let typeGoal = SettingKey<Int>("activity.typeGoal", default: 5_000)
    /// The Focus goal, in minutes.
    static let focusGoal = SettingKey<Int>("activity.focusGoal", default: 120)
    /// Show the floating orb.
    static let orb = SettingKey<Bool>("activity.orb", default: false)
    /// Show the rings beside the notch.
    static let notchRings = SettingKey<Bool>("activity.notchRings", default: false)
}

/// Move, Type and Focus rings from keys, clicks and pointer travel, with an energy estimate and
/// a level (TIME-10). It counts how many, never what: no characters, no positions, no apps.
@MainActor
final class ActivityFeature: Feature {
    /// Stable key; also names its settings (`activity.*`) and its tab.
    static let id: FeatureID = "activity"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Counting keys needs Input Monitoring.
    static var requiredPermissions: Set<Permission> {
        // The listen-only tap needs it for keys.
        [.inputMonitoring]
    }
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Activity", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Move, Type and Focus rings from how much you type and click. Counts only.", bundle: .texts)
    }
    /// The events counted: key presses, clicks and pointer movement.
    static let events = TapEventMask([
        .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .mouseMoved, .leftMouseDragged,
        .rightMouseDragged, .otherMouseDragged,
    ])
    /// Seconds between saves.
    static let saveInterval: TimeInterval = 300

    /// The running instance, so its Settings page can clear the history it holds.
    private(set) static weak var running: ActivityFeature?

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Where the history is stored.
    private let file: FeatureDataFile<ActivityHistory>
    /// The focus signal to follow.
    private let focusSession: FocusSession
    /// The event tap to listen to.
    private let tapCenter: EventTapCenter
    /// The model, while running.
    private(set) var model: ActivityModel?
    /// The orb, while shown.
    private var orb: ActivityOrb?
    /// The ledger token that closes the orb.
    private var orbToken: ResourceLedger.Token?
    /// The ledger token for the once-a-minute refresh that keeps the notch rings current.
    private var ringsRefreshToken: ResourceLedger.Token?
    /// The ID of the rings beside the notch.
    static let ringsActivityID = "activity.rings"
    /// Below the clock: the rings give way to anything else.
    static let ringsPriority = ActivityPriority(rawValue: 50)

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real file, focus signal and tap.
        self.init(
            context: context, file: FeatureDataFile(feature: Self.id, name: "history.json"), focusSession: .shared,
            tapCenter: .shared)
    }

    /// Creates the feature with its storage, focus signal and tap (tests pass their own).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - file: Where the history is stored.
    ///   - focusSession: The focus signal to follow.
    ///   - tapCenter: The event tap to listen to.
    init(
        context: FeatureContext, file: FeatureDataFile<ActivityHistory>, focusSession: FocusSession,
        tapCenter: EventTapCenter
    ) {
        // Keep the context.
        self.context = context
        // The file.
        self.file = file
        // The focus signal.
        self.focusSession = focusSession
        // The tap.
        self.tapCenter = tapCenter
    }

    /// Loads the history, adds the tab and starts counting.
    func start() async throws {
        // The saved history (a missing or damaged file starts over).
        let model = ActivityModel(
            history: file.load() ?? ActivityHistory(), millimetersPerPoint: ActivityModel.screenMillimetersPerPoint())
        // Keep it.
        self.model = model
        // The goals.
        applyGoals()
        // Goal changes apply at once.
        context.onSettingChange(ActivitySettings.moveGoal) { [weak self] _ in self?.applyGoals() }
        // The Type goal.
        context.onSettingChange(ActivitySettings.typeGoal) { [weak self] _ in self?.applyGoals() }
        // The Focus goal.
        context.onSettingChange(ActivitySettings.focusGoal) { [weak self] _ in self?.applyGoals() }
        // The orb follows its setting.
        context.onSettingChange(ActivitySettings.orb) { [weak self] _ in self?.updateOrb() }
        // So do the rings beside the notch.
        context.onSettingChange(ActivitySettings.notchRings) { [weak self] _ in self?.updateNotchRings() }
        // The tab.
        context.addTab(
            IslandTab(
                id: "activity", title: String(localized: "Activity", bundle: .texts), systemImage: "flame.fill",
                preferredHeight: 130
            ) { ActivityTabView(model: model) })
        // Count events on the tap's thread; nothing hops to the main actor per event.
        let counter = model.counter
        // Listen only.
        context.listen(to: Self.events, center: tapCenter) { event in
            // Count it.
            counter.count(event)
            // Never change the event.
            return .pass
        }
        // Follow focus sessions for the Focus ring.
        context.resources.own(focusSession.onChange { [weak model] focusing in model?.focusChanged(focusing) })
        // A session may already be running.
        if focusSession.isFocusing { model.focusChanged(true) }
        // Save every few minutes, with leeway so macOS can batch the wakeup.
        context.resources.repeating(every: Self.saveInterval, leeway: 0.2) { [weak self] in self?.save() }
        // The orb, if wanted.
        updateOrb()
        // The rings beside the notch, if wanted.
        updateNotchRings()
        // Reachable from the Settings page.
        Self.running = self
        // Note the start.
        context.logger.info("activity feature started")
    }

    /// Saves and releases everything.
    func stop() async {
        // Record and save what's pending.
        save()
        // Tap, tab, timer, observers and orb.
        context.resources.releaseAll()
        // Forget the orb.
        orb = nil
        // And the rings' refresh.
        ringsRefreshToken = nil
        // Its token.
        orbToken = nil
        // And the model.
        model = nil
        // No longer reachable.
        if Self.running === self { Self.running = nil }
        // Note the stop.
        context.logger.info("activity feature stopped")
    }

    /// Forgets all activity, on disk too.
    func clearHistory() {
        // Empty the model.
        model?.reset()
        // Delete the file.
        file.remove()
    }

    /// Records what's pending and writes the history.
    func save() {
        // Nothing running: nothing to save.
        guard let model else { return }
        // Pull in the latest counts.
        model.refresh()
        // Nothing new: leave the file alone.
        guard model.hasUnsavedChanges else { return }
        // Write it; a failure is logged and retried next time.
        do {
            // Atomic write.
            try file.save(model.history)
            // Saved.
            model.markSaved()
        } catch {
            // Say why.
            context.logger.error("activity save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Reads the goals into the model.
    private func applyGoals() {
        // The settings store.
        let settings = context.settings
        // All three goals.
        model?.goals = ActivityGoals(
            meters: max(0, settings[ActivitySettings.moveGoal]),
            keystrokes: max(0, settings[ActivitySettings.typeGoal]),
            focusMinutes: max(0, settings[ActivitySettings.focusGoal]))
    }

    /// Shows or hides the rings beside the notch to match the setting.
    private func updateNotchRings() {
        // Whether they're wanted.
        let wanted = context.settings[ActivitySettings.notchRings]
        // Show them.
        if wanted, ringsRefreshToken == nil, let model {
            // Small rings on the left, the level on the right; a click opens the tab.
            context.showActivity(
                LiveActivity(
                    id: Self.ringsActivityID, priority: Self.ringsPriority, tabID: "activity", wingWidth: 30,
                    leading: { ActivityRings(rings: model.goals.rings(for: model.today), size: 18) },
                    trailing: {
                        // The level.
                        Text("\(model.level)").font(.system(size: 12, weight: .bold, design: .rounded))
                            // White on the island.
                            .foregroundStyle(.white)
                    },
                    minimal: { ActivityRings(rings: model.goals.rings(for: model.today), size: 18) }))
            // Pull in the counts once a minute, so the rings move without a per-event wakeup.
            ringsRefreshToken = context.resources.repeating(every: 60, leeway: 0.2) { [weak model] in
                // Drain the counter into today.
                model?.refresh()
            }
        } else if !wanted, let token = ringsRefreshToken {
            // Stop refreshing.
            context.resources.release(token)
            // Forget it.
            ringsRefreshToken = nil
            // Take the rings down.
            context.hideActivity(id: Self.ringsActivityID)
        }
    }

    /// Shows or hides the orb to match the setting.
    private func updateOrb() {
        // Whether it's wanted.
        let wanted = context.settings[ActivitySettings.orb]
        // Show it.
        if wanted, orb == nil, let model {
            // Build it.
            let orb = ActivityOrb(model: model)
            // Show it.
            orb.show()
            // Keep it.
            self.orb = orb
            // The ledger closes it on stop.
            orbToken = context.resources.own(orb.panel)
        } else if !wanted, let token = orbToken {
            // Close it.
            context.resources.release(token)
            // Forget it.
            orb = nil
            // And the token.
            orbToken = nil
        }
    }
}
