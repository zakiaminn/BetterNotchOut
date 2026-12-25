/// A version of the app, like 1.2.3 or 1.2.3-beta.4. `Scripts/release.sh` allows no other form.
public struct AppVersion: Comparable, Sendable {
    /// The three numbers and the beta's. An ordinary release comes after all of its betas.
    private let parts: [Int]
    /// As it was written.
    public let text: String

    /// Reads a version.
    /// - Parameter text: The version. Nil comes back for anything that isn't one.
    public init?(_ text: String) {
        // The numbers, and what's behind the first dash.
        let halves = text.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        // The numbers.
        let numbers = halves[0].split(separator: ".", omittingEmptySubsequences: false).map(Self.number)
        // Exactly three.
        guard numbers.count == 3, !numbers.contains(nil) else { return nil }
        // Later than any beta.
        var beta = Int.max
        // It's a beta.
        if halves.count == 2 {
            // Nothing else is allowed there.
            guard halves[1].hasPrefix("beta."), let number = Self.number(halves[1].dropFirst(5)) else { return nil }
            // Which one.
            beta = number
        }
        // All four.
        parts = numbers.compactMap(\.self) + [beta]
        // Kept.
        self.text = text
    }

    /// Reads a number made of up to nine digits and nothing else.
    /// - Parameter text: The number.
    private static func number(_ text: Substring) -> Int? {
        // No sign, no space.
        guard (1...9).contains(text.utf8.count), text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        // It fits.
        return Int(text)
    }

    /// Whether a version is older than another.
    /// - Parameters:
    ///   - left: One.
    ///   - right: The other.
    public static func < (left: AppVersion, right: AppVersion) -> Bool {
        // The first number that differs decides.
        left.parts.lexicographicallyPrecedes(right.parts)
    }

    /// Whether two are the same version, however they were written.
    /// - Parameters:
    ///   - left: One.
    ///   - right: The other.
    public static func == (left: AppVersion, right: AppVersion) -> Bool {
        // Number by number.
        left.parts == right.parts
    }
}
