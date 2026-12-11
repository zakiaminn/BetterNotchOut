// Foundation provides URL, Date and UserDefaults.
import Foundation
// NotchKit provides the context, fixtures and the in-memory secret store.
import NotchKit
// Swift Testing provides @Test, @Suite and #expect.
import Testing
// os provides OSAllocatedUnfairLock.
import os

// The feature under test.
@testable import Sales

/// Recorded store responses (IDs, amounts and names made up) and a fetcher that answers with
/// them and records every request. Nothing reaches the network.
final class SalesFixtures: Sendable {
    /// The moment the tests treat as now: 2026-03-14 15:00 UTC.
    static let now = Date(timeIntervalSince1970: 1_773_500_400)
    /// A UTC calendar, so the start of the day is the same on every Mac.
    static let calendar: Calendar = {
        // Gregorian.
        var calendar = Calendar(identifier: .gregorian)
        // UTC.
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        // Done.
        return calendar
    }()
    /// The start of the test day: 2026-03-14 00:00 UTC.
    static let startOfDay = Date(timeIntervalSince1970: 1_773_446_400)

    /// Stripe, first page: a card charge, a non-card payment, a fee, a refund and a payout.
    static let stripePage1 = """
        {"object":"list","url":"/v1/balance_transactions","has_more":true,"data":[
        {"id":"txn_A1","object":"balance_transaction","amount":1200,"created":1773496800,"currency":"usd","fee":65,
         "net":1135,"reporting_category":"charge","source":"ch_A1","status":"pending","type":"charge"},
        {"id":"txn_A2","object":"balance_transaction","amount":3000,"created":1773490000,"currency":"usd","fee":0,
         "net":3000,"reporting_category":"charge","source":"py_A2","status":"pending","type":"payment"},
        {"id":"txn_A3","object":"balance_transaction","amount":-65,"created":1773480000,"currency":"usd","fee":0,
         "net":-65,"reporting_category":"fee","source":null,"status":"available","type":"stripe_fee"},
        {"id":"txn_A4","object":"balance_transaction","amount":-500,"created":1773470000,"currency":"usd","fee":0,
         "net":-500,"reporting_category":"refund","source":"re_A4","status":"available","type":"refund"}
        ]}
        """
    /// Stripe, second page: one more charge, then the end.
    static let stripePage2 = """
        {"object":"list","url":"/v1/balance_transactions","has_more":false,"data":[
        {"id":"txn_A5","object":"balance_transaction","amount":800,"created":1773450000,"currency":"usd","fee":0,
         "net":800,"reporting_category":"charge","source":"ch_A5","status":"pending","type":"charge"},
        {"id":"txn_A6","object":"balance_transaction","amount":-20000,"created":1773447000,"currency":"usd","fee":0,
         "net":-20000,"reporting_category":"payout","source":"po_A6","status":"available","type":"payout"}
        ]}
        """
    /// Stripe after a new sale: the first page with one more charge on top, and no second page.
    static let stripeWithNewSale = """
        {"object":"list","url":"/v1/balance_transactions","has_more":false,"data":[
        {"id":"txn_A7","object":"balance_transaction","amount":1500,"created":1773499000,"currency":"usd","fee":0,
         "net":1500,"reporting_category":"charge","source":"ch_A7","status":"pending","type":"charge"},
        {"id":"txn_A1","object":"balance_transaction","amount":1200,"created":1773496800,"currency":"usd","fee":65,
         "net":1135,"reporting_category":"charge","source":"ch_A1","status":"pending","type":"charge"}
        ]}
        """

