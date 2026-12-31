// Foundation provides URLRequest, JSON decoding and dates.
import Foundation
// NotchKit provides HTTPFetching and HTTPError.
import NotchKit

/// Reads today's orders from one store with the user's own API key. Each store is one provider,
/// so adding a store is adding a type; tests answer them with recorded JSON (`FixtureFetcher`).
protocol SalesProvider: Sendable {
    /// The store it reads.
    var store: SalesStore { get }

    /// The paid orders placed since a moment (the start of the user's day).
    /// - Parameters:
    ///   - start: The earliest moment counted.
    ///   - apiKey: The user's key for the store; sent only to that store, never logged.
    func orders(since start: Date, apiKey: String) async throws -> [SaleOrder]
}

/// Helpers the providers share.
enum SalesAPI {
    /// The most pages one refresh reads from a store, so a very busy day can't loop for long.
    static let pageLimit = 10

    /// A GET request with a bearer token.
    /// - Parameters:
    ///   - base: The endpoint.
    ///   - query: Query parameters, in order.
    ///   - apiKey: The token.
    ///   - accept: The Accept header.
    static func request(
        _ base: String, query: [URLQueryItem], apiKey: String, accept: String = "application/json"
    ) throws -> URLRequest {
        // Parse the endpoint.
        guard var components = URLComponents(string: base) else { throw HTTPError.unreadable("bad endpoint") }
        // Add the parameters.
        components.queryItems = query.isEmpty ? nil : query
        // The finished URL.
        guard let url = components.url else { throw HTTPError.unreadable("bad endpoint") }
        // The request.
        var request = URLRequest(url: url)
        // The key goes in a header, never in the URL, so it can't end up in a log of URLs.
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        // The format we read.
        request.setValue(accept, forHTTPHeaderField: "Accept")
        // Done.
        return request
    }

    /// Reads an ISO 8601 timestamp, with or without fractional seconds.
    /// - Parameter text: The timestamp, such as "2021-08-17T09:45:53.000000Z".
    static func date(_ text: String) -> Date? {
        // With fractions first, the stores' usual form.
        if let date = try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) {
            // Parsed.
            return date
        }
        // Then without.
        return try? Date(text, strategy: Date.ISO8601FormatStyle())
    }

    /// A day as "YYYY-MM-DD" in UTC.
    /// - Parameter date: Any moment in the day.
    static func utcDay(_ date: Date) -> String {
        // A Gregorian calendar on UTC.
        var calendar = Calendar(identifier: .gregorian)
        // UTC, which is what the stores' date filters use.
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        // Year, month and day.
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        // Zero-padded.
        return String(format: "%04d-%02d-%02d", parts.year ?? 1970, parts.month ?? 1, parts.day ?? 1)
    }
}

/// Stripe: balance transactions created since the start of the day, counting the ones Stripe
/// reports as charges (card and other payments). Amounts are in the account's balance currency,
/// which is the store's own.
///
/// `GET https://api.stripe.com/v1/balance_transactions?created[gte]=<unix>&limit=100`, newest
/// first, paged with `starting_after` while `has_more` is true.
struct StripeSalesProvider: SalesProvider {
    /// Sends the requests.
    let fetcher: any HTTPFetching

    /// Stripe.
    var store: SalesStore {
        // Always Stripe.
        .stripe
    }

    /// One page of the list.
    struct Page: Decodable {
        /// The transactions on this page.
        let data: [Transaction]
        /// Whether more pages follow.
        let hasMore: Bool

        /// The JSON names.
        enum CodingKeys: String, CodingKey {
            /// The transactions.
            case data
            /// The "more" flag.
            case hasMore = "has_more"
        }
    }

