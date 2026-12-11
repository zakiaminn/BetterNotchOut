// Foundation provides URL, URLComponents and JSON decoding.
import Foundation
// NotchKit provides HTTPFetching and SettingValue.
import NotchKit

/// A regular trading session as the provider reports it.
struct TradingPeriod: Equatable, Sendable {
    /// When the session opens.
    let start: Date
    /// When it closes.
    let end: Date

    /// Whether a moment falls inside the session.
    /// - Parameter date: The moment.
    func contains(_ date: Date) -> Bool {
        // Open at the start, closed at the end.
        start <= date && date < end
    }
}

/// One ticker's price, the day's change and its intraday points (CAL-12).
struct StockQuote: Equatable, Sendable {
    /// The ticker, e.g. "AAPL".
    let symbol: String
    /// The company's short name, when the provider gives one.
    let name: String?
    /// The latest price.
    let price: Double
    /// Yesterday's close, which the change is measured from.
    let previousClose: Double?
    /// The ISO currency code, e.g. "USD", when known.
    let currency: String?
    /// Today's prices, oldest first, for the sparkline; empty when the provider has none.
    let points: [Double]
    /// The current or next regular session, when the provider reports it.
    let session: TradingPeriod?

    /// The change since yesterday's close, in the quote's currency.
    var change: Double? {
        // Only with a close to compare to.
        previousClose.map { price - $0 }
    }

    /// The change since yesterday's close, in percent.
    var changePercent: Double? {
        // Only with a non-zero close.
        guard let previousClose, previousClose != 0 else { return nil }
        // Relative change times 100.
        return (price - previousClose) / previousClose * 100
    }
}

/// Why a quote couldn't be had.
enum StockError: Error, Equatable, LocalizedError {
    /// The provider doesn't know the ticker.
    case notFound(String)
    /// Finnhub is chosen but no key is saved.
    case missingKey

    /// A short, user-facing description.
    var errorDescription: String? {
        // One line per case.
        switch self {
        // Unknown ticker.
        case .notFound(let symbol): String(localized: "No quote for \(symbol).", bundle: .module)
        // No key.
        case .missingKey: String(localized: "Add your Finnhub key in Settings → Stocks.", bundle: .module)
        }
    }
}

/// Fetches quotes. Providers are swappable because quote services change their terms (PRD R9);
/// every one goes through `HTTPFetching`, so tests answer with recorded fixtures.
protocol StockQuoteProviding: Sendable {
    /// The latest quote for a ticker.
    /// - Parameter symbol: The ticker, already normalized.
    func quote(for symbol: String) async throws -> StockQuote
}

/// Which provider the user picked (PRD §16 Q1).
enum StockProviderChoice: String, CaseIterable, Sendable, SettingValue {
    /// Yahoo Finance's public chart endpoint; no key.
    case yahoo
    /// Finnhub, with the user's own key from the Keychain.
    case finnhub
}

/// Yahoo Finance's keyless chart endpoint: the price, yesterday's close, today's 5-minute points
/// and the trading session, in one request per ticker.
struct YahooChartProvider: StockQuoteProviding {
    /// The host.
    static let host = "query1.finance.yahoo.com"

    /// Sends the requests.
    let fetcher: any HTTPFetching

    /// The chart URL for a ticker; "^GSPC" and other symbols are escaped in the path.
    /// - Parameter symbol: The ticker.
    static func url(for symbol: String) -> URL? {
        // Built from parts so the symbol is escaped.
        var components = URLComponents()
        // HTTPS.
        components.scheme = "https"
        // Yahoo's query host.
        components.host = host
        // The chart path with the ticker.
        components.path = "/v8/finance/chart/\(symbol)"
        // One day of 5-minute points.
        components.queryItems = [
            // Today.
            URLQueryItem(name: "range", value: "1d"),
            // Every five minutes.
            URLQueryItem(name: "interval", value: "5m"),
        ]
        // The full URL; URLComponents escapes "^" in the path, and this makes sure it stays escaped.
        return URL(string: (components.string ?? "").replacingOccurrences(of: "^", with: "%5E"))
    }

