// AppKit provides NSImage.
import AppKit
// NotchKit provides HomeCardSpan and SettingsStore.
import NotchKit
// NotchUI provides the island theme.
import NotchUI
// SwiftUI provides the view types.
import SwiftUI

/// The Stocks card: one line per ticker, as many as fit its height.
struct StocksCardView: View {
    /// The quotes and logos.
    let model: StocksModel
    /// Typed preferences (the watchlist and the logo switch).
    let settings: SettingsStore
    /// The card's size on the Home grid.
    let span: HomeCardSpan
    /// Told when the card comes on screen (true) and goes away (false), which is when quotes refresh.
    let onVisibility: @MainActor (Bool) -> Void

    /// The rows or a hint, plus the visibility reports.
    var body: some View {
        // What to show.
        content
            // Fill the card from the top.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            // On screen: quotes refresh.
            .onAppear { onVisibility(true) }
            // Off screen: they stop.
            .onDisappear { onVisibility(false) }
    }

    /// The watchlist's rows, or a hint.
    @ViewBuilder private var content: some View {
        // The watchlist.
        let symbols = settings[StocksSettings.symbols]
        // Whether logos are wanted.
        let showsLogos = settings[StocksSettings.logos]
        // Pick by state.
        if symbols.isEmpty {
            // Nothing to show yet.
            StocksHintView(text: String(localized: "Click to add tickers in Settings.", bundle: .texts))
                // There.
                .opensSettings(at: StocksFeature.settingsPlace("symbols"))
        } else if let problem = model.problem, model.quotes.isEmpty {
            // No key, nothing older to show.
            StocksHintView(text: problem)
        } else {
            // One line per ticker that fits.
            VStack(spacing: 4) {
                // The first few tickers.
                ForEach(Array(symbols.prefix(StockFormat.visibleCount(for: span))), id: \.self) { symbol in
                    // One line.
                    StockRow(
                        symbol: symbol, quote: model.quotes[symbol], failed: model.errors[symbol] != nil,
                        logo: showsLogos ? model.logos[symbol] : nil, isWide: span.columns >= 2)
                }
                // Rows sit at the top.
                Spacer(minLength: 0)
            }
        }
    }
}

/// One ticker: logo, symbol, sparkline, price and change. The narrow card keeps the symbol and
/// the change.
struct StockRow: View {
    /// The ticker.
    let symbol: String
    /// Its quote, once fetched.
    let quote: StockQuote?
    /// Whether its last request failed.
    let failed: Bool
    /// Its logo, when the user opted in and it was found.
    let logo: NSImage?
    /// Whether the card is wide enough for the sparkline and the price.
    let isWide: Bool
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// One line.
    var body: some View {
        // Left to right.
        HStack(spacing: 6) {
            // The logo.
            if let logo {
                // Small and rounded.
                Image(nsImage: logo)
                    // Fit the square.
                    .resizable()
                    // Keep its shape.
                    .aspectRatio(contentMode: .fit)
                    // Small.
                    .frame(width: 14, height: 14)
                    // Rounded corners.
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    // Decoration; the symbol names the company.
                    .accessibilityHidden(true)
            }
            // The ticker.
            Text(symbol)
                // Small and bold.
                .font(theme.font(.caption).weight(.semibold))
                // White.
                .foregroundStyle(theme.primary)
                // One line.
                .lineLimit(1)
            // Push the numbers right.
            Spacer(minLength: 4)
            // The day's line, on wide cards.
            if isWide, let quote, quote.points.count >= 2 {
                // The sparkline.
                SparklineView(points: quote.points, baseline: quote.previousClose, color: changeColor)
                    // A small strip.
                    .frame(width: 56, height: 16)
            }
            // The price, on wide cards.
            if isWide {
                // The price, or a dash before the first answer.
                Text(quote.map { StockFormat.price($0.price) } ?? "–")
                    // Small.
                    .font(theme.font(.caption))
                    // White.
                    .foregroundStyle(theme.primary)
                    // Room for "1,234.56".
                    .frame(minWidth: 52, alignment: .trailing)
            }
            // The change, or a warning when the last request failed with nothing older.
            if failed && quote == nil {
                // A small warning.
                Image(systemName: "exclamationmark.triangle")
                    // Small.
                    .font(theme.font(.caption))
                    // Dimmed.
                    .foregroundStyle(theme.secondary)
            } else {
                // "+1.23%".
                Text(StockFormat.percent(quote?.changePercent))
                    // Small.
                    .font(theme.font(.caption))
                    // Green up, red down.
                    .foregroundStyle(changeColor)
                    // Room for "-10.00%".
                    .frame(minWidth: 50, alignment: .trailing)
            }
        }
        // Digits don't jump between refreshes.
        .monospacedDigit()
        // One element for VoiceOver.
        .accessibilityElement(children: .ignore)
        // e.g. "AAPL, 341.43, -3.08%".
        .accessibilityLabel(Text(spokenText))
    }

    /// Green for up, red for down, plain for flat, unknown or monochrome.
    private var changeColor: Color {
        // The change.
        guard let change = quote?.change, change != 0, !theme.monochrome else { return theme.secondary }
        // Up or down.
        return change > 0 ? .green : .red
    }

    /// The row read as one phrase.
    private var spokenText: String {
        // The ticker and, once known, the price and change.
        guard let quote else { return symbol }
        // Comma-separated.
        return [symbol, StockFormat.price(quote.price), StockFormat.percent(quote.changePercent)].joined(
            separator: ", ")
    }
}

