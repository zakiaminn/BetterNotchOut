// Foundation provides Date, Decimal and formatting.
import Foundation
// NotchKit provides SettingKey.
import NotchKit

/// The Sales card's settings (HOME-06). API keys are never stored here: they live in the
/// Keychain (`SecretStoring`), and this list only says which stores have one.
enum SalesSettings {
    /// The stores the user saved an API key for, by raw value.
    static let stores = SettingKey<[String]>("sales.stores", default: [])
    /// The daily goal, in whole units of the store's currency (100 means $100.00).
    static let dailyGoal = SettingKey<Double>("sales.dailyGoal", default: 100)
    /// Whether a popup announces orders a refresh hasn't seen before.
    static let announceOrders = SettingKey<Bool>("sales.announceOrders", default: true)
}

/// A store the Sales card can read (PRD §16 Q2).
enum SalesStore: String, CaseIterable, Sendable {
    /// Stripe, through balance transactions.
    case stripe
    /// Lemon Squeezy, through its orders.
    case lemonSqueezy
    /// Gumroad, through its sales.
    case gumroad

    /// The store's name.
    var displayName: String {
        // Brand names, kept in the catalog so translators can adjust spacing or script.
        switch self {
        // Stripe.
        case .stripe: String(localized: "Stripe", bundle: .module)
        // Lemon Squeezy.
        case .lemonSqueezy: String(localized: "Lemon Squeezy", bundle: .module)
        // Gumroad.
        case .gumroad: String(localized: "Gumroad", bundle: .module)
        }
    }

    /// The Keychain account the store's API key is saved under.
    var keychainAccount: String {
        // One account per store.
        "sales.\(rawValue).apiKey"
    }

    /// The stores a saved list names, in a stable order, ignoring unknown names.
    /// - Parameter rawValues: The saved list.
    static func stores(in rawValues: [String]) -> [SalesStore] {
        // Keep the declaration order so the card reads the same every time.
        allCases.filter { rawValues.contains($0.rawValue) }
    }
}

/// One paid order from a store, as the card counts it.
struct SaleOrder: Equatable, Sendable, Identifiable {
    /// The store's own ID for it.
    var id: String
    /// Where it came from.
    var store: SalesStore
    /// The amount in the currency's smallest unit (cents for USD, yen for JPY).
    var amount: Int
    /// The ISO 4217 code, uppercased.
    var currency: String
    /// When it was placed.
    var created: Date
}

/// Today's sales in one currency, for the card.
struct SalesSummary: Equatable, Sendable {
    /// The currency shown: the one most of today's orders used.
    var currency: String
    /// The total of today's orders in that currency, in its smallest unit.
    var total: Int
    /// How many orders went into the total.
    var orderCount: Int
    /// Orders today in other currencies, which the total leaves out.
    var otherCurrencyOrders: Int

    /// Sums orders in the currency most of them used.
    /// - Parameters:
    ///   - orders: Today's orders.
    ///   - fallbackCurrency: The currency to show when there are none.
    static func make(orders: [SaleOrder], fallbackCurrency: String) -> SalesSummary {
        // Orders by currency.
        let byCurrency = Dictionary(grouping: orders, by: \.currency)
        // The most-used currency; ties go to the larger total, then alphabetical order.
        let currency =
            byCurrency.max { lhs, rhs in
                // Fewer orders loses.
                if lhs.value.count != rhs.value.count { return lhs.value.count < rhs.value.count }
                // Then the smaller total.
                let lhsTotal = lhs.value.reduce(0) { $0 + $1.amount }
                // The other total.
                let rhsTotal = rhs.value.reduce(0) { $0 + $1.amount }
                // Smaller loses.
                if lhsTotal != rhsTotal { return lhsTotal < rhsTotal }
                // Then the later code loses, so the choice is stable.
                return lhs.key > rhs.key
            }?.key ?? fallbackCurrency
        // That currency's orders.
        let counted = byCurrency[currency] ?? []
        // The summary.
        return SalesSummary(
            currency: currency, total: counted.reduce(0) { $0 + $1.amount }, orderCount: counted.count,
            otherCurrencyOrders: orders.count - counted.count)
    }
}