    /// One balance transaction, with the fields the card needs.
    struct Transaction: Decodable {
        /// "txn_…".
        let id: String
        /// Gross amount in the smallest unit; negative for money going out.
        let amount: Int
        /// Lowercase ISO code.
        let currency: String
        /// Unix seconds.
        let created: Int
        /// "charge", "payment", "refund", "payout"…
        let type: String
        /// Stripe's accounting group: "charge" covers every incoming payment.
        let reportingCategory: String?
        /// The charge or payment it came from, "ch_…" or "py_…".
        let source: String?

        /// The JSON names.
        enum CodingKeys: String, CodingKey {
            /// The ID.
            case id
            /// The amount.
            case amount
            /// The currency.
            case currency
            /// The creation time.
            case created
            /// The type.
            case type
            /// The reporting category.
            case reportingCategory = "reporting_category"
            /// The source.
            case source
        }

        /// Whether it's money in from a customer.
        var isSale: Bool {
            // Only incoming money counts.
            guard amount > 0 else { return false }
            // The reporting category when Stripe sends one.
            if let reportingCategory { return reportingCategory == "charge" }
            // Otherwise the type.
            return type == "charge" || type == "payment"
        }
    }

    /// The request for one page.
    /// - Parameters:
    ///   - start: The earliest moment counted.
    ///   - apiKey: The secret or restricted key.
    ///   - startingAfter: The last transaction of the previous page, if any.
    func request(since start: Date, apiKey: String, startingAfter: String?) throws -> URLRequest {
        // Transactions since the start, a hundred at a time.
        var query = [
            // Unix seconds.
            URLQueryItem(name: "created[gte]", value: String(Int(start.timeIntervalSince1970))),
            // The largest page.
            URLQueryItem(name: "limit", value: "100"),
        ]
        // Continue after the previous page.
        if let startingAfter { query.append(URLQueryItem(name: "starting_after", value: startingAfter)) }
        // The request.
        return try SalesAPI.request("https://api.stripe.com/v1/balance_transactions", query: query, apiKey: apiKey)
    }

    /// Every sale since `start`, reading up to `SalesAPI.pageLimit` pages.
    /// - Parameters:
    ///   - start: The earliest moment counted.
    ///   - apiKey: The secret or restricted key.
    func orders(since start: Date, apiKey: String) async throws -> [SaleOrder] {
        // The sales found so far.
        var orders: [SaleOrder] = []
        // Where the next page starts.
        var cursor: String?
        // A page at a time.
        for _ in 0..<SalesAPI.pageLimit {
            // Fetch and decode it.
            let page = try await fetcher.json(
                Page.self, for: request(since: start, apiKey: apiKey, startingAfter: cursor))
            // Keep the sales.
            for transaction in page.data where transaction.isSale {
                // One order per charge.
                orders.append(
                    SaleOrder(
                        id: transaction.source ?? transaction.id, store: .stripe, amount: transaction.amount,
                        currency: transaction.currency.uppercased(),
                        created: Date(timeIntervalSince1970: TimeInterval(transaction.created))))
            }
            // The last page, or nothing to continue from.
            guard page.hasMore, let last = page.data.last?.id else { break }
            // Continue after it.
            cursor = last
        }
        // Only today's, in case the filter was loose.
        return orders.filter { $0.created >= start }
    }
}

/// Lemon Squeezy: orders, newest first (JSON:API), counting paid and partly refunded ones placed
/// since the start of the day. Totals are in the order's currency.
///
/// `GET https://api.lemonsqueezy.com/v1/orders?page[number]=<n>&page[size]=100`, read until an
/// order older than the start of the day shows up or the last page is reached.
struct LemonSqueezySalesProvider: SalesProvider {
    /// Sends the requests.
    let fetcher: any HTTPFetching

    /// Lemon Squeezy.
    var store: SalesStore {
        // Always Lemon Squeezy.
        .lemonSqueezy
    }

    /// One page of the list.
    struct Page: Decodable {
        /// The orders on this page.
        let data: [Order]
        /// Paging details.
        let meta: Meta?
    }

    /// The list's "meta" object.
    struct Meta: Decodable {
        /// Paging details.
        let page: PageInfo?
    }

