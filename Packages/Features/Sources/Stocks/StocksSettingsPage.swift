// Foundation provides UUID and number parsing.
import Foundation
// NotchKit provides the settings page and row types and the Keychain store.
import NotchKit
// SwiftUI provides the view types.
import SwiftUI

/// The Stocks page in Settings.
extension StocksFeature {
    /// The page: the switch, the watchlist, the provider, alerts, the ticker and logos.
    /// - Parameter context: What the page reads and changes.
    static func settingsPage(_ context: FeatureSettingsContext) -> SettingsPage? {
        // Shorthand.
        let settings = context.settings
        // The watchlist heading.
        let watchlist = String(localized: "Watchlist", bundle: .module)
        // The data heading.
        let data = String(localized: "Quotes", bundle: .module)
        // The alerts heading.
        let alerts = String(localized: "Price alerts", bundle: .module)
        // The notch heading.
        let notch = String(localized: "Beside the notch", bundle: .module)
        // The logos heading.
        let logos = String(localized: "Logos", bundle: .module)
        // The page.
        return SettingsPage(
            id: FeatureSettingsContext.pageID(for: id),
            title: displayName,
            systemImage: "chart.line.uptrend.xyaxis",
            order: FeatureSettingsPages.order,
            rows: [
                // The switch.
                context.enabledRow(),
                // The tickers.
                SettingsRow(
                    id: "symbols", title: String(localized: "Tickers", bundle: .module), section: watchlist,
                    keywords: ["ticker", "symbol", "watchlist", "stock", "add"]
                ) {
                    // Add, reorder and remove.
                    WatchlistEditor(settings: settings)
                },
                // The provider.
                SettingsRow(
                    id: "provider", title: String(localized: "Quotes from", bundle: .module), section: data,
                    keywords: ["provider", "yahoo", "finnhub", "api", "key", "data"]
                ) {
                    // A menu of two, with what's sent.
                    ChoicePickerRow(
                        settings: settings, key: StocksSettings.provider,
                        title: String(localized: "Quotes from", bundle: .module),
                        detail: String(
                            localized:
                                "Your tickers are sent to the provider you pick, every two minutes while the Stocks card is on screen or the ticker is showing, and never otherwise.",
                            bundle: .module),
                        choices: [
                            // Keyless.
                            SettingChoice(.yahoo, String(localized: "Yahoo Finance (no key)", bundle: .module)),
                            // With a key.
                            SettingChoice(.finnhub, String(localized: "Finnhub (your own key)", bundle: .module)),
                        ])
                },
                // The Finnhub key.
                SettingsRow(
                    id: "finnhubKey", title: String(localized: "Finnhub key", bundle: .module), section: data,
                    keywords: ["finnhub", "api", "key", "token"]
                ) {
                    // Saved to the Keychain.
                    FinnhubKeyRow(settings: settings, secrets: KeychainSecretStore())
                },
                // Alerts.
                SettingsRow(
                    id: "alerts", title: String(localized: "Price alerts", bundle: .module), section: alerts,
                    keywords: ["alert", "price", "above", "below", "notify", "popup"]
                ) {
                    // Add and remove.
                    PriceAlertEditor(settings: settings)
                },
                // The ticker.
                SettingsRow(
                    id: "ticker", title: String(localized: "Ticker beside the notch", bundle: .module), section: notch,
                    keywords: ["ticker", "notch", "live", "activity", "market"]
                ) {
                    // Toggle with explanation.
                    SettingToggleRow(
                        settings: settings, key: StocksSettings.ticker,
                        title: String(localized: "Ticker beside the notch", bundle: .module),
                        detail: String(
                            localized:
                                "Shows each ticker's change in turn while the market is open, and goes quiet when it's closed.",
                            bundle: .module))
                },
                // Logos.
                SettingsRow(
                    id: "logos", title: String(localized: "Company logos", bundle: .module), section: logos,
                    keywords: ["logo", "icon", "favicon", "company"]
                ) {
                    // Toggle plus the domain list.
                    VStack(alignment: .leading, spacing: 8) {
                        // The switch.
                        SettingToggleRow(
                            settings: settings, key: StocksSettings.logos,
                            title: String(localized: "Company logos", bundle: .module),
                            detail: String(
                                localized:
                                    "Each logo is the icon from the company's own website, which sees a request from your Mac.",
                                bundle: .module))
                        // Where each logo comes from.
                        LogoDomainEditor(settings: settings)
                    }
                },
            ])
    }
}