    /// Lemon Squeezy, first page (JSON:API): paid, refunded and pending orders today.
    static let lemonPage1 = """
        {"meta":{"page":{"currentPage":1,"from":1,"lastPage":2,"perPage":100,"to":3,"total":5}},
         "jsonapi":{"version":"1.0"},"links":{"first":"x","last":"y"},"data":[
        {"type":"orders","id":"301","attributes":{"store_id":1,"identifier":"a","order_number":3,"currency":"EUR",
         "currency_rate":"1.0","subtotal":999,"total":1199,"total_usd":1290,"status":"paid","status_formatted":"Paid",
         "refunded":false,"refunded_at":null,"test_mode":false,"created_at":"2026-03-14T13:30:00.000000Z"}},
        {"type":"orders","id":"300","attributes":{"store_id":1,"identifier":"b","order_number":2,"currency":"EUR",
         "currency_rate":"1.0","subtotal":500,"total":500,"total_usd":540,"status":"refunded",
         "status_formatted":"Refunded","refunded":true,"refunded_at":"2026-03-14T12:00:00.000000Z","test_mode":false,
         "created_at":"2026-03-14T11:00:00.000000Z"}},
        {"type":"orders","id":"299","attributes":{"store_id":1,"identifier":"c","order_number":1,"currency":"EUR",
         "currency_rate":"1.0","subtotal":700,"total":700,"total_usd":760,"status":"pending",
         "status_formatted":"Pending","refunded":false,"refunded_at":null,"test_mode":false,
         "created_at":"2026-03-14T10:00:00.000000Z"}}
        ]}
        """
    /// Lemon Squeezy, second page: a partly refunded order today, then one from yesterday.
    static let lemonPage2 = """
        {"meta":{"page":{"currentPage":2,"from":4,"lastPage":3,"perPage":100,"to":5,"total":7}},"data":[
        {"type":"orders","id":"298","attributes":{"currency":"EUR","total":2500,"status":"partial_refund",
         "created_at":"2026-03-14T01:00:00.000000Z"}},
        {"type":"orders","id":"297","attributes":{"currency":"EUR","total":4000,"status":"paid",
         "created_at":"2026-03-13T22:00:00.000000Z"}}
        ]}
        """

    /// Gumroad, first page: a sale today, a refunded one and a gift's free copy.
    static let gumroadPage1 = """
        {"success":true,"next_page_url":"/v2/sales?page_key=K2","next_page_key":"K2","sales":[
        {"id":"G1==","email":"buyer@example.com","created_at":"2026-03-14T14:00:00Z","product_name":"Icons",
         "price":1000,"gumroad_fee":60,"currency":"usd","currency_symbol":"$","refunded":false,
         "partially_refunded":false,"chargedback":false,"is_gift_receiver_purchase":false},
        {"id":"G2==","created_at":"2026-03-14T13:00:00Z","price":2000,"currency":"usd","refunded":true},
        {"id":"G3==","created_at":"2026-03-14T12:00:00Z","price":0,"currency":"usd",
         "is_gift_receiver_purchase":true}
        ]}
        """
    /// Gumroad, second page: a charged-back sale today, a sale today, then yesterday's.
    static let gumroadPage2 = """
        {"success":true,"sales":[
        {"id":"G4==","created_at":"2026-03-14T08:00:00Z","price":500,"currency":"usd","chargedback":true},
        {"id":"G5==","created_at":"2026-03-14T02:00:00Z","price":700,"currency":"usd"},
        {"id":"G6==","created_at":"2026-03-13T23:00:00Z","price":900,"currency":"usd"}
        ]}
        """

    /// What the fixture fetcher has seen and which Stripe answer it gives.
    private struct State: Sendable {
        /// Every request, in order.
        var requests: [URLRequest] = []
        /// Whether Stripe answers with the new sale.
        var stripeHasNewSale = false
        /// A status to answer every request with instead, if set.
        var failureStatus: Int?
    }

    /// The state, behind a lock because the fetcher runs off the main actor.
    private let state = OSAllocatedUnfairLock(initialState: State())

    /// Every request so far.
    var requests: [URLRequest] {
        // A copy.
        state.withLock { $0.requests }
    }

    /// Makes Stripe answer with one more sale.
    func addStripeSale() {
        // Flip the flag.
        state.withLock { $0.stripeHasNewSale = true }
    }

    /// Makes every request fail with a status.
    /// - Parameter status: The status, or nil to stop failing.
    func fail(with status: Int?) {
        // Store it.
        state.withLock { $0.failureStatus = status }
    }