    /// The list's "meta.page" object.
    struct PageInfo: Decodable {
        /// This page's number, from 1.
        let currentPage: Int
        /// The last page's number.
        let lastPage: Int
    }

    /// One order resource.
    struct Order: Decodable {
        /// The order's ID, a string in JSON:API.
        let id: String
        /// Its fields.
        let attributes: Attributes
    }

    /// The order fields the card needs.
    struct Attributes: Decodable {
        /// ISO code, such as "USD".
        let currency: String
        /// Total in the smallest unit of `currency`.
        let total: Int
        /// "pending", "failed", "paid", "refunded", "partial_refund" or "fraudulent".
        let status: String
        /// ISO 8601 with microseconds, in UTC.
        let createdAt: String

        /// The JSON names.
        enum CodingKeys: String, CodingKey {
            /// The currency.
            case currency
            /// The total.
            case total
            /// The status.
            case status
            /// The creation time.
            case createdAt = "created_at"
        }
    }

    /// The statuses that count as a sale.
    static let paidStatuses: Set<String> = ["paid", "partial_refund"]

    /// The request for one page.
    /// - Parameters:
    ///   - number: The page number, from 1.
    ///   - apiKey: The API key.
    func request(page number: Int, apiKey: String) throws -> URLRequest {
        // The page and its size.
        let query = [
            // Which page.
            URLQueryItem(name: "page[number]", value: String(number)),
            // The largest page.
            URLQueryItem(name: "page[size]", value: "100"),
        ]
        // JSON:API wants its own media type.
        return try SalesAPI.request(
            "https://api.lemonsqueezy.com/v1/orders", query: query, apiKey: apiKey, accept: "application/vnd.api+json")
    }

    /// Every paid order since `start`, reading up to `SalesAPI.pageLimit` pages.
    /// - Parameters:
    ///   - start: The earliest moment counted.
    ///   - apiKey: The API key.
    func orders(since start: Date, apiKey: String) async throws -> [SaleOrder] {
        // The orders found so far.
        var orders: [SaleOrder] = []
        // Page by page.
        for number in 1...SalesAPI.pageLimit {
            // Fetch and decode it.
            let page = try await fetcher.json(Page.self, for: request(page: number, apiKey: apiKey))
            // Whether this page reached orders from before today.
            var reachedEarlier = false
            // Each order.
            for order in page.data {
                // Its time; unreadable times are skipped.
                guard let created = SalesAPI.date(order.attributes.createdAt) else { continue }
                // Older than today: the rest are older still.
                guard created >= start else {
                    // Stop after this page.
                    reachedEarlier = true
                    // Skip it.
                    continue
                }
                // Only paid ones count.
                guard Self.paidStatuses.contains(order.attributes.status) else { continue }
                // Keep it.
                orders.append(
                    SaleOrder(
                        id: order.id, store: .lemonSqueezy, amount: order.attributes.total,
                        currency: order.attributes.currency.uppercased(), created: created))
            }
            // Done when the day's orders ran out, the page was empty, or it was the last page.
            let isLast = page.meta?.page.map { $0.currentPage >= $0.lastPage } ?? true
            // Stop there.
            if reachedEarlier || page.data.isEmpty || isLast { break }
        }
        // Today's paid orders.
        return orders
    }
}

/// Gumroad: sales since the start of the day, leaving out refunded, charged-back and gift-copy
/// sales. Prices are in the sale's currency.
///
/// `GET https://api.gumroad.com/v2/sales?after=YYYY-MM-DD`, newest first, paged with `page_key`.
/// The `after` day is in UTC, so it asks from the day before and filters to the local day.
struct GumroadSalesProvider: SalesProvider {
    /// Sends the requests.
    let fetcher: any HTTPFetching

    /// Gumroad.
    var store: SalesStore {
        // Always Gumroad.
        .gumroad
    }

