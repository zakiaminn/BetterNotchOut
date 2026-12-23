// Foundation provides text handling.
import Foundation

/// What a model costs, in dollars per million tokens.
public struct ModelPrice: Equatable, Sendable {
    /// Read for the first time.
    var input: Double
    /// Written.
    var output: Double
    /// Read again from the cache.
    var cacheRead: Double
    /// Put in the cache for a few minutes.
    var cacheWrite: Double
    /// Put in the cache for an hour.
    var cacheWriteLong: Double

    /// Sets the prices.
    /// - Parameters:
    ///   - input: Read for the first time.
    ///   - output: Written.
    ///   - cacheRead: Read again from the cache; a tenth of the input unless said otherwise.
    ///   - cacheWrite: Put in the cache for a few minutes; like input unless said otherwise.
    ///   - cacheWriteLong: Put in the cache for an hour; like a short one unless said otherwise.
    init(
        _ input: Double, _ output: Double, cacheRead: Double? = nil, cacheWrite: Double? = nil,
        cacheWriteLong: Double? = nil
    ) {
        // Kept.
        self.input = input
        // Kept.
        self.output = output
        // Most companies take a tenth.
        self.cacheRead = cacheRead ?? input / 10
        // Free with most.
        self.cacheWrite = cacheWrite ?? input
        // The same.
        self.cacheWriteLong = cacheWriteLong ?? cacheWrite ?? input
    }

    /// A Claude price: writing to the cache costs a quarter more, and double for an hour.
    static func claude(_ input: Double, _ output: Double, cacheRead: Double? = nil) -> ModelPrice {
        // Anthropic's multipliers.
        ModelPrice(input, output, cacheRead: cacheRead, cacheWrite: input * 1.25, cacheWriteLong: input * 2)
    }

    /// The same price, several times over.
    /// - Parameter factor: How many times.
    func times(_ factor: Double) -> ModelPrice {
        // Kind by kind.
        ModelPrice(
            input * factor, output * factor, cacheRead: cacheRead * factor, cacheWrite: cacheWrite * factor,
            cacheWriteLong: cacheWriteLong * factor)
    }

    /// What some tokens cost, in dollars.
    /// - Parameter tokens: The tokens.
    func cost(of tokens: TokenCounts) -> Double {
        // Read.
        let read = Double(tokens.input) * input + Double(tokens.cacheRead) * cacheRead
        // Cached.
        let cached = Double(tokens.cacheWrite) * cacheWrite + Double(tokens.cacheWriteLong) * cacheWriteLong
        // Per million.
        return (read + cached + Double(tokens.output) * output) / 1_000_000
    }
}

/// The list prices of the models agents use, as their makers published them in December 2026.
///
/// It's an estimate of what the same tokens would cost over the API. Someone with a subscription pays
/// that instead, and prices change; a model that isn't here is counted in tokens only.
public enum ModelPrices {
    /// Marks answers that were paid at the higher speed.
    static let fast = "#fast"
    /// Marks answers with a prompt long enough for the higher price.
    static let long = "#long"

