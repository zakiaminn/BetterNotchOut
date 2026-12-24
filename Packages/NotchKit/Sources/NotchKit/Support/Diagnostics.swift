// AppKit knows the displays.
import AppKit

/// What somebody who wants to help needs to know about this Mac and this copy of the app, as text the user
/// can read before they pass it on (APP-02, APP-09).
///
/// Always in English, because that's what issues are read in. Nothing in it names the user, their files, their
/// network or their accounts.
public struct Diagnostics: Equatable, Sendable {
    /// One feature that's on.
    public struct FeatureLine: Equatable, Sendable {
        /// Its ID, like "windowSnapping".
        public let id: String
        /// "running", or what's wrong.
        public let state: String

        /// Describes a feature.
        /// - Parameters:
        ///   - id: Its ID.
        ///   - state: How it is.
        public init(id: String, state: String) {
            // Kept.
            self.id = id
            // Kept.
            self.state = state
        }
    }

    /// The app's version and build.
    public var app = "\(AppVersion.short) (\(AppVersion.build))"
    /// The macOS version.
    public var system = ""
    /// The Mac's model, like "MacBookPro18,3", and its processor.
    public var hardware = ""
    /// The displays: how many, and which have a notch.
    public var displays = ""
    /// The language the app runs in.
    public var language = ""
    /// Where the app runs from and how it's signed.
    public var copy = AppCopy.current
    /// Each permission's ID and state.
    public var permissions: [(id: String, state: PermissionState)] = []
    /// The features that are on.
    public var features: [FeatureLine] = []

    /// An empty one, for tests to fill.
    public init() {}

    /// Reads everything from this Mac.
    /// - Parameters:
    ///   - permissions: The permission states.
    ///   - features: The features.
    @MainActor
    public init(permissions center: PermissionsCenter, features registry: FeatureRegistry) {
        // Three numbers.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        // As people write it.
        system = "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
        // The model and the processor's kind.
        hardware = "\(Self.sysctl("hw.model")), \(Self.sysctl("machdep.cpu.brand_string"))"
        // Which displays have a notch.
        let notched = NSScreen.screens.filter { $0.safeAreaInsets.top > 0 }.count
        // Both numbers.
        displays = "\(NSScreen.screens.count), \(notched) with a notch"
        // What the app speaks right now.
        language = Bundle.main.preferredLocalizations.first ?? "en"
        // In the order of the page.
        permissions = center.descriptors.map { ($0.permission.id, center.state(of: $0.permission)) }
        // Only those that are on.
        features = registry.featureTypes.filter { registry.isEnabled($0) }.map { type in
            // Its ID and how it's doing.
            FeatureLine(id: type.id.rawValue, state: Self.describe(registry.status(of: type.id)))
        }
    }

    /// Two reports that say the same.
    public static func == (one: Diagnostics, other: Diagnostics) -> Bool {
        // What the user sees is what counts.
        one.text == other.text
    }

    /// The report.
    public var text: String {
        // The facts, one per line.
        var lines = [
            // The app.
            "BetterNotchOut \(app)",
            // macOS.
            "macOS \(system)",
            // The Mac.
            "Mac: \(hardware)",
            // Its displays.
            "Displays: \(displays)",
            // The language.
            "Language: \(language)",
            // Decides whether permissions stay.
            "Runs from: \(copy.place.rawValue)",
            // The same.
            "Signed with: \(copy.signature.rawValue)",
            // A gap.
            "",
            // The heading.
            "Permissions",
        ]
        // Each permission.
        lines += permissions.map { "- \($0.id): \($0.state.rawValue)" }
        // A gap and the heading.
        lines += ["", "Features that are on"]
        // Each feature, or a word that there's none.
        lines += features.isEmpty ? ["- none"] : features.map { "- \($0.id): \($0.state)" }
        // As one text.
        return lines.joined(separator: "\n")
    }

    /// A feature's state in a few English words.
    /// - Parameter status: The state.
    static func describe(_ status: FeatureStatus) -> String {
        // Each of them.
        switch status {
        // Though its switch is on.
        case .off: "not started"
        // On its way.
        case .starting: "starting"
        // Fine.
        case .running: "running"
        // On its way out.
        case .stopping: "stopping"
        // What's missing.
        case .needsPermission(let missing): "waiting for \(missing.map(\.id).joined(separator: ", "))"
        // What happened, without the user's name in a path.
        case .failed(let message): "failed: \(withoutHome(message))"
        }
    }

    /// A text without the path of the user's home folder, which has their name in it.
    /// - Parameters:
    ///   - text: The text.
    ///   - home: The home folder.
    public static func withoutHome(_ text: String, home: String = NSHomeDirectory()) -> String {
        // The usual short form.
        text.replacingOccurrences(of: home, with: "~")
    }

    /// A text the system knows by name.
    /// - Parameter name: The name, like "hw.model".
    private static func sysctl(_ name: String) -> String {
        // How long it is.
        var size = 0
        // Ask for the length first.
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        // Room for it.
        var bytes = [UInt8](repeating: 0, count: size)
        // Now the text.
        guard sysctlbyname(name, &bytes, &size, nil, 0) == 0 else { return "unknown" }
        // Up to the zero at its end.
        return String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
