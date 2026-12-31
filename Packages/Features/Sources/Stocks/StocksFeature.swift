// AppKit provides NSImage and NSWorkspace.
import AppKit
// NotchKit provides the Feature protocol, Home cards, activities, popups and the secret store.
import NotchKit
// Observation provides the @Observable macro.
import Observation
// SwiftUI provides the card's and the ticker's views.
import SwiftUI

/// A stock watchlist (CAL-12): a Home card with each ticker's price, change and daily sparkline,
/// price alerts that pop up once per crossing, and an optional ticker beside the notch that goes
/// quiet while the market is closed. Company logos only when the user opts in. Off by default.
///
/// Quotes come from Yahoo Finance's keyless chart endpoint, or from Finnhub with the user's own
/// key. They refresh every two minutes, and only while the card is on screen or the
/// ticker is showing; otherwise nothing is sent.
@MainActor
final class StocksFeature: Feature {
    /// Stable key; also names its on/off setting `feature.stocks.enabled`.
    static let id: FeatureID = "stocks"
    /// Its place in Settings.
    static let group: FeatureGroup = .home
    /// Shown in Settings → Features.
    static var displayName: String {
        // Localized from this feature's own catalog.
        String(localized: "Stocks", bundle: .texts)
    }
    /// One line for Settings.
    static var summary: String {
        // Localized from this feature's own catalog.
        String(
            localized: "A watchlist with daily charts and price alerts on a Home card, and a ticker beside the notch.",
            bundle: .texts)
    }

    /// The Home card's ID.
    static let cardID = "stocks.card"
    /// The notch ticker's activity ID.
    static let tickerID = "stocks.ticker"

    /// The services the registry gave us.
    private let context: FeatureContext
    /// What the card and the ticker show.
    let model = StocksModel()
    /// Sends every request: quotes and logos.
    private let fetcher: any HTTPFetching
    /// Where the Finnhub key lives.
    private let secrets: any SecretStore
    /// How many copies of the card are on screen (one per display showing Home).
    private var visibleCards = 0
    /// The repeating refresh timer, while the card shows or the ticker runs.
    private var refreshToken: ResourceLedger.Token?
    /// The quote request under way, if any.
    private var fetchToken: ResourceLedger.Token?
    /// The timer that moves the ticker to the next symbol.
    private var cycleToken: ResourceLedger.Token?
    /// The one-shot timer that wakes the ticker at the next open.
    private var wakeToken: ResourceLedger.Token?
    /// The logo download under way, if any.
    private var logoToken: ResourceLedger.Token?
    /// Which side of its price each alert was on.
    private var alertTracker = AlertTracker()
    /// When the last refresh started.
    private var lastRefresh: Date?
    /// Tickers whose logo was already looked for since the last change.
    private var logoAttempts: Set<String> = []

    /// Creates the feature with the real network and the Keychain.
    /// - Parameter context: The feature's services and resource ledger.
    convenience init(context: FeatureContext) {
        // The ephemeral session and the login Keychain.
        self.init(context: context, fetcher: URLSessionFetcher(), secrets: KeychainStore())
    }

    /// Creates the feature with chosen services; tests pass recorded fixtures and an in-memory
    /// secret store.
    /// - Parameters:
    ///   - context: The feature's services and resource ledger.
    ///   - fetcher: Sends the requests.
    ///   - secrets: Where the Finnhub key lives.
    init(context: FeatureContext, fetcher: any HTTPFetching, secrets: any SecretStore) {
        // Keep the context.
        self.context = context
        // Keep the fetcher.
        self.fetcher = fetcher
        // Keep the secret store.
        self.secrets = secrets
    }

    /// The watchlist.
    private var symbols: [String] {
        // From Settings.
        context.settings[StocksSettings.symbols]
    }

