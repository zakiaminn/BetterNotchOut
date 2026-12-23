// Foundation provides requests and JSON.
import Foundation
// NotchKit provides requests that can be tested.
import NotchKit

/// A company whose account the user can add with an API key.
enum UsageProvider: String, CaseIterable, Sendable {
    /// OpenAI.
    case openAI
    /// Anthropic.
    case anthropic
    /// OpenRouter.
    case openRouter
    /// DeepSeek.
    case deepSeek
    /// Moonshot AI, who make Kimi.
    case moonshot
    /// Mistral AI.
    case mistral
    /// Groq.
    case groq

    /// Its name; the same in every language.
    var displayName: String {
        // As they write it.
        switch self {
        // OpenAI.
        case .openAI: "OpenAI"
        // Anthropic.
        case .anthropic: "Anthropic"
        // OpenRouter.
        case .openRouter: "OpenRouter"
        // DeepSeek.
        case .deepSeek: "DeepSeek"
        // Moonshot.
        case .moonshot: "Moonshot (Kimi)"
        // Mistral.
        case .mistral: "Mistral"
        // Groq.
        case .groq: "Groq"
        }
    }

    /// Where its key is in the Keychain.
    var keychainAccount: String {
        // One each.
        "aiUsage.\(rawValue)"
    }

    /// The accounts among some saved names.
    /// - Parameter names: The names from the settings.
    static func accounts(in names: [String]) -> [UsageProvider] {
        // In our order, without unknown ones.
        allCases.filter { names.contains($0.rawValue) }
    }
}

/// What a company says about an account. Whatever it doesn't say is nil.
struct ProviderReport: Equatable, Sendable {
    /// Spent today; most companies count days in Greenwich time.
    var today: Double?
    /// Spent this month.
    var month: Double?
    /// The credit that's left.
    var left: Double?
    /// The most that may be spent, when the key has a limit.
    var limit: Double?
    /// The currency of all of them.
    var currency = "USD"

    /// Whether it says anything about money at all. Some keys only show that they work.
    var hasNumbers: Bool {
        // Any of them.
        today != nil || month != nil || left != nil
    }
}

/// Why an account couldn't be read.
enum ProviderError: Error, Equatable {
    /// The key was turned down.
    case rejected
    /// Too many requests; later is fine.
    case busy
    /// The company's server has a problem.
    case service(Int)
    /// The answer was something else than expected.
    case unreadable
    /// There was no answer.
    case offline

    /// What to tell the user.
    /// - Parameter provider: The company.
    func message(_ provider: UsageProvider) -> String {
        // Its name.
        let name = provider.displayName
        // By reason.
        return switch self {
        // The key.
        case .rejected: String(localized: "\(name) didn't accept this key.", bundle: .module)
        // Later.
        case .busy: String(localized: "\(name) is busy. It's asked again later.", bundle: .module)
        // Their side.
        case .service(let code): String(localized: "\(name) answered with error \(code).", bundle: .module)
        // Something else.
        case .unreadable: String(localized: "\(name)'s answer couldn't be read.", bundle: .module)
        // No answer.
        case .offline: String(localized: "\(name) couldn't be reached.", bundle: .module)
        }
    }
}

/// Asks companies what an account has spent. Each key goes to its own company only.
struct ProviderClient: Sendable {
    /// Sends the requests.
    let fetcher: any HTTPFetching
    /// The current time (fixed in tests).
    var now: @Sendable () -> Date = { Date() }

    /// How many pages of a report are read at most.
    private static let pages = 6

    /// Reads an account. Also how a new key is checked.
    /// - Parameters:
    ///   - provider: The company.
    ///   - key: The key.
    func report(for provider: UsageProvider, key: String) async throws(ProviderError) -> ProviderReport {
        // Each has its own way.
        switch provider {
        // Only an organization's admin key can see costs.
        case .openAI where key.hasPrefix("sk-admin"): return try await openAICosts(key)
        // The same.
        case .anthropic where key.hasPrefix("sk-ant-admin"): return try await anthropicCosts(key)
        // Any key.
        case .openRouter: return try await openRouterKey(key)
        // Any key.
        case .deepSeek: return try await deepSeekBalance(key)
        // Any key.
        case .moonshot: return try await moonshotBalance(key)
        // These only show that the key works.
        case .openAI: return try await check("https://api.openai.com/v1/models", bearer(key))
        // A plain key of Anthropic's.
        case .anthropic:
            // One model is enough.
            return try await check(
                "https://api.anthropic.com/v1/models?limit=1",
                ["x-api-key": key, "anthropic-version": ClaudeAPI.version])
        // No spending for normal accounts.
        case .mistral: return try await check("https://api.mistral.ai/v1/models", bearer(key))
        // No spending at all.
        case .groq: return try await check("https://api.groq.com/openai/v1/models", bearer(key))
        }
    }

    // MARK: Companies

