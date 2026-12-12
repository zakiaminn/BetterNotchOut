// Foundation provides dates and URLs.
import Foundation
// NotchKit provides web requests and data files.
import NotchKit

/// One day's euro reference rates from the European Central Bank.
struct ExchangeRates: Codable, Equatable, Sendable {
    /// The day they're for, as "2026-12-11".
    var date: String
    /// How much one euro buys, by currency code.
    var rates: [String: Double]
    /// When they were fetched.
    var fetched: Date

    /// Converts an amount, or gives nil for a currency the bank has no rate for.
    /// - Parameters:
    ///   - amount: The amount.
    ///   - from: Its currency's code.
    ///   - to: The wanted currency's code.
    func convert(_ amount: Double, from: String, to: String) -> Double? {
        // Both against the euro.
        guard let source = rate(from), let target = rate(to), source > 0 else { return nil }
        // Through the euro.
        return amount / source * target
    }

    /// How much one euro buys of a currency.
    /// - Parameter code: The currency's code.
    private func rate(_ code: String) -> Double? {
        // One euro is one euro.
        code.uppercased() == "EUR" ? 1 : rates[code.uppercased()]
    }
}

/// The names people type for currencies.
enum CurrencyNames {
    /// Words besides the three-letter code, lowercase.
    private static let words: [String: String] = [
        "dollar": "USD", "dollars": "USD", "bucks": "USD", "euro": "EUR", "euros": "EUR", "quid": "GBP",
        "pound": "GBP", "pounds": "GBP", "sterling": "GBP", "pounds sterling": "GBP", "yen": "JPY", "yuan": "CNY",
        "rmb": "CNY", "franc": "CHF",
        "francs": "CHF", "rupee": "INR", "rupees": "INR", "won": "KRW", "real": "BRL", "reais": "BRL",
        "canadian dollars": "CAD", "australian dollars": "AUD", "loonies": "CAD", "lira": "TRY", "shekel": "ILS",
        "shekels": "ILS", "baht": "THB", "ringgit": "MYR", "zloty": "PLN", "rand": "ZAR", "kroner": "NOK",
        "kronor": "SEK",
    ]

    /// The currencies the bank publishes, so "kg" or "cat" never sends anyone to the network.
    private static let codes: Set<String> = [
        "AUD", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "EUR", "GBP", "HKD", "HUF", "IDR", "ILS", "INR", "ISK",
        "JPY", "KRW", "MXN", "MYR", "NOK", "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR",
    ]

    /// The code for what was typed, or nil when it isn't a currency.
    /// - Parameter text: A code or a name.
    static func code(for text: String) -> String? {
        // A code.
        if codes.contains(text.uppercased()) { return text.uppercased() }
        // A name.
        return words[text.lowercased()]
    }
}

/// Keeps the day's rates, fetching them only when a conversion needs them.
///
/// The request asks for every rate at once, so it says nothing about what's being converted.
actor ExchangeRateStore {
    /// Sends the request.
    private let fetcher: any HTTPFetching
    /// Keeps the rates between runs, so conversions work offline.
    private let file: FeatureDataFile<ExchangeRates>
    /// The current time; fixed in tests.
    private let now: @Sendable () -> Date
    /// The rates in memory.
    private var rates: ExchangeRates?
    /// When the last request failed, so a Mac without a network isn't asked on every key.
    private var lastFailure: Date?
    /// The request on its way.
    private var request: Task<ExchangeRates?, Never>?

    /// How long rates are used before asking again; the bank publishes once a working day.
    static let lifetime: TimeInterval = 6 * 3600
    /// How long to wait after a failure.
    static let retryDelay: TimeInterval = 60
    /// Every euro rate, from Frankfurter, an open service that republishes the bank's numbers.
    static let address = "https://api.frankfurter.dev/v1/latest?base=EUR"

    /// Creates the store.
    /// - Parameters:
    ///   - fetcher: Sends the request.
    ///   - file: Where rates are kept.
    ///   - now: The current time.
    init(
        fetcher: any HTTPFetching, file: FeatureDataFile<ExchangeRates>,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        // Kept.
        self.fetcher = fetcher
        // Kept.
        self.file = file
        // Kept.
        self.now = now
    }

    /// Today's rates, or the last ones known when there's no network; nil when there never were any.
    func current() async -> ExchangeRates? {
        // From the last run.
        if rates == nil { rates = file.load() }
        // Fresh enough.
        if let rates, now().timeIntervalSince(rates.fetched) < Self.lifetime { return rates }
        // It just failed.
        if let lastFailure, now().timeIntervalSince(lastFailure) < Self.retryDelay { return rates }
        // Already asking.
        if let request { return await request.value ?? rates }
        // Ask.
        let task = Task { [fetcher, now] in await Self.fetch(with: fetcher, at: now()) }
        // Others wait for the same answer.
        request = task
        // The answer.
        let fresh = await task.value
        // Done asking.
        request = nil
        // Failed.
        guard let fresh else {
            // Not again for a moment.
            lastFailure = now()
            // The old ones.
            return rates
        }
        // Kept.
        rates = fresh
        // And between runs.
        try? file.save(fresh)
        // Today's.
        return fresh
    }

    /// What the service answers.
    private struct Answer: Decodable {
        /// The day.
        let date: String
        /// The rates.
        let rates: [String: Double]
    }

    /// Asks for the rates.
    /// - Parameters:
    ///   - fetcher: Sends the request.
    ///   - date: The current time.
    private static func fetch(with fetcher: any HTTPFetching, at date: Date) async -> ExchangeRates? {
        // A fixed address.
        guard let url = URL(string: address),
            let answer = try? await fetcher.json(Answer.self, for: URLRequest(url: url))
        else { return nil }
        // With its time.
        return ExchangeRates(date: answer.date, rates: answer.rates, fetched: date)
    }
}