    /// Adds the card, watches the settings and shows the ticker if it's on and the market is open.
    func start() async throws {
        // Fresh state for each start.
        model.reset()
        // Nobody is looking yet.
        visibleCards = 0
        // No sides remembered.
        alertTracker = AlertTracker()
        // Never refreshed.
        lastRefresh = nil
        // No logos looked for.
        logoAttempts = []
        // The model and settings, captured by the card.
        let model = model
        // Typed preferences.
        let settings = context.settings
        // The card, on Home by default once the feature is on; removed automatically on stop.
        context.addHomeCard(
            HomeCard(
                id: Self.cardID, title: String(localized: "Stocks", bundle: .texts),
                systemImage: "chart.line.uptrend.xyaxis", order: 50, defaultSpan: .wide, minimumSpan: .small,
                maximumSpan: HomeCardSpan(columns: 4, rows: 4)
            ) { [weak self] span in
                // The watchlist at the card's size.
                StocksCardView(model: model, settings: settings, span: span) { isVisible in
                    // Count it on and off screen.
                    self?.cardVisibilityChanged(isVisible)
                }
            })
        // Tickers added or removed.
        context.onSettingChange(StocksSettings.symbols) { [weak self] _ in
            // Prune and refresh.
            self?.watchlistChanged()
        }
        // Another provider.
        context.onSettingChange(StocksSettings.provider) { [weak self] _ in
            // Start over.
            self?.providerChanged()
        }
        // The ticker on or off.
        context.onSettingChange(StocksSettings.ticker) { [weak self] _ in
            // Show or hide it.
            self?.updateTicker()
        }
        // Logos on or off.
        context.onSettingChange(StocksSettings.logos) { [weak self] _ in
            // Load or forget them.
            self?.logosChanged()
        }
        // Logo domains changed.
        context.onSettingChange(StocksSettings.logoDomains) { [weak self] _ in
            // Load them again.
            self?.logosChanged()
        }
        // Timers don't fire during sleep, so check the market again after waking.
        context.resources.observe(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) {
            [weak self] in
            // Show or hide the ticker for the new time.
            self?.updateTicker()
        }
        // The ticker, if it's on.
        updateTicker()
        // Note the start.
        context.logger.info("stocks started")
    }

    /// Removes the card, the ticker, the timers and any request.
    func stop() async {
        // Everything start() and the timers acquired.
        context.resources.releaseAll()
        // The refresh timer went with it.
        refreshToken = nil
        // The request.
        fetchToken = nil
        // The ticker's timer.
        cycleToken = nil
        // The wake timer.
        wakeToken = nil
        // The logo download.
        logoToken = nil
        // Nobody is looking.
        visibleCards = 0
        // Not loading any more.
        model.isLoading = false
        // Note the stop.
        context.logger.info("stocks stopped")
    }

    // MARK: Refreshing

    /// A copy of the card came on screen or went away.
    /// - Parameter isVisible: True when it appeared.
    func cardVisibilityChanged(_ isVisible: Bool) {
        // Count copies, never below zero.
        visibleCards = max(0, visibleCards + (isVisible ? 1 : -1))
        // Start or stop the timer.
        updateRefreshing()
        // Logos load only while the card shows.
        if isVisible { loadLogos() }
    }

    /// Whether quotes should refresh: there are tickers, and the card is on screen or the ticker is
    /// showing.
    private var wantsRefresh: Bool {
        // Both conditions.
        !symbols.isEmpty && (visibleCards > 0 || context.isShowingActivity(id: Self.tickerID))
    }

    /// Starts the two-minute timer when quotes are wanted (refreshing at once when they're stale),
    /// or stops it when they aren't.
    /// - Parameter now: The moment to judge staleness at.
    func updateRefreshing(now: Date = Date()) {
        // Not wanted: stop the timer.
        guard wantsRefresh else {
            // Releasing invalidates it.
            if let refreshToken { context.resources.release(refreshToken) }
            // Forget it.
            refreshToken = nil
            // Done.
            return
        }
        // Already running.
        guard refreshToken == nil else { return }
        // Every two minutes with at least 10% leeway.
        refreshToken = context.resources.repeating(every: StocksSettings.refreshInterval, leeway: 0.1) {
            [weak self] in
            // Fetch again.
            self?.refresh()
        }
        // Fetched under two minutes ago: the timer brings the next one.
        if let lastRefresh, now.timeIntervalSince(lastRefresh) < StocksSettings.refreshInterval { return }
        // Stale or never fetched: fetch now too.
        refresh(now: now)
    }