    /// A fetcher that answers from the fixtures above by host and query.
    var fetcher: FixtureFetcher {
        // Answers on whatever thread asks.
        FixtureFetcher { [state] request in
            // Record it, and read how to answer.
            let (hasNewSale, failure) = state.withLock { state in
                // Record the request.
                state.requests.append(request)
                // The switches.
                return (state.stripeHasNewSale, state.failureStatus)
            }
            // Failing on purpose.
            if let failure { return .text("{}", status: failure) }
            // The URL as text, for matching.
            let url = request.url?.absoluteString ?? ""
            // Pick by store and page.
            switch request.url?.host() {
            case "api.stripe.com":
                // The second page continues after txn_A4.
                if hasNewSale { return .text(Self.stripeWithNewSale) }
                // First or second page.
                return .text(url.contains("starting_after=txn_A4") ? Self.stripePage2 : Self.stripePage1)
            case "api.lemonsqueezy.com":
                // Page 2 when asked for it.
                return .text(url.contains("page%5Bnumber%5D=2") ? Self.lemonPage2 : Self.lemonPage1)
            case "api.gumroad.com":
                // Page 2 when continuing.
                return .text(url.contains("page_key=K2") ? Self.gumroadPage2 : Self.gumroadPage1)
            default:
                // Unknown: 404.
                return nil
            }
        }
    }
}

/// Collects popups posted to the island.
@MainActor
final class SalesPopupLog {
    /// Every popup, in order.
    var popups: [IslandPopup] = []
}

/// The Sales card: each store's API shape, money, new-order detection and when refreshes run
/// (HOME-06).
@MainActor
@Suite("Sales")
struct SalesTests {
    /// A throwaway settings store.
    func makeSettings() -> SettingsStore {
        // A unique suite name.
        let suiteName = "SalesTests.\(UUID().uuidString)"
        // Suites with a fresh name always exist; fall back to standard only to avoid a force unwrap.
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        // Start empty.
        defaults.removePersistentDomain(forName: suiteName)
        // Wrap it.
        return SettingsStore(defaults: defaults)
    }

    /// Waits up to two seconds for the feature's refresh to finish.
    /// - Parameter feature: The feature refreshing.
    func waitForRefresh(_ feature: SalesFeature) async throws {
        // A short sleep at a time.
        for _ in 0..<400 where feature.model.isRefreshing {
            // Let the refresh run.
            try await Task.sleep(for: .milliseconds(5))
        }
        // It finished.
        #expect(!feature.model.isRefreshing)
    }

    /// Stripe: charges and payments count, fees, refunds and payouts don't; pages continue after
    /// the last ID; the key travels in the header.
    @Test func stripeBalanceTransactions() async throws {
        // The fixtures.
        let fixtures = SalesFixtures()
        // The provider under test.
        let provider = StripeSalesProvider(fetcher: fixtures.fetcher)
        // A made-up restricted key, matched by the fixtures.
        let fakeKey = "rk_test_123"
        // Today's sales.
        let orders = try await provider.orders(since: SalesFixtures.startOfDay, apiKey: fakeKey)
        // Three sales, identified by their charge or payment.
        #expect(orders.map(\.id) == ["ch_A1", "py_A2", "ch_A5"])
        // Amounts and currency.
        #expect(orders.map(\.amount) == [1200, 3000, 800] && orders.allSatisfy { $0.currency == "USD" })
        // Two pages were read.
        let requests = fixtures.requests
        // Exactly two.
        #expect(requests.count == 2)
        // The first asks from the start of the day, a hundred at a time.
        let first = requests[0].url?.absoluteString ?? ""
        // The filter.
        #expect(first.contains("created%5Bgte%5D=1773446400") && first.contains("limit=100"))
        // The second continues after the first page's last transaction.
        #expect(requests[1].url?.absoluteString.contains("starting_after=txn_A4") == true)
        // The key is a bearer token, never in the URL.
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer rk_test_123")
        // Not in the URL.
        #expect(!first.contains("rk_test_123"))
    }