/// Money arithmetic and formatting in each currency's smallest unit.
enum SalesMoney {
    /// Currencies without a minor unit (Stripe's zero-decimal list).
    static let zeroDecimal: Set<String> = [
        "BIF", "CLP", "DJF", "GNF", "JPY", "KMF", "KRW", "MGA", "PYG", "RWF", "UGX", "VND", "VUV", "XAF", "XOF", "XPF",
    ]
    /// Currencies with three decimal places.
    static let threeDecimal: Set<String> = ["BHD", "JOD", "KWD", "OMR", "TND"]

    /// How many decimal places the currency's smallest unit is: 0 for yen, 2 for dollars.
    /// - Parameter currency: The ISO 4217 code.
    static func exponent(_ currency: String) -> Int {
        // The code in capitals.
        let code = currency.uppercased()
        // No minor unit.
        if zeroDecimal.contains(code) { return 0 }
        // Thousandths.
        if threeDecimal.contains(code) { return 3 }
        // Hundredths, the usual case.
        return 2
    }

    /// An amount in the smallest unit as a decimal in whole units: 1200 cents is 12.00.
    /// - Parameters:
    ///   - minor: The amount in the smallest unit.
    ///   - currency: The ISO 4217 code.
    static func decimal(minor: Int, currency: String) -> Decimal {
        // Divide by 10 to the exponent, exactly.
        Decimal(minor) / pow(Decimal(10), exponent(currency))
    }

    /// Whole units in the smallest unit, rounded: 12.5 dollars is 1250 cents.
    /// - Parameters:
    ///   - major: The amount in whole units.
    ///   - currency: The ISO 4217 code.
    static func minor(fromMajor major: Double, currency: String) -> Int {
        // Scale up and round to the nearest unit; negative goals count as none.
        Int((max(major, 0) * pow(10, Double(exponent(currency)))).rounded())
    }

    /// An amount as the locale writes money: "$12.00", "¥1,200".
    /// - Parameters:
    ///   - minor: The amount in the smallest unit.
    ///   - currency: The ISO 4217 code.
    ///   - locale: The formatting locale.
    static func format(minor: Int, currency: String, locale: Locale = .current) -> String {
        // The currency style for that code and locale.
        decimal(minor: minor, currency: currency).formatted(.currency(code: currency.uppercased()).locale(locale))
    }

    /// How far a total is toward a goal, 0…1; 0 when there's no goal.
    /// - Parameters:
    ///   - total: The total, in the smallest unit.
    ///   - goal: The goal, in the smallest unit.
    static func progress(total: Int, goal: Int) -> Double {
        // No goal, no progress.
        guard goal > 0 else { return 0 }
        // The fraction, never past full.
        return min(max(Double(total) / Double(goal), 0), 1)
    }
}

/// Remembers which orders each store has already shown, so only new ones are announced. The first
/// refresh of a store only records what's there, so turning the card on doesn't announce the
/// whole day.
struct SalesOrderTracker {
    /// The order IDs seen in each store's last refresh.
    private var seen: [SalesStore: Set<String>] = [:]

    /// The orders not seen before, and records the store's current orders.
    /// - Parameters:
    ///   - orders: The store's orders today.
    ///   - store: The store.
    mutating func newOrders(_ orders: [SaleOrder], from store: SalesStore) -> [SaleOrder] {
        // The IDs now.
        let ids = Set(orders.map(\.id))
        // Replacing the old set keeps memory to one day's orders.
        defer { seen[store] = ids }
        // The first look at this store announces nothing.
        guard let known = seen[store] else { return [] }
        // Only the unknown ones, in the store's order.
        return orders.filter { !known.contains($0.id) }
    }

    /// Forgets everything, so the next refresh only records again.
    mutating func reset() {
        // Nothing seen.
        seen = [:]
    }
}