    /// Fetches every ticker's quote, unless a request is under way.
    /// - Parameter now: The moment the refresh starts.
    func refresh(now: Date = Date()) {
        // One request at a time.
        guard fetchToken == nil else { return }
        // The tickers.
        let symbols = symbols
        // Nothing to ask about.
        guard !symbols.isEmpty else { return }
        // The chosen provider; Finnhub without a key can't ask.
        guard let provider = makeProvider() else {
            // Say so on the card.
            model.problem = StockError.missingKey.localizedDescription
            // Done.
            return
        }
        // No problem to show.
        model.problem = nil
        // Remember when.
        lastRefresh = now
        // Show progress.
        model.isLoading = true
        // A task owned by the ledger, cancelled on stop.
        fetchToken = context.resources.task { [weak self] in
            // Every ticker at once.
            let results = await StockQuoteBatch.fetch(symbols, from: provider)
            // Stopped or replaced meanwhile.
            guard !Task.isCancelled else { return }
            // Show them.
            self?.received(results)
        }
    }

    /// The provider the user chose, or nil when Finnhub has no key.
    private func makeProvider() -> (any StockQuoteProviding)? {
        // Pick by choice.
        switch context.settings[StocksSettings.provider] {
        // Keyless.
        case .yahoo:
            // Yahoo's chart endpoint.
            return YahooChartProvider(fetcher: fetcher)
        // The user's key from the Keychain.
        case .finnhub:
            // No key: no provider.
            guard let key = secrets.secret(for: FinnhubProvider.keyAccount) else { return nil }
            // Finnhub with the key.
            return FinnhubProvider(fetcher: fetcher, apiKey: key)
        }
    }

    /// Stores new quotes, checks the alerts and the market.
    /// - Parameter results: Each ticker's quote or error.
    private func received(_ results: [String: Result<StockQuote, any Error>]) {
        // The task is ending; its entry leaves the ledger by itself.
        fetchToken = nil
        // Not loading any more.
        model.isLoading = false
        // Each ticker.
        for (symbol, result) in results {
            // Store the quote or the error.
            switch result {
            case .success(let quote):
                // The new quote.
                model.quotes[symbol] = quote
                // No error.
                model.errors[symbol] = nil
            case .failure(let error):
                // Keep the old quote; note the error.
                model.errors[symbol] = error.localizedDescription
                // Logged; tickers aren't personal, but the message may echo a URL.
                context.logger.error("quote failed: \(error.localizedDescription, privacy: .private)")
            }
        }
        // Pop up crossed alerts.
        checkAlerts()
        // The provider may say the market opened or closed.
        updateTicker()
    }

    /// Cancels the quote request under way, if any.
    private func cancelFetch() {
        // Releasing cancels the task.
        if let fetchToken { context.resources.release(fetchToken) }
        // Forget it.
        fetchToken = nil
        // Not loading any more.
        model.isLoading = false
    }

    /// Prunes quotes and logos for removed tickers and fetches the new list if it's wanted.
    private func watchlistChanged() {
        // The tickers kept.
        let kept = Set(symbols)
        // Drop old quotes.
        model.quotes = model.quotes.filter { kept.contains($0.key) }
        // And old errors.
        model.errors = model.errors.filter { kept.contains($0.key) }
        // And old logos.
        model.logos = model.logos.filter { kept.contains($0.key) }
        // A request for the old list is out of date.
        cancelFetch()
        // The ticker may need to show or hide.
        updateTicker()
        // Fetch the new list now when someone is looking.
        if wantsRefresh { refresh() }
        // Logos for new tickers.
        loadLogos()
    }

    /// Forgets the old provider's quotes and fetches from the new one if wanted.
    private func providerChanged() {
        // A request to the old provider is out of date.
        cancelFetch()
        // Its quotes too.
        model.quotes = [:]
        // And its errors.
        model.errors = [:]
        // A missing key may be fixed now.
        model.problem = nil
        // Fetch when someone is looking.
        if wantsRefresh { refresh() }
    }