    /// Lemon Squeezy: only paid and partly refunded orders today count; reading stops at
    /// yesterday's orders; the JSON:API media type is asked for.
    @Test func lemonSqueezyOrders() async throws {
        // The fixtures.
        let fixtures = SalesFixtures()
        // The provider under test.
        let provider = LemonSqueezySalesProvider(fetcher: fixtures.fetcher)
        // Today's orders.
        let orders = try await provider.orders(since: SalesFixtures.startOfDay, apiKey: "ls_key")
        // The paid one and the partly refunded one.
        #expect(orders.map(\.id) == ["301", "298"])
        // In euros.
        #expect(orders.map(\.amount) == [1199, 2500] && orders.allSatisfy { $0.currency == "EUR" })
        // Microsecond timestamps parse.
        #expect(orders[0].created == Date(timeIntervalSince1970: 1_773_495_000))
        // Page 3 was never asked for: page 2 reached yesterday.
        #expect(fixtures.requests.count == 2)
        // JSON:API's media type.
        #expect(fixtures.requests[0].value(forHTTPHeaderField: "Accept") == "application/vnd.api+json")
        // The key as a bearer token.
        #expect(fixtures.requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer ls_key")
    }

    /// Gumroad: refunds, chargebacks and gift copies don't count; pages follow `page_key`; the
    /// date filter starts the UTC day before; the token never goes in the URL.
    @Test func gumroadSales() async throws {
        // The fixtures.
        let fixtures = SalesFixtures()
        // The provider under test.
        let provider = GumroadSalesProvider(fetcher: fixtures.fetcher)
        // A made-up access token, matched by the fixtures.
        let fakeToken = "gum_token"
        // Today's sales.
        let orders = try await provider.orders(since: SalesFixtures.startOfDay, apiKey: fakeToken)
        // Two sales count.
        #expect(orders.map(\.id) == ["G1==", "G5=="])
        // In dollars.
        #expect(orders.map(\.amount) == [1000, 700] && orders.allSatisfy { $0.currency == "USD" })
        // Two pages.
        let requests = fixtures.requests
        // Exactly two.
        #expect(requests.count == 2)
        // From the UTC day before.
        #expect(requests[0].url?.absoluteString.contains("after=2026-03-13") == true)
        // The second page by key.
        #expect(requests[1].url?.absoluteString.contains("page_key=K2") == true)
        // The token is a bearer header…
        #expect(requests[0].value(forHTTPHeaderField: "Authorization") == "Bearer gum_token")
        // …and never a URL parameter.
        #expect(requests.allSatisfy { !($0.url?.absoluteString.contains("gum_token") ?? true) })
    }

    /// Gumroad's "success": false body is an error, with its message.
    @Test func gumroadReportsFailureBodies() async {
        // A fetcher that always says no.
        let fetcher = FixtureFetcher { _ in .text(#"{"success":false,"message":"The access token is invalid."}"#) }
        // The provider under test.
        let provider = GumroadSalesProvider(fetcher: fetcher)
        // It throws the message.
        await #expect(throws: HTTPError.unreadable("The access token is invalid.")) {
            // Ask.
            _ = try await provider.orders(since: SalesFixtures.startOfDay, apiKey: "bad")
        }
    }

    /// Amounts are kept in each currency's smallest unit and written the locale's way.
    @Test func moneyFormatting() {
        // US English.
        let english = Locale(identifier: "en_US")
        // Cents to dollars.
        #expect(SalesMoney.format(minor: 1200, currency: "usd", locale: english) == "$12.00")
        // Yen have no minor unit.
        #expect(SalesMoney.format(minor: 1200, currency: "JPY", locale: english) == "¥1,200")
        // Dinars have three places.
        #expect(SalesMoney.exponent("KWD") == 3)
        // A goal of 100 dollars is 10,000 cents.
        #expect(SalesMoney.minor(fromMajor: 100, currency: "USD") == 10_000)
        // And 100 yen is 100 yen.
        #expect(SalesMoney.minor(fromMajor: 100, currency: "JPY") == 100)
        // Halfway.
        #expect(SalesMoney.progress(total: 5_000, goal: 10_000) == 0.5)
        // Past the goal stays full.
        #expect(SalesMoney.progress(total: 30_000, goal: 10_000) == 1)
        // No goal, no progress.
        #expect(SalesMoney.progress(total: 30_000, goal: 0) == 0)
    }

    /// The total uses the currency most orders used and counts the rest separately.
    @Test func summaryPicksTheMainCurrency() {
        // A made-up day.
        let date = SalesFixtures.now
        // Two dollar orders and one euro order.
        let orders = [
            // Dollars.
            SaleOrder(id: "1", store: .stripe, amount: 1000, currency: "USD", created: date),
            // Dollars.
            SaleOrder(id: "2", store: .gumroad, amount: 500, currency: "USD", created: date),
            // Euros.
            SaleOrder(id: "3", store: .lemonSqueezy, amount: 9000, currency: "EUR", created: date),
        ]
        // Summed.
        let summary = SalesSummary.make(orders: orders, fallbackCurrency: "GBP")
        // Dollars win by count, not by amount.
        #expect(summary == SalesSummary(currency: "USD", total: 1500, orderCount: 2, otherCurrencyOrders: 1))
        // No orders use the fallback.
        #expect(
            SalesSummary.make(orders: [], fallbackCurrency: "GBP")
                == SalesSummary(currency: "GBP", total: 0, orderCount: 0, otherCurrencyOrders: 0))
    }