/// The watchlist: a field to add tickers and the list to reorder and remove them.
struct WatchlistEditor: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// What the user typed.
    @State private var entry = ""

    /// The field, then the list.
    var body: some View {
        // The tickers.
        let symbols = settings[StocksSettings.symbols]
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // Add a ticker.
            HStack {
                // What to add.
                TextField(text: $entry, prompt: Text("AAPL, MSFT, ^GSPC…", bundle: .module)) {
                    // The label.
                    Text("Add a ticker", bundle: .module)
                }
                // Return adds.
                .onSubmit { add() }
                // Add.
                Button {
                    // Add what's typed.
                    add()
                } label: {
                    // Label.
                    Text("Add", bundle: .module)
                }
                // Only valid tickers, and only while there's room.
                .disabled(StockSymbol.normalized(entry) == nil || symbols.count >= StocksSettings.maximumSymbols)
            }
            // The list.
            ForEach(Array(symbols.enumerated()), id: \.element) { index, symbol in
                // One ticker with its buttons.
                HStack {
                    // The ticker.
                    Text(symbol)
                        // Digits and letters line up.
                        .monospaced()
                    // Push the buttons right.
                    Spacer()
                    // Up.
                    Button {
                        // One place earlier.
                        move(index, by: -1)
                    } label: {
                        // An up chevron.
                        Image(systemName: "chevron.up")
                    }
                    // Borderless, like a list control.
                    .buttonStyle(.borderless)
                    // Not for the first.
                    .disabled(index == 0)
                    // Named for VoiceOver and the tooltip.
                    .help(Text("Move up", bundle: .module))
                    // Down.
                    Button {
                        // One place later.
                        move(index, by: 1)
                    } label: {
                        // A down chevron.
                        Image(systemName: "chevron.down")
                    }
                    // Borderless, like a list control.
                    .buttonStyle(.borderless)
                    // Not for the last.
                    .disabled(index == symbols.count - 1)
                    // Named for VoiceOver and the tooltip.
                    .help(Text("Move down", bundle: .module))
                    // Remove.
                    Button {
                        // Take it off.
                        remove(symbol)
                    } label: {
                        // A minus in a circle.
                        Image(systemName: "minus.circle")
                    }
                    // Borderless, like a list control.
                    .buttonStyle(.borderless)
                    // Named for VoiceOver and the tooltip.
                    .help(Text("Remove \(symbol)", bundle: .module))
                }
            }
            // How many fit.
            Text(
                "Up to \(StocksSettings.maximumSymbols) tickers. The card shows as many as fit its height.",
                bundle: .module
            )
            // Small.
            .font(.caption)
            // Dimmed.
            .foregroundStyle(.secondary)
        }
    }

    /// Adds the typed ticker to the end.
    private func add() {
        // The current list.
        var symbols = settings[StocksSettings.symbols]
        // A valid ticker, not already there, with room left.
        guard let symbol = StockSymbol.normalized(entry), !symbols.contains(symbol),
            symbols.count < StocksSettings.maximumSymbols
        else { return }
        // Append it.
        symbols.append(symbol)
        // Save.
        settings[StocksSettings.symbols] = symbols
        // Clear the field.
        entry = ""
    }

    /// Removes a ticker and its alerts.
    /// - Parameter symbol: The ticker.
    private func remove(_ symbol: String) {
        // The list without it.
        settings[StocksSettings.symbols] = settings[StocksSettings.symbols].filter { $0 != symbol }
        // Its alerts go too.
        let alerts = PriceAlertList.decode(settings[StocksSettings.alerts]).filter { $0.symbol != symbol }
        // Save them.
        settings[StocksSettings.alerts] = PriceAlertList.encode(alerts)
    }

    /// Moves a ticker one place up or down.
    /// - Parameters:
    ///   - index: Its place.
    ///   - offset: -1 for up, 1 for down.
    private func move(_ index: Int, by offset: Int) {
        // The current list.
        var symbols = settings[StocksSettings.symbols]
        // Where it goes.
        let target = index + offset
        // Both places must exist.
        guard symbols.indices.contains(index), symbols.indices.contains(target) else { return }
        // Swap them.
        symbols.swapAt(index, target)
        // Save.
        settings[StocksSettings.symbols] = symbols
    }
}

/// The Finnhub key: typed into a secure field and saved only in the Keychain.
struct FinnhubKeyRow: View {
    /// Typed preferences (to grey the row out unless Finnhub is chosen).
    let settings: SettingsStore
    /// The Keychain.
    let secrets: any SecretStoring
    /// What the user typed.
    @State private var entry = ""
    /// Whether a key is saved, read once when the row appears.
    @State private var hasKey = false

