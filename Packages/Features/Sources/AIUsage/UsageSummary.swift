// Foundation provides dates.
import Foundation

/// The span the lists show.
enum UsagePeriod: String, CaseIterable, Sendable {
    /// Since midnight.
    case today
    /// Today and the six days before.
    case week
    /// Everything that's kept: thirty days.
    case month

    /// How many days it has, today included.
    var days: Int {
        // One each.
        switch self {
        // One.
        case .today: 1
        // Seven.
        case .week: 7
        // Thirty.
        case .month: UsageIndex.days
        }
    }
}

/// What the logs come to, ready to show: dollars, days, projects and models.
struct UsageSummary: Equatable, Sendable {
    /// One line of a list: an agent, a project or a model.
    struct Share: Identifiable, Equatable, Sendable {
        /// What it's about: the agent's raw value, the project's folder, or the model's name.
        var id: String
        /// What it cost, as far as the prices are known.
        var cost = 0.0
        /// Every token.
        var tokens = 0
        /// The tokens whose price isn't known.
        var unpriced = 0
        /// The tokens of each model, for the mix.
        var models: [String: Int] = [:]
    }

    /// One day's total.
    struct Day: Identifiable, Equatable, Sendable {
        /// Its midnight.
        var start: Date
        /// What it cost.
        var cost: Double

        /// The day identifies it.
        var id: Date {
            // Its start.
            start
        }
    }

    /// The days in the little chart.
    static let chartDays = 14
    /// How many days with work are needed to say what's normal.
    static let neededDays = 3

    /// Today's cost.
    var today = 0.0
    /// Today's tokens.
    var tokensToday = 0
    /// Today's tokens whose price isn't known.
    var unpricedToday = 0
    /// What a day with work usually costs, or nil when too few are known.
    var usual: Double?
    /// What today will probably come to, or nil when too few days are known.
    var forecast: Double?
    /// The last days, oldest first, today last.
    var days: [Day] = []
    /// By agent, in the chosen span.
    var tools: [Share] = []
    /// By project, in the chosen span.
    var projects: [Share] = []
    /// By model, in the chosen span.
    var models: [Share] = []

    /// Adds everything up.
    /// - Parameters:
    ///   - records: What was used.
    ///   - period: The span of the lists.
    ///   - now: The current time.
    ///   - calendar: Decides when a day starts.
    static func make(
        records: [UsageRecord], period: UsagePeriod = .today, now: Date, calendar: Calendar
    ) -> UsageSummary {
        // Empty.
        var summary = UsageSummary()
        // Midnight.
        let today = calendar.startOfDay(for: now)
        // The first day of the lists.
        let first = calendar.date(byAdding: .day, value: 1 - period.days, to: today) ?? today
        // Each day's cost, and the part of it up to the current time of day.
        var costs: [Date: (whole: Double, soFar: Double)] = [:]
        // The lists.
        var tools: [String: Share] = [:]
        // By folder.
        var projects: [String: Share] = [:]
        // By model.
        var models: [String: Share] = [:]
        // Each record.
        for record in records {
            // When.
            let time = record.slot.start
            // Nothing from the future.
            guard time <= now else { continue }
            // Which day.
            let day = calendar.startOfDay(for: time)
            // What it cost.
            let cost = ModelPrices.cost(of: record.tokens, model: record.slot.model, at: time)
            // The same time today; days with a clock change are an hour off.
            let isSoFar = time.timeIntervalSince(day) <= now.timeIntervalSince(today)
            // The day so far.
            var known = costs[day] ?? (0, 0)
            // More of it.
            known.whole += cost ?? 0
            // The part up to now.
            if isSoFar { known.soFar += cost ?? 0 }
            // Kept.
            costs[day] = known
            // Today's tokens.
            if day == today {
                // Counted.
                summary.tokensToday += record.tokens.total
                // Without a price.
                if cost == nil { summary.unpricedToday += record.tokens.total }
            }
            // In the lists' span.
            guard day >= first else { continue }
            // The model as people know it.
            let model = ModelPrices.plain(record.slot.model)
            // To all three.
            add(
                record.tokens.total, cost: cost, model: model, to: &tools[record.slot.tool.rawValue],
                id: record.slot.tool.rawValue)
            // By folder.
            add(
                record.tokens.total, cost: cost, model: model, to: &projects[record.slot.project],
                id: record.slot.project)
            // By model.
            add(record.tokens.total, cost: cost, model: model, to: &models[model], id: model)
        }
        // Today.
        summary.today = costs[today]?.whole ?? 0
        // The chart.
        summary.days = (0..<chartDays).reversed().compactMap { back in
            // That many days ago.
            calendar.date(byAdding: .day, value: -back, to: today).map { Day(start: $0, cost: costs[$0]?.whole ?? 0) }
        }
        // The most expensive first.
        summary.tools = sorted(tools)
        // The same.
        summary.projects = sorted(projects)
        // The same.
        summary.models = sorted(models)
        // What's normal.
        (summary.usual, summary.forecast) = outlook(costs: costs, today: today, calendar: calendar)
        // Done.
        return summary
    }

