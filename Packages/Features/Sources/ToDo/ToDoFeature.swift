// Foundation provides Timer, RunLoop and the clock-change notification.
import Foundation
// NotchKit provides the Feature protocol, tabs and Home cards.
import NotchKit
// SwiftUI provides the views.
import SwiftUI

/// A small local checklist on the notch that clears ticked items by itself (CAL-08).
///
/// Nothing leaves the Mac: the list lives in the settings store. Ticked items clear an hour after
/// ticking or at the start of the next day (a setting). The list is checked whenever it shows, and
/// a single one-shot timer is set for the next clearing time; nothing polls.
@MainActor
final class ToDoFeature: Feature {
    /// Stable key; also names its on/off setting `feature.todo.enabled`.
    static let id: FeatureID = "todo"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "To-Do", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "A checklist on the notch that clears ticked items by itself.", bundle: .texts)
    }

    /// The tab's ID.
    static let tabID = "todo"
    /// The Home card's ID.
    static let cardID = "todo.list"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the tab and the card show; made on start.
    private var model: ToDoModel?
    /// The ledger token of the pending clearing timer.
    private var clearingTimer: ResourceLedger.Token?

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    init(context: FeatureContext) {
        // Keep it.
        self.context = context
    }

    /// Loads the list, clears what's due and adds the tab and the card.
    func start() async throws {
        // The saved list.
        let model = ToDoModel(settings: context.settings)
        // Keep it for the timer.
        self.model = model
        // Every change may move the next clearing time.
        model.onChange = { [weak self] in
            // Re-arm the timer.
            self?.scheduleClearing()
        }
        // Items ticked while the app was off may be due already.
        model.sweep()
        // The tab, removed automatically on stop.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "To-Do", bundle: .texts), systemImage: "checklist",
                order: 40, preferredHeight: 190
            ) {
                // The full list.
                ToDoTabView(model: model)
            })
        // The Home card, on Home by default once the feature is on.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "To-Do", bundle: .texts), systemImage: "checklist",
                order: 40, showsByDefault: true, defaultSpan: .large, minimumSpan: .small,
                maximumSpan: HomeCardSpan(columns: 4, rows: 4)
            ) { span in
                // The open lines, as many as fit.
                ToDoCardView(model: model, span: span)
            })
        // A new rule may make lines due now, or later.
        context.onSettingChange(ToDoSettings.clearing) { [weak self] _ in
            // Clear what's due under the new rule.
            self?.model?.sweep()
            // Re-arm the timer.
            self?.scheduleClearing()
        }
        // Settings can change the list too ("Remove ticked items now").
        context.onSettingChange(ToDoSettings.items) { [weak self] _ in
            // Pick up outside changes; our own writes are skipped.
            self?.model?.reloadIfChanged()
        }
        // A clock or time zone change moves every clearing time.
        context.resources.observe(.NSSystemClockDidChange) { [weak self] in
            // Clear what's due by the new clock.
            self?.model?.sweep()
            // Re-arm the timer.
            self?.scheduleClearing()
        }
        // Arm the timer for lines already ticked.
        scheduleClearing()
    }

    /// Removes the tab, the card, the timer and the observers.
    func stop() async {
        // Everything start() acquired, newest first.
        context.resources.releaseAll()
        // The timer went with them.
        clearingTimer = nil
        // Stop calling back into this feature.
        model?.onChange = nil
        // Built again on the next start.
        model = nil
    }

    /// Sets one timer for the next moment a ticked line clears, replacing any earlier one.
    /// - Parameter now: The current moment.
    private func scheduleClearing(now: Date = Date()) {
        // Drop the old timer.
        if let clearingTimer {
            // Invalidate it through the ledger.
            context.resources.release(clearingTimer)
            // Forget it.
            self.clearingTimer = nil
        }
        // Nothing ticked, or nothing that ever clears: no timer at all.
        guard let model, let next = model.nextClearing(after: now) else { return }
        // Seconds to wait, never less than one.
        let interval = max(next.timeIntervalSince(now), 1)
        // A one-shot timer; it never repeats.
        let timer = Timer(timeInterval: interval, repeats: false) { [weak self] _ in
            // Timers on the main run loop fire on the main thread.
            MainActor.assumeIsolated {
                // Clear and re-arm.
                self?.clearingTimerFired()
            }
        }
        // Leeway lets macOS batch the wakeup (timers get at least 10%).
        timer.tolerance = ToDoClearingSchedule.leeway(for: interval)
        // Schedule it in common modes, so it also fires while a menu is open.
        RunLoop.main.add(timer, forMode: .common)
        // Invalidating is the release.
        clearingTimer = context.resources.track(.timer) {
            // Stop and unschedule it.
            timer.invalidate()
        }
    }

    /// Clears what's due and sets the next timer.
    private func clearingTimerFired() {
        // The fired timer's entry is still in the ledger.
        if let clearingTimer {
            // Release it; invalidating a fired timer is harmless.
            context.resources.release(clearingTimer)
            // Forget it.
            self.clearingTimer = nil
        }
        // Clear what's due.
        model?.sweep()
        // Set the next one (sweep only re-arms when something cleared).
        scheduleClearing()
    }
}