    /// The prices, by the start of the model's name.
    private static let table: [String: ModelPrice] = [
        // Anthropic.
        "claude-fable-5-2": .claude(8, 40, cacheRead: 0.2), "claude-mythos-5-2": .claude(8, 40, cacheRead: 0.2),
        "claude-fable-5": .claude(10, 50), "claude-mythos-5": .claude(10, 50),
        "claude-opus-5-6": .claude(4, 20, cacheRead: 0.2), "claude-opus-5-5": .claude(4, 20, cacheRead: 0.2),
        "claude-opus-5": .claude(5, 25), "claude-opus-4-8": .claude(5, 25), "claude-opus-4-7": .claude(5, 25),
        "claude-opus-4-6": .claude(5, 25), "claude-opus-4-5": .claude(5, 25), "claude-opus-4": .claude(15, 75),
        "claude-sonnet-5-6": .claude(2, 10, cacheRead: 0.1), "claude-sonnet-5-5": .claude(2, 10, cacheRead: 0.1),
        "claude-sonnet-5": .claude(2, 10), "claude-sonnet-4": .claude(3, 15),
        "claude-haiku-5-5": .claude(0.1, 0.5), "claude-haiku-5-5" + long: .claude(0.5, 2.5),
        "claude-haiku-4-5": .claude(1, 5),
        // OpenAI.
        "gpt-6.3-astra": ModelPrice(8, 40, cacheRead: 0.4), "gpt-6.2-astra": ModelPrice(8, 40, cacheRead: 0.4),
        "gpt-6-astra": ModelPrice(10, 50), "gpt-6.2-sol": ModelPrice(2, 10, cacheRead: 0.1),
        "gpt-6.1-sol": ModelPrice(2, 10, cacheRead: 0.1), "gpt-6-sol": ModelPrice(2, 10),
        "gpt-6.1-terra": ModelPrice(1, 5, cacheRead: 0.05), "gpt-6-luna": ModelPrice(0.1, 0.5),
        "gpt-5.6-sol": ModelPrice(5, 30), "gpt-5.6-terra": ModelPrice(2, 12), "gpt-5.6-luna": ModelPrice(0.2, 1.2),
        "gpt-5.5": ModelPrice(5, 30), "gpt-5.5-pro": ModelPrice(30, 180, cacheRead: 30),
        "gpt-5.4": ModelPrice(2.5, 15), "gpt-5.4-pro": ModelPrice(30, 180, cacheRead: 30),
        "gpt-5.4-mini": ModelPrice(0.75, 4.5), "gpt-5.4-nano": ModelPrice(0.2, 1.25),
        "gpt-5.3-codex": ModelPrice(1.75, 14), "gpt-5.2": ModelPrice(1.75, 14),
        "gpt-5.2-pro": ModelPrice(21, 168, cacheRead: 21), "gpt-5.1": ModelPrice(1.25, 10),
        "gpt-5": ModelPrice(1.25, 10), "gpt-5-mini": ModelPrice(0.25, 2), "gpt-5-nano": ModelPrice(0.05, 0.4),
        "gpt-4.1": ModelPrice(2, 8, cacheRead: 0.5), "gpt-4.1-mini": ModelPrice(0.4, 1.6, cacheRead: 0.1),
        "gpt-4o": ModelPrice(2.5, 10, cacheRead: 1.25), "gpt-4o-mini": ModelPrice(0.15, 0.6, cacheRead: 0.075),
        // Google.
        "gemini-4-carbon": ModelPrice(4, 20, cacheRead: 0.2), "gemini-4-neon": ModelPrice(3, 15, cacheRead: 0.15),
        "gemini-4-hydrogen": ModelPrice(1.5, 7.5, cacheRead: 0.075),
        "gemini-helium": ModelPrice(1.5, 7.5, cacheRead: 0.075), "gemini-3.8-flash": ModelPrice(1.5, 7.5),
        "gemini-3.6-flash": ModelPrice(1.5, 7.5), "gemini-3.5-flash-lite": ModelPrice(0.3, 2.5),
        "gemini-3.1-pro": ModelPrice(2, 12), "gemini-3.1-pro" + long: ModelPrice(4, 18),
        "gemini-3.1-flash-lite": ModelPrice(0.25, 1.5), "gemini-3-flash": ModelPrice(0.5, 3),
        "gemini-2.5-flash-lite": ModelPrice(0.1, 0.4),
    ]

    /// Models that cost half as much until the end of 2026.
    private static let halfUntil2027: Set<String> = ["gemini-3.8-flash", "gemini-3.6-flash"]
    /// The first moment of 2027, in Greenwich.
    private static let start2027 = Date(timeIntervalSince1970: 1_798_761_600)

    /// The prompts from which on a model costs more.
    private static let longPrompts = ["claude-haiku-5-5": 100_000, "gemini-3.1-pro": 200_000]