    /// One page of the list.
    struct Page: Decodable {
        /// Whether the request worked.
        let success: Bool
        /// Why it didn't, when it didn't.
        let message: String?
        /// The sales on this page.
        let sales: [Sale]?
        /// The key for the next page, present only when there is one.
        let nextPageKey: String?

        /// The JSON names.
        enum CodingKeys: String, CodingKey {
            /// The success flag.
            case success
            /// The error message.
            case message
            /// The sales.
            case sales
            /// The next page's key.
            case nextPageKey = "next_page_key"
        }
    }

    /// One sale, with the fields the card needs.
    struct Sale: Decodable {
        /// The sale's ID.
        let id: String
        /// ISO 8601 in UTC.
        let createdAt: String
        /// The price paid, in the smallest unit of `currency`.
        let price: Int
        /// Lowercase ISO code, such as "usd".
        let currency: String?
        /// Whether it was refunded in full.
        let refunded: Bool?
        /// Whether the buyer charged it back.
        let chargedback: Bool?
        /// The free copy a gift's recipient gets; the giver's sale carries the money.
        let isGiftReceiverPurchase: Bool?

        /// The JSON names.
        enum CodingKeys: String, CodingKey {
            /// The ID.
            case id
            /// The creation time.
            case createdAt = "created_at"
            /// The price.
            case price
            /// The currency.
            case currency
            /// The refund flag.
            case refunded
            /// The chargeback flag.
            case chargedback
            /// The gift-copy flag.
            case isGiftReceiverPurchase = "is_gift_receiver_purchase"
        }

        /// Whether it counts as money in today.
        var counts: Bool {
            // Not refunded, not charged back, and not a gift's free copy.
            refunded != true && chargedback != true && isGiftReceiverPurchase != true
        }
    }

    /// The request for one page.
    /// - Parameters:
    ///   - start: The earliest moment counted.
    ///   - apiKey: The access token.
    ///   - pageKey: The previous page's `next_page_key`, if any.
    func request(since start: Date, apiKey: String, pageKey: String?) throws -> URLRequest {
        // From the UTC day before, so no local morning is cut off.
        var query = [URLQueryItem(name: "after", value: SalesAPI.utcDay(start.addingTimeInterval(-86_400)))]
        // Continue from the previous page.
        if let pageKey { query.append(URLQueryItem(name: "page_key", value: pageKey)) }
        // The token goes in the Authorization header, not the URL.
        return try SalesAPI.request("https://api.gumroad.com/v2/sales", query: query, apiKey: apiKey)
    }

    /// Every counted sale since `start`, reading up to `SalesAPI.pageLimit` pages.
    /// - Parameters:
    ///   - start: The earliest moment counted.
    ///   - apiKey: The access token.
    func orders(since start: Date, apiKey: String) async throws -> [SaleOrder] {
        // The sales found so far.
        var orders: [SaleOrder] = []
        // Where the next page starts.
        var pageKey: String?
        // A page at a time.
        for _ in 0..<SalesAPI.pageLimit {
            // Fetch and decode it.
            let page = try await fetcher.json(Page.self, for: request(since: start, apiKey: apiKey, pageKey: pageKey))
            // Gumroad reports some failures in the body.
            guard page.success else { throw HTTPError.unreadable(page.message ?? "success: false") }
            // Whether this page reached sales from before today.
            var reachedEarlier = false
            // Each sale.
            for sale in page.sales ?? [] {
                // Its time; unreadable times are skipped.
                guard let created = SalesAPI.date(sale.createdAt) else { continue }
                // Older than today: the rest are older still.
                guard created >= start else {
                    // Stop after this page.
                    reachedEarlier = true
                    // Skip it.
                    continue
                }
                // Refunds, chargebacks and gift copies don't count.
                guard sale.counts else { continue }
                // Keep it; Gumroad's default currency is US dollars.
                orders.append(
                    SaleOrder(
                        id: sale.id, store: .gumroad, amount: sale.price,
                        currency: (sale.currency ?? "usd").uppercased(),
                        created: created))
            }
            // Done when the day's sales ran out or there's no next page.
            guard !reachedEarlier, let next = page.nextPageKey, !next.isEmpty else { break }
            // Continue from there.
            pageKey = next
        }
        // Today's counted sales.
        return orders
    }
}