    /// The field, the buttons and the state.
    var body: some View {
        // A column.
        VStack(alignment: .leading, spacing: 6) {
            // The field and buttons.
            HStack {
                // Hidden as it's typed.
                SecureField(text: $entry, prompt: Text("Paste your key", bundle: .module)) {
                    // The label.
                    Text("Finnhub key", bundle: .module)
                }
                // Save.
                Button {
                    // Into the Keychain.
                    secrets.setSecret(
                        entry.trimmingCharacters(in: .whitespacesAndNewlines), for: FinnhubProvider.keyAccount)
                    // Clear the field.
                    entry = ""
                    // Read the state back.
                    hasKey = secrets.secret(for: FinnhubProvider.keyAccount) != nil
                } label: {
                    // Label.
                    Text("Save", bundle: .module)
                }
                // Needs something typed.
                .disabled(entry.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                // Remove.
                Button {
                    // Delete it from the Keychain.
                    secrets.setSecret(nil, for: FinnhubProvider.keyAccount)
                    // No key now.
                    hasKey = false
                } label: {
                    // Label.
                    Text("Remove", bundle: .module)
                }
                // Only when there's one.
                .disabled(!hasKey)
            }
            // The state and where to get a key.
            Text(
                hasKey
                    ? String(localized: "A key is saved in your Keychain.", bundle: .module)
                    : String(localized: "Get a free key at finnhub.io. It's kept in your Keychain.", bundle: .module)
            )
            // Small.
            .font(.caption)
            // Dimmed.
            .foregroundStyle(.secondary)
        }
        // Only matters when Finnhub is chosen.
        .disabled(settings[StocksSettings.provider] != .finnhub)
        // Read the Keychain once.
        .onAppear { hasKey = secrets.secret(for: FinnhubProvider.keyAccount) != nil }
    }
}

/// Price alerts: the list, and a form to add one for a ticker on the watchlist.
struct PriceAlertEditor: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// The ticker for a new alert.
    @State private var symbol = ""
    /// Above or below.
    @State private var direction = PriceAlert.Direction.above
    /// The price, as typed.
    @State private var priceText = ""

    /// The list, the form and a note.
    var body: some View {
        // The tickers.
        let symbols = settings[StocksSettings.symbols]
        // The alerts.
        let alerts = PriceAlertList.decode(settings[StocksSettings.alerts])
        // A column.
        VStack(alignment: .leading, spacing: 8) {
            // Each alert.
            ForEach(alerts) { alert in
                // Its text and a remove button.
                HStack {
                    // e.g. "AAPL above 350.00".
                    Text(description(of: alert))
                        // Digits line up.
                        .monospacedDigit()
                    // Push the button right.
                    Spacer()
                    // Remove.
                    Button {
                        // Take it off.
                        remove(alert)
                    } label: {
                        // A minus in a circle.
                        Image(systemName: "minus.circle")
                    }
                    // Borderless, like a list control.
                    .buttonStyle(.borderless)
                    // Named for VoiceOver and the tooltip.
                    .help(Text("Remove alert", bundle: .module))
                }
            }
            // The form.
            HStack {
                // The ticker.
                Picker(selection: $symbol) {
                    // One item per ticker.
                    ForEach(symbols, id: \.self) { symbol in
                        // Its name.
                        Text(symbol).tag(symbol)
                    }
                } label: {
                    // Hidden label for VoiceOver.
                    Text("Ticker", bundle: .module)
                }
                // Just the menu.
                .labelsHidden()
                // Narrow.
                .frame(width: 100)
                // Above or below.
                Picker(selection: $direction) {
                    // Above.
                    Text("above", bundle: .module).tag(PriceAlert.Direction.above)
                    // Below.
                    Text("below", bundle: .module).tag(PriceAlert.Direction.below)
                } label: {
                    // Hidden label for VoiceOver.
                    Text("Direction", bundle: .module)
                }
                // Side by side.
                .pickerStyle(.segmented)
                // Just the segments.
                .labelsHidden()
                // Narrow.
                .frame(width: 130)
                // The price.
                TextField(text: $priceText, prompt: Text("Price", bundle: .module)) {
                    // Hidden label for VoiceOver.
                    Text("Price", bundle: .module)
                }
                // Just the field.
                .labelsHidden()
                // Return adds.
                .onSubmit { add() }
                // Add.
                Button {
                    // Save it.
                    add()
                } label: {
                    // Label.
                    Text("Add", bundle: .module)
                }
                // Needs a ticker and a price.
                .disabled(!symbols.contains(symbol) || parsedPrice == nil)
            }
            // When alerts are checked.
            Text(
                "An alert pops up once each time the price crosses it. Prices are checked while the Stocks card is on screen or the ticker is showing.",
                bundle: .module
            )
            // Small.
            .font(.caption)
            // Dimmed.
            .foregroundStyle(.secondary)
            // Wrap freely.
            .fixedSize(horizontal: false, vertical: true)
        }
        // Pick the first ticker when the form has none.
        .onAppear { if !symbols.contains(symbol) { symbol = symbols.first ?? "" } }
        // And again when the watchlist changes under the form.
        .onChange(of: symbols) { if !symbols.contains(symbol) { symbol = symbols.first ?? "" } }
    }

