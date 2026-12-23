// Foundation provides dates.
import Foundation
// NotchKit provides the services.
import NotchKit
// The test framework.
import Testing

// The code under test.
@testable import AIUsage

/// Totals, limits, accounts and the feature itself.
@Suite("AI usage")
@MainActor
struct AIUsageTests {
    /// A calendar in Greenwich.
    static let calendar: Calendar = {
        // Weeks don't matter.
        var calendar = Calendar(identifier: .gregorian)
        // Greenwich.
        calendar.timeZone = .gmt
        // Ready.
        return calendar
    }()

    /// Tokens at a time.
    /// - Parameters:
    ///   - days: How many days ago.
    ///   - hour: The hour.
    ///   - output: A million tokens written cost 20 dollars with this model.
    ///   - project: The folder.
    static func record(_ days: Int, hour: Double, output: Int, project: String = "/a/app") -> UsageRecord {
        // Midnight of December 20.
        let midnight = LogHome.noon.addingTimeInterval(-43200)
        // That day.
        let time = midnight.addingTimeInterval(Double(-days) * 86400 + hour * 3600)
        // One slot.
        return UsageRecord(
            slot: UsageSlot(time: time, tool: .claudeCode, project: project, model: "claude-opus-5-6"),
            tokens: TokenCounts(output: output))
    }

    /// Prices of a few models.
    @Test("Prices follow the model, the prompt and the speed")
    func prices() throws {
        // A million of each.
        let tokens = TokenCounts(input: 1_000_000, output: 1_000_000, cacheRead: 1_000_000)
        // Opus: 4 + 20 + 0.20.
        let opus = try #require(ModelPrices.cost(of: tokens, model: "claude-opus-5-6", at: LogHome.noon))
        // To the cent.
        #expect(abs(opus - 24.2) < 0.001)
        // A dated name is the same model.
        #expect(ModelPrices.cost(of: tokens, model: "claude-opus-5-6-20261101", at: LogHome.noon) == opus)
        // Twice as fast costs twice as much.
        #expect(ModelPrices.cost(of: tokens, model: "claude-opus-5-6#fast", at: LogHome.noon) == opus * 2)
        // Nobody knows this one.
        #expect(ModelPrices.cost(of: tokens, model: "my-own-model", at: LogHome.noon) == nil)
    }

    /// The totals of a day, and what today will come to.
    @Test("Today, a normal day and the forecast")
    func summary() throws {
        // Four days: 20 dollars each, half of it before noon; today 20 dollars before noon already.
        let records =
            (1...4).flatMap { [Self.record($0, hour: 9, output: 500_000), Self.record($0, hour: 18, output: 500_000)] }
            + [Self.record(0, hour: 9, output: 1_000_000, project: "/b/site")]
        // At noon.
        let summary = UsageSummary.make(
            records: records, period: .week, now: LogHome.noon, calendar: Self.calendar)
        // Spent.
        #expect(abs(summary.today - 20) < 0.001)
        // Normal.
        #expect(abs(try #require(summary.usual) - 20) < 0.001)
        // Twice as fast as usual: the rest of the day costs twice as much, too.
        #expect(abs(try #require(summary.forecast) - 40) < 0.001)
        // The most expensive project first.
        #expect(summary.projects.map(\.id) == ["/a/app", "/b/site"])
        // Two weeks of bars, today last.
        #expect(summary.days.count == 14 && abs((summary.days.last?.cost ?? 0) - 20) < 0.001)
        // Only today.
        let today = UsageSummary.make(records: records, period: .today, now: LogHome.noon, calendar: Self.calendar)
        // One project.
        #expect(today.projects.map(\.id) == ["/b/site"])
        // One day says nothing about normal ones.
        let first = UsageSummary.make(records: [records[8]], now: LogHome.noon, calendar: Self.calendar)
        // No forecast.
        #expect(first.usual == nil && first.forecast == nil)
    }