/// A day's prices as a thin line, with yesterday's close as a faint dashed line. Still: it draws
/// once per refresh, never animates.
struct SparklineView: View {
    /// The prices, oldest first.
    let points: [Double]
    /// Yesterday's close, if known.
    let baseline: Double?
    /// The line's color.
    let color: Color
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The two lines.
    var body: some View {
        // The size decides the scale.
        GeometryReader { proxy in
            // The drawing area.
            let rect = CGRect(origin: .zero, size: proxy.size)
            // Both lines on top of each other.
            ZStack {
                // Yesterday's close.
                if let y = StockFormat.baselineY(points, baseline: baseline, in: rect) {
                    // A horizontal line.
                    Path { path in
                        // From the left edge.
                        path.move(to: CGPoint(x: rect.minX, y: y))
                        // To the right edge.
                        path.addLine(to: CGPoint(x: rect.maxX, y: y))
                    }
                    // Faint and dashed.
                    .stroke(theme.subtle, style: StrokeStyle(lineWidth: 0.5, dash: [2, 2]))
                }
                // The day's prices.
                Path { path in
                    // The scaled points.
                    let scaled = StockFormat.sparkline(points, baseline: baseline, in: rect)
                    // Through every point.
                    path.addLines(scaled)
                }
                // A thin rounded line.
                .stroke(color, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
            }
        }
        // Decoration; the row reads the numbers.
        .accessibilityHidden(true)
    }
}

/// A line of text centered on the card.
struct StocksHintView: View {
    /// The text.
    let text: String
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Symbol over text.
    var body: some View {
        // A column.
        VStack(spacing: 4) {
            // A chart symbol.
            Image(systemName: "chart.line.uptrend.xyaxis")
                // Body size.
                .font(theme.font(.body))
            // The text.
            Text(text)
                // Small.
                .font(theme.font(.caption))
                // Centered lines.
                .multilineTextAlignment(.center)
        }
        // Dimmed.
        .foregroundStyle(theme.secondary)
        // Fill the card, centered.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The ticker's left wing: the symbol showing now.
struct StockTickerLeading: View {
    /// The quotes and the current position.
    let model: StocksModel
    /// Typed preferences (the watchlist).
    let settings: SettingsStore
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The symbol, toward the outer edge.
    var body: some View {
        // The ticker shown now.
        Text(model.tickerSymbol(in: settings[StocksSettings.symbols]) ?? "")
            // Pill text.
            .font(theme.font(.pill))
            // White.
            .foregroundStyle(theme.primary)
            // One line; shrink a little before cutting off.
            .lineLimit(1)
            // Allow a small shrink.
            .minimumScaleFactor(0.7)
            // Toward the outer edge.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            // Inset from the edge.
            .padding(.leading, 10)
    }
}

/// The ticker's right wing: the change of the symbol showing now.
struct StockTickerTrailing: View {
    /// The quotes and the current position.
    let model: StocksModel
    /// Typed preferences (the watchlist).
    let settings: SettingsStore
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// The change, toward the outer edge.
    var body: some View {
        // The ticker shown now.
        let symbol = model.tickerSymbol(in: settings[StocksSettings.symbols])
        // Its quote.
        let quote = symbol.flatMap { model.quotes[$0] }
        // "+1.23%".
        Text(StockFormat.percent(quote?.changePercent))
            // Pill text.
            .font(theme.font(.pill))
            // Green up, red down.
            .foregroundStyle(StockTicker.color(for: quote, theme: theme))
            // Digits don't jump.
            .monospacedDigit()
            // One line; shrink a little before cutting off.
            .lineLimit(1)
            // Allow a small shrink.
            .minimumScaleFactor(0.7)
            // Toward the outer edge.
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
            // Inset from the edge.
            .padding(.trailing, 10)
            // Read with the symbol.
            .accessibilityLabel(Text([symbol ?? "", StockFormat.percent(quote?.changePercent)].joined(separator: " ")))
    }
}

/// The ticker in one wing when another activity shares the island: the symbol and an arrow.
struct StockTickerMinimal: View {
    /// The quotes and the current position.
    let model: StocksModel
    /// Typed preferences (the watchlist).
    let settings: SettingsStore
    /// The island's look.
    @Environment(\.islandTheme) private var theme

    /// Symbol and arrow, centered.
    var body: some View {
        // The ticker shown now.
        let symbol = model.tickerSymbol(in: settings[StocksSettings.symbols])
        // Its quote.
        let quote = symbol.flatMap { model.quotes[$0] }
        // Side by side.
        HStack(spacing: 2) {
            // The symbol.
            Text(symbol ?? "")
                // Pill text.
                .font(theme.font(.pill))
                // White.
                .foregroundStyle(theme.primary)
                // One line.
                .lineLimit(1)
                // Shrink before cutting off.
                .minimumScaleFactor(0.6)
            // Up or down.
            Image(systemName: (quote?.change ?? 0) < 0 ? "arrowtriangle.down.fill" : "arrowtriangle.up.fill")
                // Tiny.
                .font(.system(size: 6))
                // Green up, red down.
                .foregroundStyle(StockTicker.color(for: quote, theme: theme))
        }
        // Centered.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Shared helpers for the ticker's wings.
enum StockTicker {
    /// Green for up, red for down, white for flat, unknown or monochrome.
    /// - Parameters:
    ///   - quote: The quote, if any.
    ///   - theme: The island's look.
    static func color(for quote: StockQuote?, theme: IslandTheme) -> Color {
        // The change.
        guard let change = quote?.change, change != 0, !theme.monochrome else { return theme.primary }
        // Up or down.
        return change > 0 ? .green : .red
    }
}