    /// Fetches and reads one ticker's chart.
    /// - Parameter symbol: The ticker.
    func quote(for symbol: String) async throws -> StockQuote {
        // The URL.
        guard let url = Self.url(for: symbol) else { throw StockError.notFound(symbol) }
        // Ask.
        let (data, response) = try await fetcher.data(for: URLRequest(url: url))
        // Yahoo answers 404 for unknown tickers.
        if response.statusCode == 404 { throw StockError.notFound(symbol) }
        // Anything else outside 2xx is an error.
        guard (200..<300).contains(response.statusCode) else { throw HTTPError.status(response.statusCode) }
        // Decode.
        let chart: YahooChartResponse
        // Turn decoder errors into a readable message.
        do {
            // The chart.
            chart = try JSONDecoder().decode(YahooChartResponse.self, from: data)
        } catch {
            // Wrap the decoder's message.
            throw HTTPError.unreadable(String(describing: error))
        }
        // The first result, or not found.
        guard let result = chart.chart.result?.first else { throw StockError.notFound(symbol) }
        // Read it.
        return try Self.quote(from: result, symbol: symbol)
    }

    /// Builds a quote from a chart result.
    /// - Parameters:
    ///   - result: The decoded result.
    ///   - symbol: The ticker asked for.
    static func quote(from result: YahooChartResponse.Result, symbol: String) throws -> StockQuote {
        // The meta block.
        let meta = result.meta
        // Today's closes, without the gaps Yahoo leaves as null.
        let points = (result.indicators?.quote?.first?.close ?? []).compactMap { $0 }
        // The market price, else the last point.
        guard let price = meta.regularMarketPrice ?? points.last else { throw StockError.notFound(symbol) }
        // The regular session, when given.
        let session = meta.currentTradingPeriod?.regular.map { period in
            // Unix seconds to dates.
            TradingPeriod(
                start: Date(timeIntervalSince1970: TimeInterval(period.start)),
                end: Date(timeIntervalSince1970: TimeInterval(period.end)))
        }
        // Put it together.
        return StockQuote(
            symbol: meta.symbol ?? symbol, name: meta.shortName ?? meta.longName, price: price,
            previousClose: meta.previousClose ?? meta.chartPreviousClose, currency: meta.currency, points: points,
            session: session)
    }
}

/// The parts of Yahoo's chart answer the card uses.
struct YahooChartResponse: Decodable {
    /// The envelope.
    struct Chart: Decodable {
        /// One result per ticker; null for unknown tickers.
        let result: [Result]?
    }

    /// One ticker's chart.
    struct Result: Decodable {
        /// Prices and session times.
        let meta: Meta
        /// The points' times, as Unix seconds.
        let timestamp: [Int]?
        /// The points.
        let indicators: Indicators?
    }

    /// Prices and session times.
    struct Meta: Decodable {
        /// The ticker.
        let symbol: String?
        /// The ISO currency code.
        let currency: String?
        /// The short company name.
        let shortName: String?
        /// The long company name.
        let longName: String?
        /// The latest price.
        let regularMarketPrice: Double?
        /// The close before the chart's range.
        let chartPreviousClose: Double?
        /// Yesterday's close.
        let previousClose: Double?
        /// The current or next sessions.
        let currentTradingPeriod: CurrentTradingPeriod?
    }

    /// Pre-market, regular and after-hours sessions.
    struct CurrentTradingPeriod: Decodable {
        /// The regular session.
        let regular: Period?
    }

    /// One session, as Unix seconds.
    struct Period: Decodable {
        /// Opens.
        let start: Int
        /// Closes.
        let end: Int
    }

    /// The point series.
    struct Indicators: Decodable {
        /// Open, high, low, close and volume columns.
        let quote: [Series]?
    }

    /// One set of columns.
    struct Series: Decodable {
        /// Closing prices; null where no trade happened.
        let close: [Double?]?
    }

    /// The envelope.
    let chart: Chart
}

