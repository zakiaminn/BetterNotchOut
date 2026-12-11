// Foundation provides URL, Date and UserDefaults.
import Foundation
// NotchKit provides FixtureFetcher, the secret store, the context and the registries.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides OSAllocatedUnfairLock, to share state with fixture closures.
import os

// The feature under test.
@testable import Stocks

/// Quote providers, market hours, alerts and when the Stocks feature goes to the network (CAL-12).
/// Every answer is a recorded fixture; nothing touches the network or the Keychain.
@MainActor
@Suite("Stocks")
struct StocksTests {
    /// Yahoo's chart for AAPL, recorded with the app's own query, cut to nine points (one null).
    nonisolated static let yahooJSON = """
        {
            "chart": {
                "result": [
                    {
                        "meta": {
                            "currency": "USD", "symbol": "AAPL", "exchangeName": "NMS", "instrumentType": "EQUITY",
                            "regularMarketTime": 1796936401, "gmtoffset": -18000, "timezone": "EST",
                            "exchangeTimezoneName": "America/New_York", "regularMarketPrice": 341.43,
                            "longName": "Apple Inc.", "shortName": "Apple Inc.", "chartPreviousClose": 352.27,
                            "previousClose": 352.27,
                            "currentTradingPeriod": {
                                "pre": {
                                    "timezone": "EST", "end": 1796999400, "start": 1796979600, "gmtoffset": -18000
                                },
                                "regular": {
                                    "timezone": "EST", "end": 1797022800, "start": 1796999400, "gmtoffset": -18000
                                },
                                "post": {
                                    "timezone": "EST", "end": 1797037200, "start": 1797022800, "gmtoffset": -18000
                                }
                            },
                            "dataGranularity": "5m", "range": "1d"
                        },
                        "timestamp": [
                            1796913000, 1796916000, 1796919000, 1796922000, 1796925000, 1796928000, 1796931000,
                            1796934000, 1796936400
                        ],
                        "indicators": {
                            "quote": [
                                {"close": [350.19, 348.48, 346.11, 344.79, null, 342.87, 343.92, 341.48, 341.43]}
                            ]
                        }
                    }
                ],
                "error": null
            }
        }
        """

    /// Yahoo's answer for an unknown ticker, recorded (served with status 404).
    nonisolated static let yahooNotFoundJSON = """
        {"chart":{"result":null,"error":{"code":"Not Found","description":"No data found, symbol may be delisted"}}}
        """

    /// Finnhub's quote, in the shape its documentation records.
    nonisolated static let finnhubJSON = """
        {"c":261.74,"d":0.6,"dp":0.2302,"h":263.31,"l":260.68,"o":261.07,"pc":261.14,"t":1582641000}
        """

    /// Finnhub's answer for a ticker it doesn't know: all zeros.
    nonisolated static let finnhubUnknownJSON = #"{"c":0,"d":null,"dp":null,"h":0,"l":0,"o":0,"pc":0,"t":0}"#

    /// Finnhub's answer without a key, recorded (served with status 401).
    nonisolated static let finnhubNoKeyJSON = #"{"error":"Please use an API key."}"#