    // MARK: Alerts

    /// Pops up every alert whose price was just crossed.
    private func checkAlerts() {
        // The saved alerts.
        let alerts = PriceAlertList.decode(context.settings[StocksSettings.alerts])
        // The latest prices.
        let prices = model.quotes.mapValues(\.price)
        // The crossings.
        for alert in alertTracker.check(alerts, prices: prices) {
            // Announce it.
            popUp(alert, price: prices[alert.symbol] ?? alert.price)
        }
    }

    /// Shows a crossed alert above the notch.
    /// - Parameters:
    ///   - alert: The alert.
    ///   - price: The price now.
    private func popUp(_ alert: PriceAlert, price: Double) {
        // The alert's price.
        let target = StockFormat.price(alert.price)
        // The price now.
        let current = StockFormat.price(price)
        // Which way it went.
        let rising = alert.direction == .above
        // "AAPL rose above 350.00 (350.12)".
        let title =
            rising
            ? String(localized: "\(alert.symbol) rose above \(target) (\(current))", bundle: .texts)
            : String(localized: "\(alert.symbol) fell below \(target) (\(current))", bundle: .texts)
        // A short popup.
        context.showPopup(
            IslandPopup(
                systemImage: rising ? "arrow.up.right.circle.fill" : "arrow.down.right.circle.fill", title: title,
                duration: 4, alert: .money))
    }

    // MARK: Ticker

    /// Shows the ticker while it's on and the market is open; otherwise hides it and sets a timer
    /// for the next open. Then starts or stops refreshing to match.
    /// - Parameter now: The moment to judge at.
    func updateTicker(now: Date = Date()) {
        // Any pending wake is replaced.
        cancelWake()
        // Off, or nothing to show.
        guard context.settings[StocksSettings.ticker], !symbols.isEmpty else {
            // Hide it.
            hideTicker()
            // Refreshing may no longer be wanted.
            updateRefreshing(now: now)
            // Done.
            return
        }
        // The sessions the quotes reported.
        let sessions = symbols.compactMap { model.quotes[$0]?.session }
        // Open: show it.
        if MarketHours.isOpen(sessions: sessions, at: now) {
            // On the island.
            showTicker()
        } else {
            // Quiet while closed.
            hideTicker()
            // Back at the next open.
            scheduleWake(at: MarketHours.nextOpen(sessions: sessions, after: now), now: now)
        }
        // Refresh while it shows.
        updateRefreshing(now: now)
    }

    /// Posts the ticker and starts cycling through the watchlist.
    private func showTicker() {
        // Already showing: the views follow the model by themselves.
        guard !context.isShowingActivity(id: Self.tickerID) else { return }
        // The model and settings, captured by the views.
        let model = model
        // Typed preferences.
        let settings = context.settings
        // The activity.
        context.showActivity(
            LiveActivity(
                id: Self.tickerID, priority: .stockTicker, wingWidth: 64,
                leading: { StockTickerLeading(model: model, settings: settings) },
                trailing: { StockTickerTrailing(model: model, settings: settings) },
                minimal: { StockTickerMinimal(model: model, settings: settings) }))
        // Move to the next ticker every few seconds, with leeway.
        cycleToken = context.resources.repeating(every: StocksSettings.tickerInterval, leeway: 0.1) { [weak self] in
            // The next one.
            self?.model.tickerIndex &+= 1
        }
    }

    /// Takes the ticker down and stops cycling.
    private func hideTicker() {
        // Off the island.
        context.hideActivity(id: Self.tickerID)
        // Releasing invalidates the cycling timer.
        if let cycleToken { context.resources.release(cycleToken) }
        // Forget it.
        cycleToken = nil
    }