    /// What a day usually costs and what today will come to.
    ///
    /// The rest of today is what the rest of a normal day costs, more or less of it depending on how
    /// today compares so far.
    /// - Parameters:
    ///   - costs: Each day's cost, whole and up to the current time of day.
    ///   - today: Midnight.
    ///   - calendar: Counts days.
    private static func outlook(
        costs: [Date: (whole: Double, soFar: Double)], today: Date, calendar: Calendar
    ) -> (usual: Double?, forecast: Double?) {
        // The last two weeks.
        let oldest = calendar.date(byAdding: .day, value: -chartDays, to: today) ?? today
        // Days with work; a free day says nothing about a working day.
        let past = costs.filter { $0.key >= oldest && $0.key < today && $0.value.whole > 0 }.map(\.value)
        // Too few to say.
        guard past.count >= neededDays else { return (nil, nil) }
        // The average day.
        let usual = past.reduce(0) { $0 + $1.whole } / Double(past.count)
        // The average up to this time.
        let usualSoFar = past.reduce(0) { $0 + $1.soFar } / Double(past.count)
        // Today so far.
        let spent = costs[today]?.whole ?? 0
        // How today compares, within reason: an early start isn't a day ten times as long.
        let pace = usualSoFar > 0 ? min(max(spent / usualSoFar, 0.5), 2) : 1
        // The rest of the day on top.
        return (usual, spent + (usual - usualSoFar) * pace)
    }

    /// Adds tokens to a line.
    /// - Parameters:
    ///   - tokens: How many.
    ///   - cost: What they cost, if that's known.
    ///   - model: Their model.
    ///   - share: The line; made if it's new.
    ///   - id: What it's about.
    private static func add(_ tokens: Int, cost: Double?, model: String, to share: inout Share?, id: String) {
        // As it is, or new.
        var line = share ?? Share(id: id)
        // The dollars.
        line.cost += cost ?? 0
        // The tokens.
        line.tokens += tokens
        // Without a price.
        if cost == nil { line.unpriced += tokens }
        // The mix.
        line.models[model, default: 0] += tokens
        // Kept.
        share = line
    }

    /// The most expensive lines first, then the ones with the most tokens.
    /// - Parameter shares: The lines.
    private static func sorted(_ shares: [String: Share]) -> [Share] {
        // Always in the same order.
        shares.values.sorted { ($1.cost, $1.tokens, $0.id) < ($0.cost, $0.tokens, $1.id) }
    }
}

/// Writes numbers the short way.
public enum UsageText {
    /// An amount of money: "$0.42", "$12.30", "$1,204".
    /// - Parameters:
    ///   - amount: The amount.
    ///   - currency: Its currency.
    ///   - locale: The reader's locale.
    public static func money(_ amount: Double, currency: String = "USD", locale: Locale = .current) -> String {
        // No cents on large amounts.
        let digits = abs(amount) >= 1000 ? 0 : 2
        // In the reader's way, with the short sign.
        return amount.formatted(
            .currency(code: currency).presentation(.narrow).precision(.fractionLength(digits)).locale(locale))
    }

    /// Tokens: "950", "12K", "3.4M".
    /// - Parameters:
    ///   - count: How many.
    ///   - locale: The reader's locale.
    public static func tokens(_ count: Int, locale: Locale = .current) -> String {
        // Shortened.
        count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(locale))
    }

    /// A part of a whole: "82%".
    /// - Parameters:
    ///   - part: From 0 to 1.
    ///   - locale: The reader's locale.
    public static func percent(_ part: Double, locale: Locale = .current) -> String {
        // Whole percents, rounded down so that 100 means used up.
        (max(0, part) * 100).rounded(.down).formatted(.number.precision(.fractionLength(0)).locale(locale)) + "%"
    }
}
