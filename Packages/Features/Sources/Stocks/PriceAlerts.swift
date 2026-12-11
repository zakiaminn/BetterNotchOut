// Foundation provides UUID and JSON coding.
import Foundation

/// A price the user wants to hear about: a ticker going above or below it (CAL-12).
struct PriceAlert: Codable, Hashable, Sendable, Identifiable {
    /// Which way the price has to cross.
    enum Direction: String, Codable, Sendable, CaseIterable {
        /// Rising to the price or above.
        case above
        /// Falling to the price or below.
        case below
    }

    /// Stable key, so the tracker remembers each alert's side.
    let id: UUID
    /// The ticker.
    let symbol: String
    /// Above or below.
    let direction: Direction
    /// The price.
    let price: Double

    /// Whether a price is on the alert's side of its price.
    /// - Parameter price: The latest price.
    func isMet(by price: Double) -> Bool {
        // Pick by direction.
        switch direction {
        // At or above.
        case .above: price >= self.price
        // At or below.
        case .below: price <= self.price
        }
    }
}

/// Reads and writes the alert list, which is saved as JSON in one setting.
enum PriceAlertList {
    /// The alerts; an empty or unreadable value is an empty list.
    /// - Parameter json: The saved JSON.
    static func decode(_ json: String) -> [PriceAlert] {
        // Nothing saved yet.
        guard !json.isEmpty else { return [] }
        // A damaged value reads as no alerts rather than failing.
        return (try? JSONDecoder().decode([PriceAlert].self, from: Data(json.utf8))) ?? []
    }

    /// The alerts as JSON, for saving.
    /// - Parameter alerts: The alerts.
    static func encode(_ alerts: [PriceAlert]) -> String {
        // Encode; a failure (which plain values can't cause) saves an empty list.
        guard let data = try? JSONEncoder().encode(alerts) else { return "" }
        // JSON is UTF-8 text.
        return String(decoding: data, as: UTF8.self)
    }
}

/// Remembers which side of its price each alert was on, so an alert fires once per crossing: when
/// the price moves onto its side, not while it stays there. The first price seen for an alert only
/// records the side, because nothing crossed yet.
struct AlertTracker {
    /// Whether each alert's condition held at the last price, by alert.
    private(set) var wasMet: [UUID: Bool] = [:]

    /// Checks new prices and returns the alerts that just crossed.
    /// - Parameters:
    ///   - alerts: Every saved alert.
    ///   - prices: The latest price by ticker; tickers without a price are skipped.
    mutating func check(_ alerts: [PriceAlert], prices: [String: Double]) -> [PriceAlert] {
        // The alerts to announce.
        var fired: [PriceAlert] = []
        // Each alert.
        for alert in alerts {
            // Skipped until its ticker has a price.
            guard let price = prices[alert.symbol] else { continue }
            // Whether it holds now.
            let isMet = alert.isMet(by: price)
            // It didn't before and does now: a crossing.
            if wasMet[alert.id] == false && isMet { fired.append(alert) }
            // Remember the side.
            wasMet[alert.id] = isMet
        }
        // The IDs still saved.
        let ids = Set(alerts.map(\.id))
        // Forget deleted alerts.
        wasMet = wasMet.filter { ids.contains($0.key) }
        // The crossings.
        return fired
    }
}
