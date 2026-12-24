// Foundation provides UserDefaults.
import Foundation

/// What the welcome tour and What's New remember.
enum WelcomeSettings {
    /// The version that ran last, to notice an update. Empty on the first start, and after 0.1.2, which didn't
    /// write it down.
    static let lastVersion = SettingKey<String>("welcome.lastVersion", default: "")
}

/// What to show when the app starts (APP-03).
public enum WelcomeKind: Equatable, Sendable {
    /// Nothing: the same version as last time.
    case nothing
    /// The tour, for somebody new.
    case tour
    /// What changed, for somebody who updated.
    case whatsNew

    /// Decides what to show.
    /// - Parameters:
    ///   - hadSettings: Whether the app had stored anything before this start.
    ///   - lastVersion: The version that ran last; empty if nobody wrote it down.
    ///   - current: The version that runs now.
    static func due(hadSettings: Bool, lastVersion: String, current: String) -> WelcomeKind {
        // Nobody wrote it down: a new user, or one of the versions before the tour.
        guard !lastVersion.isEmpty else { return hadSettings ? .whatsNew : .tour }
        // Only a newer version has news; somebody who goes back knows the old one.
        return AppVersion.isNewer(current, than: lastVersion) ? .whatsNew : .nothing
    }

    /// Whether the app has stored a setting of its own in a defaults domain.
    ///
    /// Ask before anything else starts: the shortcuts store their first keys right away.
    /// - Parameters:
    ///   - defaults: The database.
    ///   - domain: The app's domain.
    public static func hasSettings(in defaults: UserDefaults = .standard, domain: String) -> Bool {
        // Any of ours, and not what macOS keeps there.
        (defaults.persistentDomain(forName: domain) ?? [:]).keys.contains(where: AppTraces.isOurs)
    }
}

/// The part of the changelog that's about one version.
public struct ReleaseNotes: Equatable, Sendable {
    /// The version, like "1.0.0".
    public let version: String
    /// What's said before the first point; empty if nothing is.
    public let introduction: String
    /// The points, as Markdown without their dashes.
    public let points: [String]

    /// Reads one version's part.
    /// - Parameters:
    ///   - version: The version.
    ///   - changelog: The whole file, with a heading like `## 1.0.0` for each version.
    /// - Returns: nil when the file says nothing about it.
    public init?(version: String, changelog: String) {
        // What's said before the points.
        var introduction: [String] = []
        // The points.
        var points: [String] = []
        // Whether the lines are about this version.
        var isInside = false
        // Line by line.
        for line in changelog.split(separator: "\n", omittingEmptySubsequences: true).map(String.init) {
            // A version begins.
            if line.hasPrefix("## ") {
                // Ours, or another one.
                isInside = line.dropFirst(3).trimmingCharacters(in: .whitespaces) == version
                // Nothing else in this line.
                continue
            }
            // Somebody else's.
            guard isInside else { continue }
            // A point, a line that goes on, or the beginning.
            if line.hasPrefix("- ") {
                // Without the dash.
                points.append(String(line.dropFirst(2)))
            } else if line.hasPrefix("  "), let last = points.last {
                // Part of the point before.
                points[points.count - 1] = last + " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                // Before the first point, or a heading between them.
                introduction.append(line.replacingOccurrences(of: "### ", with: ""))
            }
        }
        // Not in the file.
        guard !points.isEmpty || !introduction.isEmpty else { return nil }
        // Kept.
        self.version = version
        // As one text.
        self.introduction = introduction.joined(separator: " ")
        // Kept.
        self.points = points
    }

    /// The running version's part of the changelog the app comes with.
    public static let current: ReleaseNotes? = {
        // Copied into the app by Xcode; not there in tests.
        guard let file = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
            let text = try? String(contentsOf: file, encoding: .utf8)
        else { return nil }
        // This version's.
        return ReleaseNotes(version: AppVersion.short, changelog: text)
    }()
}