    /// OpenAI's costs by day.
    /// - Parameter key: An admin key.
    private func openAICosts(_ key: String) async throws(ProviderError) -> ProviderReport {
        /// A page of days.
        struct Page: Decodable {
            /// The days.
            var data: [Bucket]
            /// Where the next page starts.
            var nextPage: String?
        }
        /// A day.
        struct Bucket: Decodable {
            /// When it starts, in seconds since 1970.
            var startTime: Double
            /// Its costs.
            var results: [Result]
        }
        /// A cost.
        struct Result: Decodable {
            /// How much.
            var amount: Amount?
        }
        /// An amount of money.
        struct Amount: Decodable {
            /// The number.
            var value: LenientNumber?
            /// "usd".
            var currency: String?
        }
        // The first of the month and today.
        let (month, today) = days()
        // The first page.
        var page: String?
        // Nothing yet.
        var report = ProviderReport(today: 0, month: 0)
        // Page after page.
        for _ in 0..<Self.pages {
            // From the first of the month.
            var address = "https://api.openai.com/v1/organization/costs?bucket_width=1d&limit=31"
            // In seconds.
            address += "&start_time=\(Int(month.timeIntervalSince1970))"
            // The next page.
            if let page { address += "&page=\(Self.escaped(page))" }
            // Asked.
            let answer: Page = try await get(address, bearer(key))
            // Each day.
            for bucket in answer.data {
                // Its costs together.
                let sum = bucket.results.reduce(0) { $0 + ($1.amount?.value?.value ?? 0) }
                // To the month.
                report.month = (report.month ?? 0) + sum
                // And today.
                if bucket.startTime >= today.timeIntervalSince1970 { report.today = (report.today ?? 0) + sum }
                // The currency.
                if let code = bucket.results.lazy.compactMap({ $0.amount?.currency }).first {
                    // In capitals.
                    report.currency = code.uppercased()
                }
            }
            // The last page.
            guard let next = answer.nextPage, !next.isEmpty else { break }
            // On to the next one.
            page = next
        }
        // Together.
        return report
    }

    /// Anthropic's costs by day.
    /// - Parameter key: An admin key.
    private func anthropicCosts(_ key: String) async throws(ProviderError) -> ProviderReport {
        /// A page of days.
        struct Page: Decodable {
            /// The days with costs.
            var data: [Row]
            /// Whether there's more.
            var hasMore: Bool?
            /// Where the next page starts.
            var nextPage: String?
        }
        /// A day.
        struct Row: Decodable {
            /// When it starts.
            var startingAt: String
            /// What it cost.
            var cost: Cost
        }
        /// A cost.
        struct Cost: Decodable {
            /// How much, in cents.
            var amount: LenientNumber
            /// "USD".
            var currency: String?
        }
        // The first of the month and today.
        let (month, today) = days()
        // Up to midnight tonight, which is never more than the 31 days that are allowed.
        let end = today.addingTimeInterval(86400)
        // The first page.
        var page: String?
        // Nothing yet.
        var report = ProviderReport(today: 0, month: 0)
        // Page after page.
        for _ in 0..<Self.pages {
            // From the first of the month.
            var address = "https://api.anthropic.com/v1/organizations/analytics/cost?time_bucket_width=1d&limit=100"
            // The span.
            address += "&starting_at=\(Self.text(month))&ending_at=\(Self.text(end))"
            // The next page.
            if let page { address += "&page=\(Self.escaped(page))" }
            // Asked; the report is still in beta.
            let answer: Page = try await get(
                address,
                [
                    "x-api-key": key, "anthropic-version": ClaudeAPI.version,
                    "anthropic-beta": "analytics-usage-cost-2026-08-24",
                ])
            // Each day.
            for row in answer.data {
                // Cents to dollars.
                let cost = row.cost.amount.value / 100
                // To the month.
                report.month = (report.month ?? 0) + cost
                // And today.
                if let start = LogTime.date(row.startingAt), start >= today {
                    report.today = (report.today ?? 0) + cost
                }
                // The currency.
                if let code = row.cost.currency { report.currency = code.uppercased() }
            }
            // The last page.
            guard answer.hasMore == true, let next = answer.nextPage else { break }
            // On to the next one.
            page = next
        }
        // Together.
        return report
    }

    /// What a key of OpenRouter's has spent, and its limit.
    /// - Parameter key: The key.
    private func openRouterKey(_ key: String) async throws(ProviderError) -> ProviderReport {
        /// The answer.
        struct Answer: Decodable {
            /// The key.
            var data: Info
        }
        /// What's known about the key.
        struct Info: Decodable {
            /// The most it may spend.
            var limit: Double?
            /// What's left of that.
            var limitRemaining: Double?
            /// Spent today.
            var usageDaily: Double?
            /// Spent this month.
            var usageMonthly: Double?
        }
        // Asked.
        let info = (try await get("https://openrouter.ai/api/v1/key", bearer(key)) as Answer).data
        // As it is.
        return ProviderReport(
            today: info.usageDaily, month: info.usageMonthly, left: info.limitRemaining, limit: info.limit)
    }