    /// The typed price, when it's a positive number in the user's or the plain format.
    private var parsedPrice: Double? {
        // The trimmed text.
        let text = priceText.trimmingCharacters(in: .whitespaces)
        // The user's format ("1.234,5" in German), else a plain number.
        let value = (try? Double(text, format: .number)) ?? Double(text)
        // Only positive prices.
        guard let value, value > 0, value.isFinite else { return nil }
        // Valid.
        return value
    }

    /// "AAPL above 350.00".
    /// - Parameter alert: The alert.
    private func description(of alert: PriceAlert) -> String {
        // The formatted price.
        let price = StockFormat.price(alert.price)
        // Which way.
        switch alert.direction {
        // Above.
        case .above: return String(localized: "\(alert.symbol) above \(price)", bundle: .module)
        // Below.
        case .below: return String(localized: "\(alert.symbol) below \(price)", bundle: .module)
        }
    }

    /// Adds the alert in the form.
    private func add() {
        // A ticker on the list and a price.
        guard settings[StocksSettings.symbols].contains(symbol), let price = parsedPrice else { return }
        // The current alerts.
        var alerts = PriceAlertList.decode(settings[StocksSettings.alerts])
        // The new one.
        alerts.append(PriceAlert(id: UUID(), symbol: symbol, direction: direction, price: price))
        // Save.
        settings[StocksSettings.alerts] = PriceAlertList.encode(alerts)
        // Clear the price.
        priceText = ""
    }

    /// Removes an alert.
    /// - Parameter alert: The alert.
    private func remove(_ alert: PriceAlert) {
        // The alerts without it.
        let alerts = PriceAlertList.decode(settings[StocksSettings.alerts]).filter { $0.id != alert.id }
        // Save.
        settings[StocksSettings.alerts] = PriceAlertList.encode(alerts)
    }
}

/// Where each ticker's logo comes from: the built-in domain or one the user types.
struct LogoDomainEditor: View {
    /// Typed preferences.
    let settings: SettingsStore

    /// One field per ticker, while logos are on.
    var body: some View {
        // The tickers.
        let symbols = settings[StocksSettings.symbols]
        // Only while logos are on and there are tickers.
        if settings[StocksSettings.logos] && !symbols.isEmpty {
            // A column.
            VStack(alignment: .leading, spacing: 4) {
                // Each ticker.
                ForEach(symbols, id: \.self) { symbol in
                    // The ticker and its domain.
                    LogoDomainField(settings: settings, symbol: symbol)
                }
                // How it works.
                Text(
                    "Press Return to save. Leave a field empty to use the built-in website, if there is one.",
                    bundle: .module
                )
                // Small.
                .font(.caption)
                // Dimmed.
                .foregroundStyle(.secondary)
            }
        }
    }
}

/// One ticker's logo website. Saved on Return or when the field goes away, not on every key, so
/// half-typed domains are never fetched.
struct LogoDomainField: View {
    /// Typed preferences.
    let settings: SettingsStore
    /// The ticker.
    let symbol: String
    /// What the user typed.
    @State private var text = ""

    /// The ticker and its field.
    var body: some View {
        // Side by side.
        HStack {
            // The ticker.
            Text(symbol)
                // Letters line up.
                .monospaced()
                // A fixed column.
                .frame(width: 70, alignment: .leading)
            // The domain; the built-in one shows as the placeholder.
            TextField(text: $text, prompt: Text(StockLogos.knownDomains[symbol] ?? "company.com")) {
                // The label.
                Text("Website for \(symbol)", bundle: .module)
            }
            // Just the field.
            .labelsHidden()
            // Return saves.
            .onSubmit { save() }
        }
        // Start from the saved value.
        .onAppear { text = StockLogos.decodeDomains(settings[StocksSettings.logoDomains])[symbol] ?? "" }
        // Leaving the page saves too.
        .onDisappear { save() }
    }

    /// Saves the typed domain into the map; empty clears it.
    private func save() {
        // The latest map.
        var domains = StockLogos.decodeDomains(settings[StocksSettings.logoDomains])
        // The trimmed text.
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Empty clears it.
        domains[symbol] = value.isEmpty ? nil : value
        // Save; an unchanged value notifies nobody.
        settings[StocksSettings.logoDomains] = StockLogos.encodeDomains(domains)
    }
}