    /// The first look at a store records its orders; later looks return only new ones.
    @Test func trackerAnnouncesOnlyNewOrders() {
        // A made-up day.
        let date = SalesFixtures.now
        // One order.
        let first = SaleOrder(id: "a", store: .stripe, amount: 100, currency: "USD", created: date)
        // Another.
        let second = SaleOrder(id: "b", store: .stripe, amount: 200, currency: "USD", created: date)
        // The tracker under test.
        var tracker = SalesOrderTracker()
        // The first look announces nothing.
        #expect(tracker.newOrders([first], from: .stripe).isEmpty)
        // The second finds the new one.
        #expect(tracker.newOrders([second, first], from: .stripe) == [second])
        // Nothing new the third time.
        #expect(tracker.newOrders([second, first], from: .stripe).isEmpty)
        // Another store starts by recording.
        #expect(tracker.newOrders([first], from: .gumroad).isEmpty)
    }

    /// Starting fetches nothing; the card coming on screen starts the 5-minute timer and a
    /// refresh; going away stops the timer; a new order pops up; stop leaves nothing behind.
    @Test func refreshesOnlyWhileVisible() async throws {
        // The fixtures.
        let fixtures = SalesFixtures()
        // The settings: Stripe has a key.
        let settings = makeSettings()
        // Stripe.
        settings[SalesSettings.stores] = [SalesStore.stripe.rawValue]
        // The key, in memory only.
        let secrets = MemorySecretStore([SalesStore.stripe.keychainAccount: "rk_test_123"])
        // Where popups go.
        let popups = SalesPopupLog()
        // The activity center, capturing popups.
        let activities = ActivityCenter()
        // Record each popup.
        activities.popupHandler = { popups.popups.append($0) }
        // The card registry.
        let cards = HomeCardRegistry()
        // The context.
        let context = FeatureContext(
            featureID: SalesFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry(),
            activities: activities, homeCards: cards)
        // The feature under test, on the fixed day.
        let feature = SalesFeature(
            context: context, fetcher: fixtures.fetcher, secrets: secrets, now: { SalesFixtures.now },
            calendar: SalesFixtures.calendar, locale: Locale(identifier: "en_US"))
        // Start it.
        try await feature.start()
        // The card is offered.
        #expect(cards.cards.map(\.id) == [SalesFeature.cardID])
        // Nothing fetched by starting.
        #expect(fixtures.requests.isEmpty)
        // No timer either.
        #expect(context.resources.count(of: .timer) == 0)
        // The card comes on screen.
        feature.cardVisibilityChanged(true)
        // The timer runs.
        #expect(context.resources.count(of: .timer) == 1)
        // A refresh started.
        #expect(feature.model.isRefreshing)
        // Let it finish.
        try await waitForRefresh(feature)
        // Today's total: 12 + 30 + 8 dollars.
        #expect(
            feature.model.summary == SalesSummary(currency: "USD", total: 5000, orderCount: 3, otherCurrencyOrders: 0))
        // The first refresh announces nothing.
        #expect(popups.popups.isEmpty)
        // Two Stripe pages were read.
        #expect(fixtures.requests.count == 2)
        // The card goes and comes back within the refresh interval.
        feature.cardVisibilityChanged(false)
        // Back on screen.
        feature.cardVisibilityChanged(true)
        // The numbers are recent, so nothing is fetched again.
        #expect(!feature.model.isRefreshing && fixtures.requests.count == 2)
        // A sale comes in.
        fixtures.addStripeSale()
        // The timer's refresh, run by hand.
        feature.refresh(force: true)
        // Let it finish.
        try await waitForRefresh(feature)
        // It's announced.
        #expect(popups.popups.map(\.title) == ["New sale: $15.00"])
        // A second copy of the card (another display) appears and goes.
        feature.cardVisibilityChanged(true)
        // Still one timer.
        #expect(context.resources.count(of: .timer) == 1)
        // One copy goes.
        feature.cardVisibilityChanged(false)
        // The other is still on screen.
        #expect(context.resources.count(of: .timer) == 1)
        // The last copy goes.
        feature.cardVisibilityChanged(false)
        // No timer.
        #expect(context.resources.count(of: .timer) == 0)
        // Stop it.
        await feature.stop()
        // Nothing left: no card, no timer, no task.
        #expect(context.resources.isEmpty && cards.cards.isEmpty)
    }

    /// Without a store, coming on screen fetches nothing; a store without a key in the Keychain
    /// says so instead of sending a request; a refused key is explained.
    @Test func explainsMissingAndRefusedKeys() async throws {
        // The fixtures.
        let fixtures = SalesFixtures()
        // No stores yet.
        let settings = makeSettings()
        // The context.
        let context = FeatureContext(
            featureID: SalesFeature.id, settings: settings, permissions: PermissionsCenter(), tabs: TabRegistry())
        // No keys at all.
        let secrets = MemorySecretStore()
        // The feature under test.
        let feature = SalesFeature(
            context: context, fetcher: fixtures.fetcher, secrets: secrets, now: { SalesFixtures.now },
            calendar: SalesFixtures.calendar, locale: Locale(identifier: "en_US"))
        // Start it.
        try await feature.start()
        // On screen with no stores.
        feature.cardVisibilityChanged(true)
        // Nothing to refresh.
        #expect(!feature.model.isRefreshing)
        // Off screen again, so only this test's own refreshes run below.
        feature.cardVisibilityChanged(false)
        // Gumroad is listed, but its key is missing.
        settings[SalesSettings.stores] = [SalesStore.gumroad.rawValue]
        // Refresh it here.
        await feature.performRefresh()
        // No request went out.
        #expect(fixtures.requests.isEmpty)
        // The card says what's missing.
        #expect(feature.model.errors[.gumroad] == SalesFailure.noKey.message)
        // Now with a key the store refuses.
        secrets.setSecret("revoked", for: SalesStore.gumroad.keychainAccount)
        // Every request answers 401.
        fixtures.fail(with: 401)
        // Refresh.
        await feature.performRefresh()
        // Explained in words.
        #expect(feature.model.errors[.gumroad] == SalesFailure.describe(HTTPError.status(401)))
        // Stop it.
        await feature.stop()
        // Nothing left.
        #expect(context.resources.isEmpty)
    }

    /// Typed keys are checked before they're saved.
    @Test func checksTypedKeys() {
        // A secret key is fine.
        #expect(SalesKeyRow.problem(with: "sk_live_abc", for: .stripe) == nil)
        // A publishable key can't read sales.
        #expect(SalesKeyRow.problem(with: "pk_live_abc", for: .stripe) != nil)
        // Two things pasted at once.
        #expect(SalesKeyRow.problem(with: "abc def", for: .gumroad) != nil)
        // Nothing typed.
        #expect(SalesKeyRow.problem(with: "", for: .lemonSqueezy) != nil)
    }
}