    /// DeepSeek's credit.
    /// - Parameter key: The key.
    private func deepSeekBalance(_ key: String) async throws(ProviderError) -> ProviderReport {
        /// The answer.
        struct Answer: Decodable {
            /// The credit in each currency.
            var balanceInfos: [Balance]
        }
        /// The credit in one currency.
        struct Balance: Decodable {
            /// "USD" or "CNY".
            var currency: String
            /// How much.
            var totalBalance: LenientNumber
        }
        // Asked.
        let balances = (try await get("https://api.deepseek.com/user/balance", bearer(key)) as Answer).balanceInfos
        // The one with money in it, or dollars, or any.
        let balance =
            balances.first { $0.totalBalance.value > 0 } ?? balances.first { $0.currency == "USD" } ?? balances.first
        // None at all.
        guard let balance else { throw .unreadable }
        // As it is.
        return ProviderReport(left: balance.totalBalance.value, currency: balance.currency)
    }

    /// Moonshot's credit.
    /// - Parameter key: The key.
    private func moonshotBalance(_ key: String) async throws(ProviderError) -> ProviderReport {
        /// The answer.
        struct Answer: Decodable {
            /// The account.
            var data: Balance
        }
        /// The credit.
        struct Balance: Decodable {
            /// How much, in dollars.
            var availableBalance: LenientNumber
        }
        // Asked.
        let answer: Answer = try await get("https://api.moonshot.ai/v1/users/me/balance", bearer(key))
        // As it is.
        return ProviderReport(left: answer.data.availableBalance.value)
    }

    /// Checks a key by asking for something harmless.
    /// - Parameters:
    ///   - address: What to ask for.
    ///   - headers: With the key.
    private func check(_ address: String, _ headers: [String: String]) async throws(ProviderError) -> ProviderReport {
        // The answer itself doesn't matter.
        _ = try await data(address, headers)
        // It works, and says nothing about money.
        return ProviderReport()
    }

    // MARK: Requests

    /// Asks and reads the JSON.
    /// - Parameters:
    ///   - address: What to ask for.
    ///   - headers: With the key.
    private func get<Value: Decodable>(
        _ address: String, _ headers: [String: String]
    ) async throws(ProviderError) -> Value {
        // The answer.
        let data = try await data(address, headers)
        // Reads JSON.
        let decoder = JSONDecoder()
        // They all write "next_page".
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // As expected, or not.
        do { return try decoder.decode(Value.self, from: data) } catch { throw .unreadable }
    }

    /// Asks.
    /// - Parameters:
    ///   - address: What to ask for.
    ///   - headers: With the key.
    private func data(_ address: String, _ headers: [String: String]) async throws(ProviderError) -> Data {
        // Always valid.
        guard let url = URL(string: address) else { throw .unreadable }
        // A plain request.
        var request = URLRequest(url: url)
        // The key goes into a header, never into the address.
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        // The answer.
        let answer: (Data, HTTPURLResponse)
        // Or none.
        do { answer = try await fetcher.data(for: request) } catch { throw .offline }
        // By its status.
        switch answer.1.statusCode {
        // Fine.
        case 200..<300: return answer.0
        // The key.
        case 401, 403: throw .rejected
        // Too often.
        case 429: throw .busy
        // Anything else.
        case let code: throw .service(code)
        }
    }

    /// The header most companies want.
    /// - Parameter key: The key.
    private func bearer(_ key: String) -> [String: String] {
        // As everywhere.
        ["Authorization": "Bearer \(key)"]
    }

    /// The start of this month and of today in Greenwich, where the companies count.
    private func days() -> (month: Date, today: Date) {
        // Their calendar.
        var calendar = Calendar(identifier: .gregorian)
        // Their time.
        calendar.timeZone = .gmt
        // Midnight.
        let today = calendar.startOfDay(for: now())
        // The first.
        return (calendar.dateInterval(of: .month, for: today)?.start ?? today, today)
    }

    /// A time as the companies write it.
    /// - Parameter date: The time.
    private static func text(_ date: Date) -> String {
        // "2026-12-01T00:00:00Z".
        date.formatted(.iso8601)
    }

    /// A page's name, safe to put into an address.
    /// - Parameter text: The name.
    private static func escaped(_ text: String) -> String {
        // Only letters and digits stay.
        text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    }
}

/// A number that some companies write as text.
struct LenientNumber: Decodable, Equatable {
    /// The number.
    var value: Double

    /// Reads either.
    /// - Parameter decoder: The JSON.
    init(from decoder: any Decoder) throws {
        // One value.
        let container = try decoder.singleValueContainer()
        // A number.
        if let number = try? container.decode(Double.self) {
            // As it is.
            value = number
        } else if let number = Double(try container.decode(String.self)) {
            // From text.
            value = number
        } else {
            // Neither.
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "not a number")
        }
    }
}