/// What one refresh found across the configured stores.
struct SalesFetchResult: Sendable {
    /// Each store's orders today, for the stores that answered.
    var orders: [SalesStore: [SaleOrder]] = [:]
    /// Why each other store failed, ready to show.
    var errors: [SalesStore: String] = [:]
}

/// Asks every configured store at once.
enum SalesFetcher {
    /// Reads each store's key from the Keychain and its orders from its provider, in parallel.
    /// Runs off the main actor.
    /// - Parameters:
    ///   - stores: The stores to ask.
    ///   - providers: The provider for each store.
    ///   - secrets: Where the keys are.
    ///   - start: The start of the user's day.
    static func fetch(
        stores: [SalesStore], providers: [SalesStore: any SalesProvider], secrets: any SecretStore, since start: Date
    ) async -> SalesFetchResult {
        // One child task per store.
        await withTaskGroup(of: (SalesStore, Result<[SaleOrder], SalesFailure>).self) { group in
            // Start them all.
            for store in stores {
                // Each on its own.
                group.addTask {
                    // The store's provider.
                    guard let provider = providers[store] else { return (store, .failure(.notSupported)) }
                    // The store's key; a missing one is a setup problem, not a network one.
                    guard let key = secrets.secret(for: store.keychainAccount), !key.isEmpty else {
                        // Ask for a key.
                        return (store, .failure(.noKey))
                    }
                    // Ask the store.
                    do {
                        // Today's orders.
                        return (store, .success(try await provider.orders(since: start, apiKey: key)))
                    } catch {
                        // Why it failed, in words for the card.
                        return (store, .failure(.request(SalesFailure.describe(error))))
                    }
                }
            }
            // Gather the answers.
            var result = SalesFetchResult()
            // As each store answers.
            for await (store, outcome) in group {
                // Sort them into orders and errors.
                switch outcome {
                case .success(let orders):
                    // Its orders.
                    result.orders[store] = orders
                case .failure(let failure):
                    // Its error.
                    result.errors[store] = failure.message
                }
            }
            // Done.
            return result
        }
    }
}

/// Why a store couldn't be read.
enum SalesFailure: Error, Equatable, Sendable {
    /// No provider for the store (a newer settings file).
    case notSupported
    /// No API key in the Keychain.
    case noKey
    /// The request failed; the words to show.
    case request(String)

    /// The words to show on the card.
    var message: String {
        // One line per case.
        switch self {
        // Shouldn't happen in practice.
        case .notSupported: String(localized: "This store isn't supported.", bundle: .texts)
        // Point to Settings.
        case .noKey: String(localized: "No API key saved. Add one in Settings → Home & Notes → Sales.", bundle: .texts)
        // Already in words.
        case .request(let message): message
        }
    }

    /// A short explanation of a request error, without the key or any order details.
    /// - Parameter error: What the provider threw.
    static func describe(_ error: any Error) -> String {
        // Our HTTP errors first.
        if let error = error as? HTTPError {
            // The ones worth explaining.
            switch error {
            // A wrong, revoked or under-permissioned key.
            case .status(401), .status(403):
                return String(
                    localized: "The API key was refused. Check it in Settings → Home & Notes → Sales.", bundle: .texts)
            // Rate limited.
            case .status(429):
                return String(localized: "The store asked to slow down. Trying again later.", bundle: .texts)
            // Anything else.
            default:
                return error.localizedDescription
            }
        }
        // No connection.
        if let error = error as? URLError, error.code == .notConnectedToInternet {
            // Say so.
            return String(localized: "You're offline.", bundle: .texts)
        }
        // Anything else, in the system's words.
        return error.localizedDescription
    }
}