    /// Sets a one-shot timer for the next open. Its tolerance is 10% of the wait, at most a
    /// minute, so a ticker due Monday morning doesn't come back hours late.
    /// - Parameters:
    ///   - date: When the market opens.
    ///   - now: The moment the wait is measured from.
    private func scheduleWake(at date: Date, now: Date) {
        // At least a second, so a past date can't spin.
        let delay = max(1, date.timeIntervalSince(now))
        // A one-shot timer.
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            // Timers on the main run loop fire on the main thread.
            MainActor.assumeIsolated {
                // The fired timer no longer counts as held.
                self?.cancelWake()
                // Check the market again.
                self?.updateTicker()
            }
        }
        // Leeway: 10% of the wait, capped at a minute.
        timer.tolerance = min(delay * 0.1, 60)
        // Schedule it in common modes.
        RunLoop.main.add(timer, forMode: .common)
        // Invalidating is the release.
        wakeToken = context.resources.track(.timer) {
            // Stop it if it hasn't fired.
            timer.invalidate()
        }
    }

    /// Cancels the wake timer, if any.
    private func cancelWake() {
        // Releasing invalidates it.
        if let wakeToken { context.resources.release(wakeToken) }
        // Forget it.
        wakeToken = nil
    }

    // MARK: Logos

    /// Forgets the logos and loads them again for the new settings.
    private func logosChanged() {
        // Stop a download for the old settings.
        if let logoToken { context.resources.release(logoToken) }
        // Forget it.
        logoToken = nil
        // No logos.
        model.logos = [:]
        // Look for each one again.
        logoAttempts = []
        // Load if wanted.
        loadLogos()
    }

    /// Downloads logos the card doesn't have yet, once per ticker, only when the user opted in
    /// and the card is on screen.
    private func loadLogos() {
        // Opted in, someone looking, nothing under way.
        guard context.settings[StocksSettings.logos], visibleCards > 0, logoToken == nil else { return }
        // The user's domains.
        let custom = StockLogos.decodeDomains(context.settings[StocksSettings.logoDomains])
        // Tickers not tried yet that have a domain.
        let wanted = symbols.filter { !logoAttempts.contains($0) }.compactMap { symbol in
            // Its domain, if any.
            StockLogos.domain(for: symbol, custom: custom).map { (symbol: symbol, domain: $0) }
        }
        // Nothing to do.
        guard !wanted.isEmpty else { return }
        // Try each once.
        logoAttempts.formUnion(wanted.map(\.symbol))
        // The fetcher, captured by the task.
        let fetcher = fetcher
        // A task owned by the ledger, cancelled on stop.
        logoToken = context.resources.task { [weak self] in
            // One site at a time; they're small.
            for item in wanted {
                // The downsampled image, if the site has one.
                let data = await StockLogos.logo(on: item.domain, fetcher: fetcher)
                // Stopped meanwhile.
                guard !Task.isCancelled else { return }
                // Show it.
                if let data, let image = NSImage(data: data) { self?.model.logos[item.symbol] = image }
            }
            // Done; the entry leaves the ledger by itself.
            self?.logoToken = nil
        }
    }
}

/// What the Stocks card and the ticker show.
@MainActor
@Observable
final class StocksModel {
    /// The latest quote by ticker.
    var quotes: [String: StockQuote] = [:]
    /// The last error by ticker, for tickers whose last request failed.
    var errors: [String: String] = [:]
    /// A problem with the whole watchlist (no Finnhub key).
    var problem: String?
    /// Whether a request is under way.
    var isLoading = false
    /// Which ticker the notch shows, counted up forever and taken modulo the list.
    var tickerIndex = 0
    /// Company logos by ticker, when the user opted in.
    var logos: [String: NSImage] = [:]

    /// Forgets everything.
    func reset() {
        // No quotes.
        quotes = [:]
        // No errors.
        errors = [:]
        // No problem.
        problem = nil
        // Not loading.
        isLoading = false
        // From the first ticker.
        tickerIndex = 0
        // No logos.
        logos = [:]
    }

    /// The ticker the notch shows now.
    /// - Parameter symbols: The watchlist.
    func tickerSymbol(in symbols: [String]) -> String? {
        // None without a list.
        guard !symbols.isEmpty else { return nil }
        // Wrap around.
        return symbols[tickerIndex % symbols.count]
    }
}
