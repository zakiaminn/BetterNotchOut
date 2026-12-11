// CoreGraphics provides CGPoint and CGRect.
import CoreGraphics
// Foundation provides number formatting.
import Foundation
// NotchKit provides SettingKey and HomeCardSpan.
import NotchKit

/// Stocks settings (CAL-12).
enum StocksSettings {
    /// The watchlist's tickers, in order.
    static let symbols = SettingKey<[String]>("stocks.symbols", default: [])
    /// The most tickers on the watchlist.
    static let maximumSymbols = 20
    /// Which provider quotes come from.
    static let provider = SettingKey<StockProviderChoice>("stocks.provider", default: .yahoo)
    /// Price alerts, as JSON (`PriceAlertList`).
    static let alerts = SettingKey<String>("stocks.alerts", default: "")
    /// Cycle the watchlist beside the notch while the market is open.
    static let ticker = SettingKey<Bool>("stocks.ticker", default: false)
    /// Show company logos, fetched from each company's own website.
    static let logos = SettingKey<Bool>("stocks.logos", default: false)
    /// Logo domains the user typed, by ticker, as JSON.
    static let logoDomains = SettingKey<String>("stocks.logoDomains", default: "")
    /// Seconds between refreshes while the card shows or the ticker runs (PRD rule 4).
    static let refreshInterval: TimeInterval = 120
    /// Seconds each ticker stays beside the notch before the next one.
    static let tickerInterval: TimeInterval = 8
}

/// Text and shapes for the Stocks card. Pure, so the rules are tested.
enum StockFormat {
    /// A price with two decimals, or four under one unit (penny stocks, currencies).
    /// - Parameters:
    ///   - price: The price.
    ///   - locale: The locale for digits and separators.
    static func price(_ price: Double, locale: Locale = .autoupdatingCurrent) -> String {
        // More decimals for small prices.
        let decimals = abs(price) < 1 ? 4 : 2
        // Grouped digits, fixed decimals.
        return price.formatted(.number.precision(.fractionLength(decimals)).locale(locale))
    }

    /// The day's change in percent with its sign, e.g. "+1.23%" or "-3.08%"; "–" when unknown.
    /// - Parameters:
    ///   - percent: The change in percent.
    ///   - locale: The locale for digits.
    static func percent(_ percent: Double?, locale: Locale = .autoupdatingCurrent) -> String {
        // Unknown without yesterday's close.
        guard let percent, percent.isFinite else { return "–" }
        // As a fraction, two decimals, a sign unless zero.
        return (percent / 100).formatted(
            .percent.precision(.fractionLength(2)).sign(strategy: .always(includingZero: false)).locale(locale))
    }

    /// How many tickers a card of a size lists: two per grid row.
    /// - Parameter span: The card's size.
    static func visibleCount(for span: HomeCardSpan) -> Int {
        // Two rows of text fit in each grid row.
        span.rows * 2
    }

    /// The sparkline's points scaled into a rectangle, oldest on the left; the range includes
    /// yesterday's close so the dashed baseline fits too. Fewer than two points draw nothing.
    /// - Parameters:
    ///   - points: The prices, oldest first.
    ///   - baseline: Yesterday's close, if any.
    ///   - rect: Where to draw.
    static func sparkline(_ points: [Double], baseline: Double?, in rect: CGRect) -> [CGPoint] {
        // A line needs two points.
        guard points.count >= 2 else { return [] }
        // Everything that must fit.
        let values = points + (baseline.map { [$0] } ?? [])
        // The bottom of the range.
        let low = values.min() ?? 0
        // The top of the range.
        let high = values.max() ?? 0
        // A flat day draws through the middle.
        let span = high - low
        // The horizontal step between points.
        let step = rect.width / CGFloat(points.count - 1)
        // Each point.
        return points.enumerated().map { index, value in
            // 0 at the bottom, 1 at the top; 0.5 when flat.
            let fraction = span > 0 ? (value - low) / span : 0.5
            // Left to right, top-down coordinates.
            return CGPoint(x: rect.minX + CGFloat(index) * step, y: rect.maxY - CGFloat(fraction) * rect.height)
        }
    }

    /// Where the baseline sits in the sparkline's rectangle, if it's drawn.
    /// - Parameters:
    ///   - points: The prices, oldest first.
    ///   - baseline: Yesterday's close.
    ///   - rect: Where to draw.
    static func baselineY(_ points: [Double], baseline: Double?, in rect: CGRect) -> CGFloat? {
        // Only with a line and a close.
        guard points.count >= 2, let baseline else { return nil }
        // The same range as the line.
        let values = points + [baseline]
        // The bottom.
        let low = values.min() ?? 0
        // The top.
        let high = values.max() ?? 0
        // The range.
        let span = high - low
        // 0 at the bottom, 1 at the top.
        let fraction = span > 0 ? (baseline - low) / span : 0.5
        // Top-down coordinates.
        return rect.maxY - CGFloat(fraction) * rect.height
    }
}