    /// Names of folders.
    @Test("Project names, told apart or hidden")
    func projectNames() {
        // Two with the same name.
        let folders = ["/a/app", "/b/app", "/c/site", ""]
        // With the folder above.
        #expect(
            UsageListColumn.projectNames(folders, hidden: false)
                == ["/a/app": "a/app", "/b/app": "b/app", "/c/site": "site", "": "Unknown project"])
        // Only numbers.
        #expect(
            UsageListColumn.projectNames(folders, hidden: true)
                == ["/a/app": "Project 1", "/b/app": "Project 2", "/c/site": "Project 3", "": "Unknown project"])
    }

    /// Every warning comes once.
    @Test("A limit runs low, runs out and starts again, each said once")
    func limits() {
        // Nothing said yet.
        var watch = LimitWatch()
        /// A limit with a share used.
        func limit(_ used: Double) -> [UsageLimit] { [UsageLimit(id: "x", name: "X", short: "X", used: used)] }
        // Fine.
        #expect(watch.update(limit(0.5), lowAt: 0.8).isEmpty)
        // Low.
        #expect(watch.update(limit(0.81), lowAt: 0.8).map(\.kind) == [.low])
        // Still low.
        #expect(watch.update(limit(0.9), lowAt: 0.8).isEmpty)
        // Around the line.
        #expect(watch.update(limit(0.79), lowAt: 0.8).isEmpty)
        // Not again.
        #expect(watch.update(limit(0.8), lowAt: 0.8).isEmpty)
        // Out.
        #expect(watch.update(limit(1), lowAt: 0.8).map(\.kind) == [.out])
        // Fresh.
        #expect(watch.update(limit(0), lowAt: 0.8).map(\.kind) == [.reset])
        // Quiet.
        #expect(watch.update(limit(0), lowAt: 0.8).isEmpty)
        // Straight to the end.
        #expect(watch.update(limit(1.2), lowAt: 0.8).map(\.kind) == [.out])
        // Gone: nothing to say.
        #expect(watch.update([], lowAt: 0.8).isEmpty && watch == LimitWatch())
    }

    /// Limits from logs and accounts.
    @Test("Limits after their reset and credit below the line")
    func limitKinds() throws {
        // Used up until noon.
        let reading = LimitReading(
            tool: .codex, minutes: 10_080, used: 1, resets: LogHome.noon, seen: LogHome.noon.addingTimeInterval(-60))
        // A minute before.
        #expect(UsageLimit(reading, now: LogHome.noon.addingTimeInterval(-60)).used == 1)
        // At noon.
        #expect(UsageLimit(reading, now: LogHome.noon).used == 0)
        // Its name.
        #expect(UsageLimit(reading, now: LogHome.noon).name == "Codex, 7 days")
        // Four dollars left with a line at five.
        let low = try #require(UsageLimit(.deepSeek, ProviderReport(left: 4), line: 5, lowAt: 0.8))
        // Low.
        #expect(low.level(lowAt: 0.8) == .low && low.left?.contains("4") == true)
        // Fifty left.
        #expect(UsageLimit(.deepSeek, ProviderReport(left: 50), line: 5, lowAt: 0.8)?.level(lowAt: 0.8) == .fine)
        // Nothing left.
        #expect(UsageLimit(.deepSeek, ProviderReport(left: 0), line: 5, lowAt: 0.8)?.level(lowAt: 0.8) == .out)
        // A key with a limit of its own has a share.
        #expect(UsageLimit(.openRouter, ProviderReport(left: 25, limit: 100), line: 5, lowAt: 0.8)?.used == 0.75)
        // No budget, no limit.
        #expect(UsageLimit(budget: 0, spent: 3, midnight: nil) == nil)
    }

    /// Each company's answer.
    @Test("Companies' answers")
    func providers() async throws {
        // Where each request went, with its key's header.
        let client = ProviderClient(
            fetcher: FixtureFetcher { request in
                // The address.
                let url = request.url?.absoluteString ?? ""
                // By company.
                switch request.url?.host() {
                // Two days; only the second is today.
                case "api.openai.com":
                    // From the first of December.
                    #expect(url.contains("start_time=1796083200"))
                    // Dollars, one of them as text.
                    return .text(
                        #"{"data":[{"start_time":1797638400,"results":[{"amount":{"value":1.5,"currency":"usd"}}]},"#
                            + #"{"start_time":1797724800,"results":[{"amount":{"value":"0.25","currency":"usd"}}]}],"next_page":null}"#
                    )
                // Two pages, in cents.
                case "api.anthropic.com":
                    // The beta that has the report.
                    #expect(request.value(forHTTPHeaderField: "anthropic-beta") != nil)
                    // The key isn't in the address.
                    #expect(!url.contains("sk-ant"))
                    // The second page.
                    return url.contains("page=p2")
                        ? .text(
                            #"{"data":[{"starting_at":"2026-12-20T00:00:00Z","cost":{"currency":"USD","amount":"150.000000"}}],"has_more":false}"#
                        )
                        : .text(
                            #"{"data":[{"starting_at":"2026-12-02T00:00:00Z","cost":{"currency":"USD","amount":"1000.5"}}],"has_more":true,"next_page":"p2"}"#
                        )
                // The key's own numbers.
                case "openrouter.ai":
                    // Some of them.
                    return .text(#"{"data":{"limit":10,"limit_remaining":4,"usage_daily":1,"usage_monthly":6}}"#)
                // Two currencies.
                case "api.deepseek.com":
                    // Only one with money.
                    return .text(
                        #"{"balance_infos":[{"currency":"USD","total_balance":"0"},{"currency":"CNY","total_balance":"12.5"}]}"#
                    )
                // Dollars.
                case "api.moonshot.ai": return .text(#"{"data":{"available_balance":3.5}}"#)
                // The key is wrong.
                case "api.groq.com": return .text("{}", status: 401)
                // The server has a problem.
                default: return .text("oops", status: 500)
                }
            }, now: { LogHome.noon })
        // OpenAI.
        #expect(
            try await client.report(for: .openAI, key: "sk-admin-x") == ProviderReport(today: 0.25, month: 1.75))
        // Anthropic.
        let anthropic = try await client.report(for: .anthropic, key: "sk-ant-admin-x")
        // Dollars.
        #expect(anthropic.today == 1.5 && abs((anthropic.month ?? 0) - 11.505) < 0.0001)
        // OpenRouter.
        #expect(
            try await client.report(for: .openRouter, key: "k")
                == ProviderReport(today: 1, month: 6, left: 4, limit: 10))
        // DeepSeek.
        #expect(try await client.report(for: .deepSeek, key: "k") == ProviderReport(left: 12.5, currency: "CNY"))
        // Moonshot.
        #expect(try await client.report(for: .moonshot, key: "k") == ProviderReport(left: 3.5))
        // Groq.
        await #expect(throws: ProviderError.rejected) { try await client.report(for: .groq, key: "k") }
        // Mistral.
        await #expect(throws: ProviderError.service(500)) { try await client.report(for: .mistral, key: "k") }
    }

    /// From a log to the tab, a popup and the end of it all.
    @Test("The feature reads, warns and stops")
    func feature() async throws {
        // A log with two answers: 40 dollars.
        let home = try LogHome()
        // Written.
        try home.write(
            ".claude/projects/a/one.jsonl",
            AIUsageLogTests.claude("a", output: 1_000_000) + AIUsageLogTests.claude("b", output: 1_000_000))
        // Fresh services.
        let harness = FeatureHarness(AIUsageFeature.id)
        // No menu bar item in tests.
        harness.settings[AIUsageSettings.showsInMenuBar] = false
        // A budget that's nearly used.
        harness.settings[AIUsageSettings.dailyBudget] = 45
        // An account.
        harness.settings[AIUsageSettings.accounts] = [UsageProvider.moonshot.rawValue]
        // Its key.
        let secrets = MemorySecretStore([UsageProvider.moonshot.keychainAccount: "k"])
        // The feature.
        let feature = AIUsageFeature(
            context: harness.context, home: home.url,
            fetcher: FixtureFetcher { _ in .text(#"{"data":{"available_balance":80}}"#) }, secrets: secrets,
            folder: home.url.appendingPathComponent("data"), now: { LogHome.noon }, calendar: Self.calendar)
        // On.
        try await feature.start()
        // The tab is there.
        #expect(harness.tabs.tab(id: AIUsageFeature.tabID) != nil)
        // The numbers come.
        #expect(await harness.eventually { feature.model.summary != nil && feature.model.limits.count == 2 })
        // Forty dollars and a bit for the cache.
        #expect(abs((feature.model.summary?.today ?? 0) - 40) < 0.1)
        // One warning.
        #expect(harness.said == ["Daily budget: 88% used"] || harness.said == ["Daily budget: 89% used"])
        // Another answer.
        try home.append(".claude/projects/a/one.jsonl", AIUsageLogTests.claude("c", output: 1_000_000))
        // The user is looking at the numbers of a new day's budget.
        harness.settings[AIUsageSettings.reads(.codex)] = false
        // Everything is read again.
        #expect(await harness.eventually { harness.said.count == 2 })
        // Used up.
        #expect(harness.said.last?.hasPrefix("Daily budget: used up until") == true)
        // Off.
        await feature.stop()
        // Gone.
        #expect(harness.tabs.tabs.isEmpty && feature.model.summary == nil)
        // On again: the same warnings aren't given twice.
        try await feature.start()
        // The numbers come.
        #expect(await harness.eventually { feature.model.limits.count == 2 })
        // Nothing new.
        #expect(harness.said.count == 2)
        // Off.
        await feature.stop()
    }
}
