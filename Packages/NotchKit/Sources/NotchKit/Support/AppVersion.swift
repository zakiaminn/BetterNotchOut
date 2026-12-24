// Foundation provides Bundle.
import Foundation

/// The running app's version, and how versions compare.
public enum AppVersion {
    /// What users see, like "1.0.0".
    public static let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    /// The build number.
    public static let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"

    /// Whether one version is newer than another: "1.10" is newer than "1.9", "2.0" is newer than
    /// "2.0 beta 3", and "1.2" equals "1.2.0".
    /// - Parameters:
    ///   - version: The version that may be newer.
    ///   - other: The version to compare with.
    public static func isNewer(_ version: String, than other: String) -> Bool {
        // Their parts.
        let (first, second) = (parts(version), parts(other))
        // One place after another.
        for index in 0..<max(first.count, second.count) {
            // A version that ended goes on with zeros.
            let one = index < first.count ? first[index] : .number(0)
            // The other's.
            let two = index < second.count ? second[index] : .number(0)
            // The first difference decides.
            if one != two { return one > two }
        }
        // The same.
        return false
    }

    /// One part of a version. Words sort before numbers, so "2.0 beta" comes before "2.0".
    enum Part: Comparable {
        /// "beta", "rc".
        case word(String)
        /// A number.
        case number(Int)
    }

    /// A version's numbers and words, without a leading "v" and without what's in parentheses.
    /// - Parameter version: The version.
    static func parts(_ version: String) -> [Part] {
        // The parts so far.
        var parts: [Part] = []
        // The part being read.
        var current = ""
        /// Ends the part being read.
        func finish() {
            // Digits are a number; anything too long for one is left as it is.
            if let number = Int(current) {
                // A number.
                parts.append(.number(number))
            } else if !current.isEmpty, !(parts.isEmpty && current.lowercased() == "v") {
                // A word.
                parts.append(.word(current.lowercased()))
            }
            // The next one.
            current = ""
        }
        // Up to "(", where some apps put their build number.
        for character in version.prefix(while: { $0 != "(" }) {
            // Dots, dashes and spaces only separate.
            guard character.isLetter || character.isNumber else {
                // The part ends.
                finish()
                // Skipped.
                continue
            }
            // A digit after letters, or the other way round, starts a new part.
            if let last = current.last, last.isNumber != character.isNumber { finish() }
            // Read on.
            current.append(character)
        }
        // The last part.
        finish()
        // All of them.
        return parts
    }
}