/// Finnhub's quote endpoint with the user's own key (sent as a header, never in the URL). Gives
/// the price and yesterday's close; no intraday points on the free plan, so no sparkline.
struct FinnhubProvider: StockQuoteProviding {
    /// The quote endpoint.
    static let endpoint = "https://finnhub.io/api/v1/quote"
    /// The Keychain account the key is saved under.
    static let keyAccount = "stocks.finnhub"

    /// Sends the requests.
    let fetcher: any HTTPFetching
    /// The user's API key.
    let apiKey: String

    /// The quote URL for a ticker.
    /// - Parameter symbol: The ticker.
    static func url(for symbol: String) -> URL? {
        // The endpoint.
        var components = URLComponents(string: endpoint)
        // Just the ticker; the key goes in a header.
        components?.queryItems = [URLQueryItem(name: "symbol", value: symbol)]
        // The full URL.
        return components?.url
    }

    /// Fetches one ticker's quote.
    /// - Parameter symbol: The ticker.
    func quote(for symbol: String) async throws -> StockQuote {
        // The URL.
        guard let url = Self.url(for: symbol) else { throw StockError.notFound(symbol) }
        // The request.
        var request = URLRequest(url: url)
        // The key, kept out of URLs and logs.
        request.setValue(apiKey, forHTTPHeaderField: "X-Finnhub-Token")
        // Ask; a bad key answers 401.
        let answer = try await fetcher.json(FinnhubQuote.self, for: request)
        // Finnhub answers zeros for tickers it doesn't know.
        guard answer.current > 0 else { throw StockError.notFound(symbol) }
        // The quote, without points or session.
        return StockQuote(
            symbol: symbol, name: nil, price: answer.current,
            previousClose: (answer.previousClose ?? 0) > 0 ? answer.previousClose : nil, currency: nil, points: [],
            session: nil)
    }
}

/// Finnhub's quote answer.
struct FinnhubQuote: Decodable {
    /// The current price ("c").
    let current: Double
    /// Yesterday's close ("pc").
    let previousClose: Double?

    /// Finnhub's one- and two-letter names.
    enum CodingKeys: String, CodingKey {
        /// "c".
        case current = "c"
        /// "pc".
        case previousClose = "pc"
    }
}

/// Fetches a watchlist's quotes at once.
enum StockQuoteBatch {
    /// Every ticker's quote or error, fetched side by side.
    /// - Parameters:
    ///   - symbols: The tickers.
    ///   - provider: Where to ask.
    static func fetch(
        _ symbols: [String], from provider: any StockQuoteProviding
    ) async -> [String: Result<StockQuote, any Error>] {
        // One child task per ticker.
        await withTaskGroup(of: (String, Result<StockQuote, any Error>).self) { group in
            // Start them.
            for symbol in symbols {
                // Each asks on its own.
                group.addTask {
                    // The quote or the error.
                    do {
                        // Ask.
                        return (symbol, .success(try await provider.quote(for: symbol)))
                    } catch {
                        // Keep the error.
                        return (symbol, .failure(error))
                    }
                }
            }
            // Collect them.
            var results: [String: Result<StockQuote, any Error>] = [:]
            // As they finish.
            for await (symbol, result) in group {
                // Store by ticker.
                results[symbol] = result
            }
            // All of them.
            return results
        }
    }
}

/// Tickers as the user types them, cleaned up.
enum StockSymbol {
    /// The longest ticker accepted.
    static let maximumLength = 12
    /// Letters, digits and the punctuation tickers use: "BRK.B", "BRK-B", "^GSPC", "EURUSD=X".
    static let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-^=")

    /// The ticker in capitals, or nil when it has characters no ticker has.
    /// - Parameter text: What the user typed.
    static func normalized(_ text: String) -> String? {
        // Trim and capitalize.
        let symbol = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        // A real length.
        guard !symbol.isEmpty, symbol.count <= maximumLength else { return nil }
        // Only ticker characters.
        guard symbol.allSatisfy({ allowed.contains($0) }) else { return nil }
        // Clean.
        return symbol
    }
}
