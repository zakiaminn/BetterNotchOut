// Foundation provides dates.
import Foundation
// NotchKit provides the feature protocol, tabs and popups.
import NotchKit
// Observation tells the tab about new numbers.
import Observation
// SwiftUI provides the popup's card.
import SwiftUI

/// What the review remembers.
enum YearSettings {
    /// Say once in January that the past year is ready.
    static let announces = SettingKey<Bool>("yearInReview.announces", default: true)
    /// Put the most used apps into the picture.
    static let showsApps = SettingKey<Bool>("yearInReview.showsApps", default: true)
    /// The year that was announced last.
    static let announced = SettingKey<String>("yearInReview.announced", default: "")
}

/// What the tab shows.
@MainActor
@Observable
final class YearModel {
    /// This month, this year and last year, as far as there's anything.
    var summaries: [YearSummary] = []
    /// The one that's open.
    var selected: YearPeriod?

    /// The one to show: the chosen one, or this month.
    var current: YearSummary? {
        // A chosen one may be gone after starting over.
        summaries.first { $0.period == selected } ?? summaries.first
    }
}

/// The user's month and year at the Mac, from what the other features counted (APP-08).
///
/// It reads their histories once a day and when somebody looks, and keeps the monthly totals on this Mac.
@MainActor
final class YearInReviewFeature: Feature {
    /// Stable key; also names its settings and its file.
    static let id: FeatureID = "yearInReview"
    /// Its place in Settings.
    static let group: FeatureGroup = .calendar
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Year in Review", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(localized: "Your month and your year at the Mac, with a picture to share.", bundle: .texts)
    }
    /// The tab's key.
    static let tabID = "yearInReview"
    /// Posted when the user started over.
    static let cleared = Notification.Name("BetterNotchOut.yearInReview.cleared")
    /// How many days a year needs before it's worth a popup.
    static let enoughDays = 30

    /// The services the registry gave us.
    private let context: FeatureContext
    /// Counts and saves.
    private let keeper: YearKeeper
    /// The time.
    private let now: @MainActor () -> Date
    /// What the tab shows.
    let model = YearModel()

    /// Stores the context; nothing starts until start().
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The real files.
        self.init(context: context, keeper: YearKeeper(), now: { Date() })
    }

    /// Creates the feature with its keeper (tests pass one with a temporary folder).
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - keeper: Counts and saves.
    ///   - now: The time.
    init(context: FeatureContext, keeper: YearKeeper, now: @escaping @MainActor () -> Date) {
        // Kept.
        self.context = context
        // Kept.
        self.keeper = keeper
        // Kept.
        self.now = now
    }

    /// Adds the tab and looks once a day.
    func start() async throws {
        // The tab.
        context.addTab(
            IslandTab(
                id: Self.tabID, title: String(localized: "Review", bundle: .texts),
                systemImage: "calendar.badge.clock",
                order: 73, preferredHeight: 210
            ) { [weak self, model, settings = context.settings] in
                // The numbers, fresh whenever it opens.
                YearInReviewTab(
                    model: model, settings: settings, onUpdate: { await self?.update() },
                    openSettings: { self?.context.openSettings(FeatureSettingsContext.pageID(for: Self.id) + "#year") })
            })
        // The palette.
        context.addCommands { [weak self] in
            // One command: the picture is on its page.
            [
                IslandCommand(
                    id: "yearInReview.shareNotch", title: String(localized: "Share My Notch", bundle: .texts),
                    subtitle: Self.displayName, systemImage: "square.and.arrow.up",
                    keywords: ["picture", "image", "photo"]
                ) { self?.context.openSettings(FeatureSettingsContext.pageID(for: Self.id) + "#notch") }
            ]
        }
        // Once a day, so nothing's lost when a history forgets its oldest day.
        context.resources.observe(.NSCalendarDayChanged) { [weak self] in
            // In the background.
            self?.context.resources.task { [weak self] in await self?.lookBack() }
        }
        // Started over in Settings.
        context.resources.observe(Self.cleared) { [weak self] in
            // Empty here too.
            self?.context.resources.task { [weak self] in await self?.startOver() }
        }
        // What came since the last time.
        await lookBack()
        // Note the start.
        context.logger.info("year in review started")
    }

    /// Stops looking.
    func stop() async {
        // The tab, the command and the observers.
        context.resources.releaseAll()
        // Nothing kept in memory.
        model.summaries = []
        // Note the stop.
        context.logger.info("year in review stopped")
    }

    /// Reads the numbers.
    func update() async {
        // The user's calendar.
        let calendar = keeper.calendar
        // Three periods.
        let month = YearPeriod.month(of: now(), calendar: calendar)
        // This year.
        let year = YearPeriod.year(of: now(), calendar: calendar)
        // Off the main thread.
        let all = await keeper.summaries(of: [month, year, year.previousYear], now: now())
        // The feature may be off by now.
        guard !Task.isCancelled else { return }
        // Last year only if there's something in it.
        let shown = all.filter { !$0.totals.isEmpty || $0.period != year.previousYear }
        // Only real changes reach the tab.
        if model.summaries != shown { model.summaries = shown }
    }

    /// Reads the numbers, and says in January that the past year is ready.
    func lookBack() async {
        // Fresh.
        await update()
        // The user's calendar.
        let calendar = keeper.calendar
        // Last year.
        let year = YearPeriod.year(of: now(), calendar: calendar).previousYear
        // In the first month, once, when there's enough to tell.
        guard calendar.component(.month, from: now()) == 1, context.settings[YearSettings.announces],
            context.settings[YearSettings.announced] != year.key,
            let summary = model.summaries.first(where: { $0.period == year }), summary.activeDays >= Self.enoughDays
        else { return }
        // Not again.
        context.settings[YearSettings.announced] = year.key
        // The tab opens there.
        model.selected = year
        // A click on it opens the tab.
        let id = UUID()
        // With a button.
        let card = IslandPopupCard(size: YearReadyCard.size) { [weak self] in
            // Type-erased for the popup.
            AnyView(
                YearReadyCard(title: year.title(calendar: calendar)) {
                    // Done.
                    self?.context.dismissPopup(id: id)
                    // To the numbers.
                    self?.context.openTab(Self.tabID)
                })
        }
        // Said.
        context.showPopup(
            IslandPopup(
                systemImage: "calendar.badge.clock", title: Self.displayName, duration: 10, importance: .notice,
                card: card, id: id))
    }

    /// Forgets the past.
    private func startOver() async {
        // On disk and in memory.
        await keeper.clear(now: now())
        // Shown.
        await update()
    }
}
