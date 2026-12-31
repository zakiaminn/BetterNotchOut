// Foundation provides Date, Calendar and Locale.
import Foundation
// NotchKit provides the Feature protocol, Home cards, HTTP fetching and the Keychain store.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's view.
import SwiftUI

/// What the Sales card shows.
@MainActor
@Observable
final class SalesModel {
    /// Today's total, or nil before the first refresh.
    var summary: SalesSummary?
    /// Why each failing store failed.
    var errors: [SalesStore: String] = [:]
    /// When the last refresh finished.
    var lastUpdated: Date?
    /// Whether a refresh is running.
    var isRefreshing = false
    /// The stores with a saved key.
    var stores: [SalesStore] = []

    /// Back to nothing (the feature stopped).
    func reset() {
        // No total.
        summary = nil
        // No errors.
        errors = [:]
        // Never updated.
        lastUpdated = nil
        // Not refreshing.
        isRefreshing = false
        // No stores.
        stores = []
    }
}

/// Today's sales against a daily goal on a Home card, with a popup for each new order (HOME-06).
/// Off by default.
///
/// Reads Stripe, Lemon Squeezy and Gumroad with the user's own API keys, which live
/// only in the Keychain. Nothing is fetched at idle: the card refreshes when it comes on screen
/// (if its numbers are older than the refresh interval) and every 5 minutes while it stays there,
/// and stops when it goes.
@MainActor
final class SalesFeature: Feature {
    /// Stable key; also names its on/off setting `feature.sales.enabled`.
    static let id: FeatureID = "sales"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Sales", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized:
                "Today's sales from Stripe, Lemon Squeezy or Gumroad on a Home card, with a ring toward your goal.",
            bundle: .texts)
    }

    /// The card's ID.
    static let cardID = "sales.card"
    /// Seconds between refreshes while the card is on screen.
    static let refreshInterval: TimeInterval = 300

    /// The services the registry gave us.
    private let context: FeatureContext
    /// One provider per store.
    private let providers: [SalesStore: any SalesProvider]
    /// Where the API keys are.
    private let secrets: any SecretStore
    /// The current time (fixed in tests).
    private let now: @Sendable () -> Date
    /// The user's calendar, which decides when the day starts.
    private let calendar: Calendar
    /// The locale amounts are written in.
    private let locale: Locale
    /// What the card shows.
    let model = SalesModel()
    /// Which orders have been seen, so only new ones are announced.
    private var tracker = SalesOrderTracker()
    /// How many copies of the card are on screen (one per display).
    private var visibleCards = 0
    /// The repeating refresh while the card is on screen.
    private var timerToken: ResourceLedger.Token?
    /// The refresh in flight, if any.
    private var refreshToken: ResourceLedger.Token?
    /// When the last refresh started.
    private var lastRefresh: Date?

    /// Stores the context, the real network and the Keychain.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The ephemeral URL session and the login Keychain.
        self.init(context: context, fetcher: URLSessionFetcher(), secrets: KeychainStore())
    }

    /// Stores the context and the services; nothing starts until start().
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - fetcher: Sends requests (recorded fixtures in tests).
    ///   - secrets: Where the API keys are (in memory in tests).
    ///   - now: The current time.
    ///   - calendar: Decides when the day starts.
    ///   - locale: Writes amounts.
    init(
        context: FeatureContext, fetcher: any HTTPFetching, secrets: any SecretStore,
        now: @escaping @Sendable () -> Date = { Date() }, calendar: Calendar = .current, locale: Locale = .current
    ) {
        // Keep the context.
        self.context = context
        // One provider per store, sharing the fetcher.
        providers = [
            // Stripe.
            .stripe: StripeSalesProvider(fetcher: fetcher),
            // Lemon Squeezy.
            .lemonSqueezy: LemonSqueezySalesProvider(fetcher: fetcher),
            // Gumroad.
            .gumroad: GumroadSalesProvider(fetcher: fetcher),
        ]
        // Keep the Keychain.
        self.secrets = secrets
        // Keep the clock.
        self.now = now
        // Keep the calendar.
        self.calendar = calendar
        // Keep the locale.
        self.locale = locale
    }

    /// Offers the card; nothing is fetched until it's on screen.
    func start() async throws {
        // Fresh state.
        model.reset()
        // Which stores have keys.
        model.stores = SalesStore.stores(in: context.settings[SalesSettings.stores])
        // Adding or removing a key refreshes a visible card.
        context.onSettingChange(SalesSettings.stores) { [weak self] _ in
            // Re-read the stores and refresh.
            self?.storesChanged()
        }
        // The card, removed automatically on stop.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Sales", bundle: .texts),
                systemImage: "chart.line.uptrend.xyaxis", order: 90, defaultSpan: .wide
            ) { [weak self, model, settings = context.settings, locale] span in
                // The total, the ring and the order count.
                SalesCardView(
                    model: model, goal: settings[SalesSettings.dailyGoal], locale: locale, span: span,
                    onVisibilityChange: { visible in
                        // Start or stop refreshing.
                        self?.cardVisibilityChanged(visible)
                    },
                    onRefresh: {
                        // Refresh now.
                        self?.refresh(force: true)
                    })
            })
    }

    /// Removes the card and stops refreshing.
    func stop() async {
        // The card, the timer, the settings watch and any request in flight.
        context.resources.releaseAll()
        // Forget the tokens.
        timerToken = nil
        // The refresh's too.
        refreshToken = nil
        // Nothing on screen.
        visibleCards = 0
        // Announce nothing on the next start's first refresh.
        tracker.reset()
        // Refresh at once next time.
        lastRefresh = nil
        // Nothing to show.
        model.reset()
    }

    // MARK: Refreshing

    /// Counts the copies of the card on screen; the first starts the timer, the last stops it.
    /// - Parameter visible: Whether a copy appeared (true) or went away (false).
    func cardVisibilityChanged(_ visible: Bool) {
        // Count copies, never below zero.
        visibleCards = max(visibleCards + (visible ? 1 : -1), 0)
        // On screen and not yet refreshing on a timer.
        if visibleCards > 0, timerToken == nil {
            // Every 5 minutes, with 20 % leeway so macOS can batch the wakeup.
            timerToken = context.resources.repeating(every: Self.refreshInterval, leeway: 0.2) { [weak self] in
                // Time for fresh numbers.
                self?.refresh(force: true)
            }
            // Fresh numbers now, unless the last ones are recent.
            refresh(force: false)
        } else if visibleCards == 0, let timerToken {
            // Off screen: stop the timer.
            context.resources.release(timerToken)
            // Forget it.
            self.timerToken = nil
        }
    }

    /// Starts a refresh unless one is running, or (when not forced) the numbers are recent and
    /// from today.
    /// - Parameter force: Refresh even when the numbers are recent.
    func refresh(force: Bool) {
        // One at a time.
        guard refreshToken == nil else { return }
        // The time now.
        let current = now()
        // Recent numbers from today are good enough when the card reappears.
        if !force, let lastRefresh, current.timeIntervalSince(lastRefresh) < Self.refreshInterval,
            calendar.isDate(lastRefresh, inSameDayAs: current)
        {
            // Nothing to do.
            return
        }
        // No stores, nothing to ask.
        guard !model.stores.isEmpty else { return }
        // Show the spinner.
        model.isRefreshing = true
        // In the background, cancelled on stop.
        refreshToken = context.resources.task { [weak self] in
            // Fetch and apply.
            await self?.performRefresh()
        }
    }

    /// Fetches today's orders from every store with a key and updates the card, announcing orders
    /// not seen before.
    func performRefresh() async {
        // The time now.
        let current = now()
        // Remember when, so a reappearing card doesn't refresh again at once.
        lastRefresh = current
        // The start of the user's day.
        let start = calendar.startOfDay(for: current)
        // Ask every store, off the main actor.
        let result = await SalesFetcher.fetch(
            stores: model.stores, providers: providers, secrets: secrets, since: start)
        // Stopped meanwhile: drop it.
        guard !Task.isCancelled else { return }
        // Show it.
        apply(result)
        // The refresh is over.
        refreshToken = nil
        // No spinner.
        model.isRefreshing = false
    }

    /// Updates the card and announces new orders.
    /// - Parameter result: What the stores answered.
    private func apply(_ result: SalesFetchResult) {
        // Orders not seen before, across stores.
        var fresh: [SaleOrder] = []
        // Each store that answered.
        for (store, orders) in result.orders {
            // Its new orders.
            fresh += tracker.newOrders(orders, from: store)
        }
        // Every order today.
        let all = result.orders.values.flatMap { $0 }
        // The currency to show with no orders: the last one shown, else the locale's.
        let fallback = model.summary?.currency ?? locale.currency?.identifier ?? "USD"
        // The total.
        model.summary = SalesSummary.make(orders: all, fallbackCurrency: fallback)
        // The errors.
        model.errors = result.errors
        // Updated now.
        model.lastUpdated = now()
        // Announce new orders, when wanted.
        if !fresh.isEmpty, context.settings[SalesSettings.announceOrders] {
            // A short popup over the closed island.
            context.showPopup(
                IslandPopup(systemImage: "cart.fill", title: announcement(for: fresh), duration: 4, alert: .money))
        }
        // Errors are logged without the key or order details.
        for (store, error) in result.errors {
            // Store name and message only.
            context.logger.notice(
                "sales refresh failed for \(store.rawValue, privacy: .public): \(error, privacy: .public)")
        }
    }

    /// The popup's text: "New sale: $12.00", or "3 new sales: $36.00".
    /// - Parameter orders: The new orders.
    func announcement(for orders: [SaleOrder]) -> String {
        // The currency on the card.
        let shown = model.summary?.currency
        // That one when a new order uses it, else the first new order's.
        let currency = orders.first { $0.currency == shown }?.currency ?? orders.first?.currency ?? "USD"
        // The new orders in that currency.
        let counted = orders.filter { $0.currency == currency }
        // Their total, written as money.
        let amount = SalesMoney.format(minor: counted.reduce(0) { $0 + $1.amount }, currency: currency, locale: locale)
        // One or several.
        return orders.count == 1
            ? String(localized: "New sale: \(amount)", bundle: .texts)
            : String(localized: "\(orders.count) new sales: \(amount)", bundle: .texts)
    }

    /// Re-reads which stores have keys and refreshes a visible card.
    private func storesChanged() {
        // The stores now.
        model.stores = SalesStore.stores(in: context.settings[SalesSettings.stores])
        // None: nothing to show.
        if model.stores.isEmpty {
            // Clear the total.
            model.summary = nil
            // And the errors.
            model.errors = [:]
        }
        // A removed store's orders are forgotten; a new store starts by recording.
        tracker.reset()
        // Refresh now if the card is on screen.
        if visibleCards > 0 { refresh(force: true) }
    }
}