    /// The price of a model, or nil when it isn't known.
    /// - Parameters:
    ///   - model: The name from a log, with our marks.
    ///   - time: When it was used.
    public static func price(for model: String, at time: Date) -> ModelPrice? {
        // Our marks aside.
        let parts = model.split(separator: "#", omittingEmptySubsequences: false)
        // The model.
        guard let name = parts.first.map({ normalized(String($0)) }), let key = key(for: name) else { return nil }
        // The marks.
        let marks = parts.dropFirst().map { "#" + $0 }
        // The long prompt's price, if it has one.
        guard let price = (marks.contains(long) ? table[key + long] : nil) ?? table[key] else { return nil }
        // A price that ends with the year.
        let now = halfUntil2027.contains(key) && time < start2027 ? price.times(0.5) : price
        // Twice as fast is twice the price.
        return marks.contains(fast) ? now.times(2) : now
    }

    /// What some tokens cost in dollars, or nil when the price isn't known.
    /// - Parameters:
    ///   - tokens: The tokens.
    ///   - model: The model.
    ///   - time: When it was used.
    public static func cost(of tokens: TokenCounts, model: String, at time: Date) -> Double? {
        // By the model's price.
        price(for: model, at: time)?.cost(of: tokens)
    }

    /// The model's name with a mark for anything that changes the price of one answer.
    /// - Parameters:
    ///   - model: The name from the log.
    ///   - prompt: How much was read for this answer.
    ///   - isFast: Whether it was paid at the higher speed.
    static func marked(_ model: String, prompt: Int, isFast: Bool = false) -> String {
        // The limit for this model, if it has one.
        let limit = key(for: normalized(model)).flatMap { longPrompts[$0] }
        // The marks.
        return model + (limit.map { prompt > $0 } == true ? long : "") + (isFast ? fast : "")
    }

    /// The model's name without our marks, for showing.
    /// - Parameter model: The name with marks.
    static func plain(_ model: String) -> String {
        // Up to the first mark, in its usual form.
        normalized(String(model.prefix { $0 != "#" }))
    }

    /// The entry with the longest name that starts the model's name.
    /// - Parameter name: The model's name in its usual form.
    private static func key(for name: String) -> String? {
        // Whole words only: "gpt-5" isn't the start of "gpt-5.6-sol".
        table.keys.filter { !$0.contains("#") && (name == $0 || name.hasPrefix($0 + "-")) }.max { $0.count < $1.count }
    }

    /// A model's name in its usual form: no maker, no date, no size of its window.
    /// - Parameter model: The name from a log.
    static func normalized(_ model: String) -> String {
        // In small letters, and with dashes.
        var name = model.lowercased().trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        // "claude-opus-4-8[1m]".
        if let bracket = name.firstIndex(of: "[") { name = String(name[..<bracket]) }
        // "anthropic/claude-…".
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        // "us.anthropic.claude-…" and the version after it.
        if let range = name.range(of: "anthropic.") { name = String(name[range.upperBound...]) }
        // "-20250929" or "@20250929", and what follows.
        if let range = name.range(of: "[-@]20[0-9]{6}.*$", options: .regularExpression) {
            // Cut.
            name = String(name[..<range.lowerBound])
        }
        // "claude-4.5-sonnet" is how some write "claude-sonnet-4-5".
        if name.hasPrefix("claude-"), name.contains(".") { name = name.replacingOccurrences(of: ".", with: "-") }
        // The parts after "claude".
        let parts = name.split(separator: "-").map(String.init)
        // Number first, family later: swapped.
        if parts.count >= 3, parts[0] == "claude", Int(parts[1]) != nil,
            let family = parts.firstIndex(where: { ["opus", "sonnet", "haiku", "fable"].contains($0) })
        {
            // Family, then its number, then the rest.
            name = (["claude", parts[family]] + parts[1..<family] + parts[(family + 1)...]).joined(separator: "-")
        }
        // Usual.
        return name
    }
}