    /// A moment in New York.
    /// - Parameters:
    ///   - year: The year.
    ///   - month: The month.
    ///   - day: The day.
    ///   - hour: The hour.
    ///   - minute: The minute.
    func newYork(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        // New York's calendar.
        let calendar = MarketHours.calendar
        // Build the date.
        let components = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
        // Fall back to the epoch only to avoid a force unwrap.
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    /// Yahoo's chart reads into a price, yesterday's close, the points without gaps and the session.
    @Test func readsYahoo() async throws {
        // Answers the chart for AAPL, 404 for the rest.
        let fetcher = FixtureFetcher { request in
            // Only AAPL's chart.
            request.url?.path == "/v8/finance/chart/AAPL"
                ? .text(Self.yahooJSON) : .text(Self.yahooNotFoundJSON, status: 404)
        }
        // The provider.
        let provider = YahooChartProvider(fetcher: fetcher)
        // Ask.
        let quote = try await provider.quote(for: "AAPL")
        // The price.
        #expect(quote.price == 341.43)
        // Yesterday's close.
        #expect(quote.previousClose == 352.27)
        // The name.
        #expect(quote.name == "Apple Inc.")
        // The currency.
        #expect(quote.currency == "USD")
        // Nine points less the null.
        #expect(quote.points.count == 8)
        // In order.
        #expect(quote.points.first == 350.19 && quote.points.last == 341.43)
        // The next regular session.
        #expect(
            quote.session
                == TradingPeriod(
                    start: Date(timeIntervalSince1970: 1_796_999_400), end: Date(timeIntervalSince1970: 1_797_022_800)))
        // Down 3.08%.
        #expect(StockFormat.percent(quote.changePercent, locale: Locale(identifier: "en_US")) == "-3.08%")
        // An unknown ticker.
        await #expect(throws: StockError.notFound("ZZZZQQ")) {
            // Ask.
            try await provider.quote(for: "ZZZZQQ")
        }
    }

    /// Yahoo URLs carry the range and interval, and escape index symbols.
    @Test func yahooURLs() {
        // A plain ticker.
        let url = YahooChartProvider.url(for: "AAPL")
        // The full URL.
        #expect(url?.absoluteString == "https://query1.finance.yahoo.com/v8/finance/chart/AAPL?range=1d&interval=5m")
        // An index.
        #expect(YahooChartProvider.url(for: "^GSPC")?.absoluteString.contains("/chart/%5EGSPC?") == true)
    }

    /// Finnhub reads the price and close, sends the key only as a header, and reports unknown
    /// tickers and bad keys.
    @Test func readsFinnhub() async throws {
        // The last request's URL and key header.
        let seen = OSAllocatedUnfairLock<(url: String, key: String?)>(initialState: ("", nil))
        // Answers by ticker and key.
        let fetcher = FixtureFetcher { request in
            // Remember what was sent.
            seen.withLock {
                // The URL and the key header.
                $0 = (request.url?.absoluteString ?? "", request.value(forHTTPHeaderField: "X-Finnhub-Token"))
            }
            // No key: 401.
            guard request.value(forHTTPHeaderField: "X-Finnhub-Token") == "test-key" else {
                // Recorded refusal.
                return .text(Self.finnhubNoKeyJSON, status: 401)
            }
            // Known or unknown ticker.
            return request.url?.query == "symbol=AAPL" ? .text(Self.finnhubJSON) : .text(Self.finnhubUnknownJSON)
        }
        // A made-up key, the one the fetcher above accepts.
        let fakeKey = "test-key"
        // The provider with it.
        let provider = FinnhubProvider(fetcher: fetcher, apiKey: fakeKey)
        // Ask.
        let quote = try await provider.quote(for: "AAPL")
        // The price.
        #expect(quote.price == 261.74)
        // Yesterday's close.
        #expect(quote.previousClose == 261.14)
        // No points on the free plan.
        #expect(quote.points.isEmpty)
        // No session.
        #expect(quote.session == nil)
        // The key went as a header.
        #expect(seen.withLock { $0.key } == "test-key")
        // And not in the URL.
        #expect(seen.withLock { $0.url } == "https://finnhub.io/api/v1/quote?symbol=AAPL")
        // Zeros mean an unknown ticker.
        await #expect(throws: StockError.notFound("NOPE")) {
            // Ask.
            try await provider.quote(for: "NOPE")
        }
        // A wrong key.
        let wrong = FinnhubProvider(fetcher: fetcher, apiKey: "other")
        // Refused.
        await #expect(throws: HTTPError.status(401)) {
            // Ask.
            try await wrong.quote(for: "AAPL")
        }
    }

    /// US hours are 9:30 to 16:00 New York time on weekdays, across daylight saving.
    @Test func usMarketHours() {
        // Wednesday 10 December 2026, 10:00: open.
        #expect(MarketHours.isUSMarketOpen(at: newYork(2026, 12, 9, 10)))
        // 9:29: not yet.
        #expect(!MarketHours.isUSMarketOpen(at: newYork(2026, 12, 9, 9, 29)))
        // 9:30: open.
        #expect(MarketHours.isUSMarketOpen(at: newYork(2026, 12, 9, 9, 30)))
        // 16:00: closed.
        #expect(!MarketHours.isUSMarketOpen(at: newYork(2026, 12, 9, 16)))
        // Saturday noon: closed.
        #expect(!MarketHours.isUSMarketOpen(at: newYork(2026, 12, 12, 12)))
        // A July Monday (daylight saving) at 15:59: open.
        #expect(MarketHours.isUSMarketOpen(at: newYork(2026, 7, 13, 15, 59)))
        // Friday evening: next open is Monday 9:30.
        #expect(MarketHours.nextUSOpen(after: newYork(2026, 12, 11, 17)) == newYork(2026, 12, 14, 9, 30))
        // Wednesday early morning: the same day.
        #expect(MarketHours.nextUSOpen(after: newYork(2026, 12, 9, 7)) == newYork(2026, 12, 9, 9, 30))
        // During the session: tomorrow.
        #expect(MarketHours.nextUSOpen(after: newYork(2026, 12, 9, 11)) == newYork(2026, 12, 10, 9, 30))
    }

    /// The provider's session wins over US hours when it's current.
    @Test func providerSessions() {
        // Wednesday's session.
        let wednesday = TradingPeriod(start: newYork(2026, 12, 9, 9, 30), end: newYork(2026, 12, 9, 16))
        // Inside it: open.
        #expect(MarketHours.isOpen(sessions: [wednesday], at: newYork(2026, 12, 9, 12)))
        // Before it: closed, opening at its start.
        #expect(!MarketHours.isOpen(sessions: [wednesday], at: newYork(2026, 12, 9, 8)))
        // The announced start.
        #expect(MarketHours.nextOpen(sessions: [wednesday], after: newYork(2026, 12, 9, 8)) == wednesday.start)
        // A holiday: US hours say open, but the provider announced the next session for tomorrow.
        let tomorrow = TradingPeriod(start: newYork(2026, 12, 10, 9, 30), end: newYork(2026, 12, 10, 16))
        // Closed.
        #expect(!MarketHours.isOpen(sessions: [tomorrow], at: newYork(2026, 12, 9, 11)))
        // An early close at 13:00: closed at 14:00 though US hours say open.
        let short = TradingPeriod(start: newYork(2026, 11, 27, 9, 30), end: newYork(2026, 11, 27, 13))
        // Closed.
        #expect(!MarketHours.isOpen(sessions: [short], at: newYork(2026, 11, 27, 14)))
        // Yesterday's session is stale: US hours decide.
        #expect(MarketHours.isOpen(sessions: [wednesday], at: newYork(2026, 12, 10, 10)))
        // Nothing from the provider: US hours.
        #expect(!MarketHours.isOpen(sessions: [], at: newYork(2026, 12, 12, 12)))
        // A session on another exchange that holds the moment counts on a Saturday too.
        let other = TradingPeriod(start: newYork(2026, 12, 12, 2), end: newYork(2026, 12, 12, 14))
        // Open.
        #expect(MarketHours.isOpen(sessions: [other], at: newYork(2026, 12, 12, 12)))
    }

    /// Alerts fire once per crossing: not on the first price, not while the price stays on their
    /// side, and again after it leaves and comes back.
    @Test func alertCrossings() {
        // Above 350.
        let above = PriceAlert(id: UUID(), symbol: "AAPL", direction: .above, price: 350)
        // Below 340.
        let below = PriceAlert(id: UUID(), symbol: "AAPL", direction: .below, price: 340)
        // A fresh tracker.
        var tracker = AlertTracker()
        // First price, already below 350: just recorded.
        #expect(tracker.check([above, below], prices: ["AAPL": 345]).isEmpty)
        // Rises to 351: the above alert fires.
        #expect(tracker.check([above, below], prices: ["AAPL": 351]) == [above])
        // Stays up: nothing.
        #expect(tracker.check([above, below], prices: ["AAPL": 355]).isEmpty)
        // Falls to 339: the below alert fires.
        #expect(tracker.check([above, below], prices: ["AAPL": 339]) == [below])
        // Back up to 350 exactly: the above alert fires again.
        #expect(tracker.check([above, below], prices: ["AAPL": 350]) == [above])
        // A ticker without a price is skipped.
        #expect(tracker.check([above], prices: [:]).isEmpty)
        // Deleted alerts are forgotten.
        _ = tracker.check([above], prices: ["AAPL": 351])
        // Only one left.
        #expect(tracker.wasMet.count == 1)
        // A first price already past the line doesn't fire.
        var fresh = AlertTracker()
        // Already above.
        #expect(fresh.check([above], prices: ["AAPL": 400]).isEmpty)
        // The list survives its setting.
        #expect(PriceAlertList.decode(PriceAlertList.encode([above, below])) == [above, below])
    }

    /// Prices, changes and the sparkline's scaling.
    @Test func formats() {
        // US English.
        let locale = Locale(identifier: "en_US")
        // Two decimals with grouping.
        #expect(StockFormat.price(1234.5, locale: locale) == "1,234.50")
        // Four under one.
        #expect(StockFormat.price(0.12346, locale: locale) == "0.1235")
        // A rise.
        #expect(StockFormat.percent(1.234, locale: locale) == "+1.23%")
        // No change has no sign.
        #expect(StockFormat.percent(0, locale: locale) == "0.00%")
        // Unknown.
        #expect(StockFormat.percent(nil, locale: locale) == "–")
        // Two rows per grid row.
        #expect(StockFormat.visibleCount(for: .wide) == 2)
        // Taller cards list more.
        #expect(StockFormat.visibleCount(for: .large) == 4)
        // A 100 × 10 box.
        let rect = CGRect(x: 0, y: 0, width: 100, height: 10)
        // Rising from 1 to 3 with a close of 2.
        let points = StockFormat.sparkline([1, 2, 3], baseline: 2, in: rect)
        // Left edge at the bottom.
        #expect(points.first == CGPoint(x: 0, y: 10))
        // Right edge at the top.
        #expect(points.last == CGPoint(x: 100, y: 0))
        // The close in the middle.
        #expect(StockFormat.baselineY([1, 2, 3], baseline: 2, in: rect) == 5)
        // A close below the day still fits: 0 at the bottom.
        #expect(StockFormat.sparkline([2, 4], baseline: 0, in: rect).first?.y == 5)
        // One point draws nothing.
        #expect(StockFormat.sparkline([1], baseline: nil, in: rect).isEmpty)
        // A flat day runs through the middle.
        #expect(StockFormat.sparkline([5, 5], baseline: nil, in: rect).allSatisfy { $0.y == 5 })
    }

    /// Typed tickers and logo domains are cleaned up or refused.
    @Test func cleansInput() {
        // Trimmed and capitalized.
        #expect(StockSymbol.normalized("  aapl ") == "AAPL")
        // Share classes and indexes.
        #expect(StockSymbol.normalized("brk.b") == "BRK.B")
        // An index.
        #expect(StockSymbol.normalized("^gspc") == "^GSPC")
        // Junk.
        #expect(StockSymbol.normalized("a a") == nil)
        // Too long.
        #expect(StockSymbol.normalized("ABCDEFGHIJKLM") == nil)
        // A pasted URL becomes its host.
        #expect(StockLogos.normalizedDomain("https://www.Apple.com/us/") == "www.apple.com")
        // A port goes too.
        #expect(StockLogos.normalizedDomain("example.com:8080") == "example.com")
        // A word isn't a domain.
        #expect(StockLogos.normalizedDomain("apple") == nil)
        // The built-in list.
        #expect(StockLogos.domain(for: "AAPL", custom: [:]) == "apple.com")
        // The user's domain wins.
        #expect(StockLogos.domain(for: "AAPL", custom: ["AAPL": "apple.co.uk"]) == "apple.co.uk")
        // Unknown tickers have none.
        #expect(StockLogos.domain(for: "ZZZZ", custom: [:]) == nil)
        // The touch icon first, then the favicon.
        #expect(
            StockLogos.urls(for: "apple.com").map(\.absoluteString) == [
                "https://apple.com/apple-touch-icon.png", "https://apple.com/favicon.ico",
            ])
        // The domain map survives its setting.
        #expect(StockLogos.decodeDomains(StockLogos.encodeDomains(["A": "a.com"])) == ["A": "a.com"])
    }

    /// The feature sends nothing until the card shows, refreshes on a two-minute timer only while
    /// it shows, pops an alert once when a price crosses, and leaves nothing behind.
    @Test func featureRefreshesOnlyWhileVisible() async throws {
        // A throwaway defaults domain.
        let suite = "StocksTests.\(UUID().uuidString)"
        // Fresh settings.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        // Where popups and activities go.
        let activities = ActivityCenter()
        // Popups shown.
        var popups: [IslandPopup] = []
        // Catch them.
        activities.popupHandler = { popups.append($0) }
        // The feature's context.
        let context = FeatureContext(
            featureID: StocksFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: activities)
        // The price Yahoo answers with, changed between refreshes.
        let price = OSAllocatedUnfairLock(initialState: 330.0)
        // Requests sent.
        let count = OSAllocatedUnfairLock(initialState: 0)
        // The recorded chart with the chosen price.
        let fetcher = FixtureFetcher { _ in
            // Count it.
            count.withLock { $0 += 1 }
            // Swap the price in.
            let body = Self.yahooJSON.replacingOccurrences(
                of: #""regularMarketPrice": 341.43"#, with: #""regularMarketPrice": \#(price.withLock { $0 })"#)
            // Answer.
            return .text(body)
        }
        // The feature, with an empty in-memory Keychain.
        let feature = StocksFeature(context: context, fetcher: fetcher, secrets: MemorySecretStore())
        // One ticker and an alert above 340.
        settings[StocksSettings.symbols] = ["AAPL"]
        // The alert.
        settings[StocksSettings.alerts] = PriceAlertList.encode([
            PriceAlert(id: UUID(), symbol: "AAPL", direction: .above, price: 340)
        ])
        // Start.
        try await feature.start()
        // Nothing sent while nobody looks.
        #expect(count.withLock { $0 } == 0)
        // No timer either.
        #expect(context.resources.count(of: .timer) == 0)
        // The card comes on screen.
        feature.cardVisibilityChanged(true)
        // Wait for the answer.
        try await waitUntilLoaded(feature.model)
        // One request.
        #expect(count.withLock { $0 } == 1)
        // The quote.
        #expect(feature.model.quotes["AAPL"]?.price == 330)
        // The refresh timer runs.
        #expect(context.resources.count(of: .timer) == 1)
        // The first price only records the alert's side.
        #expect(popups.isEmpty)
        // The price rises past 340.
        price.withLock { $0 = 345 }
        // The timer's next refresh.
        feature.refresh()
        // Wait.
        try await waitUntilLoaded(feature.model)
        // One popup.
        #expect(popups.count == 1)
        // About AAPL.
        #expect(popups.first?.title.hasPrefix("AAPL") == true)
        // Still up on the next refresh.
        feature.refresh()
        // Wait.
        try await waitUntilLoaded(feature.model)
        // No second popup.
        #expect(popups.count == 1)
        // The card goes away.
        feature.cardVisibilityChanged(false)
        // The timer stops.
        #expect(context.resources.count(of: .timer) == 0)
        // Stop.
        await feature.stop()
        // Nothing left behind.
        #expect(context.resources.isEmpty)
        // Clean up the defaults domain.
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// The ticker shows while the market is open, hides with a wake timer while it's closed, and
    /// keeps quotes refreshing only while it shows; Finnhub without a key sends nothing.
    @Test func tickerFollowsTheMarket() async throws {
        // A throwaway defaults domain.
        let suite = "StocksTests.\(UUID().uuidString)"
        // Fresh settings.
        let settings = SettingsStore(defaults: UserDefaults(suiteName: suite) ?? .standard)
        // Where activities go.
        let activities = ActivityCenter()
        // The feature's context.
        let context = FeatureContext(
            featureID: StocksFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: activities)
        // Requests sent.
        let count = OSAllocatedUnfairLock(initialState: 0)
        // Finnhub-shaped answers; with no key none should be sent.
        let fetcher = FixtureFetcher { _ in
            // Count it.
            count.withLock { $0 += 1 }
            // Answer.
            return .text(Self.finnhubJSON)
        }
        // The feature, with an empty in-memory Keychain.
        let feature = StocksFeature(context: context, fetcher: fetcher, secrets: MemorySecretStore())
        // Finnhub, two tickers, ticker on.
        settings[StocksSettings.provider] = .finnhub
        // Two tickers.
        settings[StocksSettings.symbols] = ["AAPL", "MSFT"]
        // Start.
        try await feature.start()
        // Turn the ticker on.
        settings[StocksSettings.ticker] = true
        // Wednesday 11:00 in New York: open.
        feature.updateTicker(now: newYork(2026, 12, 9, 11))
        // On the island.
        #expect(activities.activity(id: StocksFeature.tickerID) != nil)
        // Ranked as a ticker.
        #expect(activities.activity(id: StocksFeature.tickerID)?.priority == .stockTicker)
        // No key: nothing sent, and the card says why.
        #expect(count.withLock { $0 } == 0)
        // The problem.
        #expect(feature.model.problem != nil)
        // Cycling and refreshing timers.
        #expect(context.resources.count(of: .timer) == 2)
        // Saturday: closed.
        feature.updateTicker(now: newYork(2026, 12, 12, 12))
        // Off the island.
        #expect(activities.activity(id: StocksFeature.tickerID) == nil)
        // Only the wake timer is left.
        #expect(context.resources.count(of: .timer) == 1)
        // The ticker switched off.
        settings[StocksSettings.ticker] = false
        // No timers at all.
        #expect(context.resources.count(of: .timer) == 0)
        // Stop.
        await feature.stop()
        // Nothing left behind.
        #expect(context.resources.isEmpty)
        // Clean up the defaults domain.
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    /// Waits until the model isn't loading, up to two seconds.
    /// - Parameter model: The model.
    func waitUntilLoaded(_ model: StocksModel) async throws {
        // Up to 200 short naps.
        for _ in 0..<200 where model.isLoading {
            // Let the request finish.
            try await Task.sleep(for: .milliseconds(10))
        }
        // It finished.
        #expect(!model.isLoading)
    }
}
