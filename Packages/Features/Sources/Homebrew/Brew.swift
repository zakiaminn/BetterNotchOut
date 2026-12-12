// Foundation provides JSON and files.
import Foundation
// SystemBridge provides the tool runner.
import SystemBridge

/// The two kinds of things Homebrew installs.
public enum BrewKind: String, Sendable, CaseIterable {
    /// Command-line tools and libraries.
    case formula
    /// Mac apps.
    case cask

    /// The option that tells `brew` which kind is meant.
    var option: String {
        // "--formula" or "--cask".
        "--\(rawValue)"
    }
}

/// One thing Homebrew can install or has installed.
public struct BrewPackage: Equatable, Identifiable, Sendable {
    /// What `brew` calls it, e.g. "ripgrep".
    public let name: String
    /// Which kind it is.
    public let kind: BrewKind
    /// What people call it, e.g. "Visual Studio Code".
    public let title: String
    /// One line about it.
    public let summary: String
    /// The installed version, or nil.
    public let installed: String?
    /// The newest version.
    public let latest: String
    /// Whether Homebrew has a newer version than the installed one.
    public let isOutdated: Bool
    /// Whether the user asked for it, rather than another package.
    public let isRequested: Bool

    /// A tool and an app can share a name.
    public var id: String { "\(kind.rawValue)/\(name)" }

    /// Describes a package.
    /// - Parameters:
    ///   - name: What `brew` calls it.
    ///   - kind: Which kind it is.
    ///   - title: What people call it; nil for the name.
    ///   - summary: One line about it.
    ///   - installed: The installed version.
    ///   - latest: The newest version.
    ///   - isOutdated: Whether there's a newer one.
    ///   - isRequested: Whether the user asked for it.
    public init(
        name: String, kind: BrewKind, title: String? = nil, summary: String = "", installed: String? = nil,
        latest: String = "", isOutdated: Bool = false, isRequested: Bool = true
    ) {
        // Kept.
        self.name = name
        // Kept.
        self.kind = kind
        // Or the name.
        self.title = title ?? name
        // Kept.
        self.summary = summary
        // Kept.
        self.installed = installed
        // Kept.
        self.latest = latest
        // Kept.
        self.isOutdated = isOutdated
        // Kept.
        self.isRequested = isRequested
    }

    /// Reads the answer of `brew info --json=v2`; damaged output gives nothing.
    /// - Parameter output: Everything `brew` printed; warnings may surround the JSON.
    static func parse(_ output: String) -> [BrewPackage] {
        // Only the JSON.
        guard let start = output.firstIndex(of: "{"), let end = output.lastIndex(of: "}") else { return [] }
        // As data.
        let data = Data(output[start...end].utf8)
        /// The whole answer.
        struct Answer: Decodable {
            /// The tools.
            var formulae: [Formula]?
            /// The apps.
            var casks: [Cask]?
        }
        /// A tool.
        struct Formula: Decodable {
            /// The versions there are.
            struct Versions: Decodable {
                /// The newest.
                var stable: String?
            }
            /// One installed version.
            struct Installed: Decodable {
                /// The version.
                var version: String
                /// Whether the user asked for it.
                var installedOnRequest: Bool?
            }
            /// Its name, with the source when it isn't Homebrew's own.
            var fullName: String
            /// One line about it.
            var desc: String?
            /// The versions there are.
            var versions: Versions?
            /// The installed ones, oldest first.
            var installed: [Installed]?
            /// Whether there's a newer one.
            var outdated: Bool?
        }
        /// An app.
        struct Cask: Decodable {
            /// Its name in Homebrew.
            var token: String
            /// What people call it.
            var name: [String]?
            /// One line about it.
            var desc: String?
            /// The newest version.
            var version: String?
            /// The installed one.
            var installed: String?
            /// Whether there's a newer one.
            var outdated: Bool?
        }
        // Homebrew writes names like "full_name".
        let decoder = JSONDecoder()
        // Read as fullName.
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        // Read.
        guard let answer = try? decoder.decode(Answer.self, from: data) else { return [] }
        // The tools.
        let formulae = (answer.formulae ?? []).map { formula in
            // The newest installed one counts.
            BrewPackage(
                name: formula.fullName, kind: .formula, summary: formula.desc ?? "",
                installed: formula.installed?.last?.version, latest: formula.versions?.stable ?? "",
                isOutdated: formula.outdated ?? false,
                isRequested: formula.installed?.last?.installedOnRequest ?? true)
        }
        // The apps.
        let casks = (answer.casks ?? []).map { cask in
            // Homebrew appends a checksum to some versions after a comma.
            BrewPackage(
                name: cask.token, kind: .cask, title: cask.name?.first, summary: cask.desc ?? "",
                installed: cask.installed.map(shortVersion), latest: cask.version.map(shortVersion) ?? "",
                isOutdated: cask.outdated ?? false)
        }
        // Both.
        return formulae + casks
    }

    /// A version without the download details Homebrew appends: "1.2,3456" is "1.2".
    /// - Parameter version: Homebrew's version.
    static func shortVersion(_ version: String) -> String {
        // Up to the first comma.
        String(version.prefix { $0 != "," })
    }

    /// Whether text can be a package's name. Names come from Homebrew's own lists; anything that
    /// could be read as an option or a path is refused.
    /// - Parameter name: The text.
    static func isSafe(_ name: String) -> Bool {
        // A letter or digit, then the characters Homebrew allows.
        name.wholeMatch(of: /[A-Za-z0-9][A-Za-z0-9@+._\-]*(\/[A-Za-z0-9][A-Za-z0-9@+._\-]*){0,2}/) != nil
    }
}

/// Runs `brew`.
public protocol BrewRunning: Sendable {
    /// Whether Homebrew is installed.
    var isInstalled: Bool { get }
    /// Runs one command and waits for it.
    /// - Parameters:
    ///   - arguments: What follows `brew`.
    ///   - onLine: Gets each line as it's printed.
    /// - Returns: How it ended, or nil when it couldn't start.
    func run(_ arguments: [String], onLine: (@Sendable (String) -> Void)?) async -> SystemTool.Result?
}

/// The Mac's own Homebrew.
public struct SystemBrew: BrewRunning {
    /// Where Homebrew puts itself: Apple silicon, then Intel.
    static let places = ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]

    /// Creates the runner.
    public init() {}

    /// Where it is, or nil.
    private var path: String? {
        // The first one that's there.
        Self.places.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Whether Homebrew is installed.
    public var isInstalled: Bool {
        // Found.
        path != nil
    }

    /// Runs one command and waits for it.
    /// - Parameters:
    ///   - arguments: What follows `brew`.
    ///   - onLine: Gets each line as it's printed.
    public func run(_ arguments: [String], onLine: (@Sendable (String) -> Void)?) async -> SystemTool.Result? {
        // Where it is.
        guard let path else { return nil }
        // Its own folder first, as in a terminal.
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent().path
        // Plain text, no questions, and no surprise updates of its own.
        let environment = [
            "PATH": "\(folder):/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LANG": "en_US.UTF-8",
            "HOMEBREW_NO_AUTO_UPDATE": "1", "HOMEBREW_NO_COLOR": "1", "HOMEBREW_NO_EMOJI": "1",
            "HOMEBREW_NO_ENV_HINTS": "1", "NONINTERACTIVE": "1",
        ]
        // Never through a shell.
        return await SystemTool.run(path, arguments, environment: environment, onLine: onLine)
    }
}

/// Why something with Homebrew didn't work.
public enum BrewFailure: Error, Equatable, Sendable {
    /// It needs a password, which only a terminal can ask for. Carries the command to run there.
    case needsTerminal(String)
    /// Homebrew's own words.
    case said(String)
}

/// Asks Homebrew for lists and has it install, update and remove things.
public struct BrewClient: Sendable {
    /// How many search results get a description.
    static let detailed = 12

    /// Runs `brew`.
    let runner: any BrewRunning

    /// Creates a client.
    /// - Parameter runner: Runs `brew`.
    public init(runner: any BrewRunning = SystemBrew()) {
        // Kept.
        self.runner = runner
    }

    /// Whether Homebrew is installed.
    public var isInstalled: Bool {
        // The runner knows.
        runner.isInstalled
    }

    /// Everything installed: what can be updated first, then what the user asked for, then the rest.
    public func installed() async -> [BrewPackage] {
        // All of it, described.
        guard let result = await runner.run(["info", "--json=v2", "--installed"], onLine: nil) else { return [] }
        // Sorted.
        return Self.sorted(BrewPackage.parse(result.output))
    }

    /// Fetches Homebrew's newest lists, so updates show up.
    public func refreshLists() async {
        // Only its lists; nothing is installed.
        _ = await runner.run(["update", "--quiet"], onLine: nil)
    }

    /// Finds tools and apps by name.
    /// - Parameter text: What to look for.
    public func search(_ text: String) async -> [BrewPackage] {
        // Options and expressions aren't searches.
        guard BrewPackage.isSafe(text) else { return [] }
        // Both kinds at once.
        async let formulae = names(matching: text, kind: .formula)
        // The apps.
        async let casks = names(matching: text, kind: .cask)
        // Described, apps first: that's what most people look for.
        return await details(casks, kind: .cask) + details(formulae, kind: .formula)
    }

    /// Installs a package.
    /// - Parameters:
    ///   - package: The package.
    ///   - onLine: Gets each line as it's printed.
    public func install(_ package: BrewPackage, onLine: @escaping @Sendable (String) -> Void) async throws {
        // As in a terminal.
        try await change(["install", package.kind.option, package.name], named: package.name, onLine: onLine)
    }

    /// Updates a package.
    /// - Parameters:
    ///   - package: The package.
    ///   - onLine: Gets each line as it's printed.
    public func upgrade(_ package: BrewPackage, onLine: @escaping @Sendable (String) -> Void) async throws {
        // As in a terminal.
        try await change(["upgrade", package.kind.option, package.name], named: package.name, onLine: onLine)
    }

    /// Updates everything that has a newer version.
    /// - Parameter onLine: Gets each line as it's printed.
    public func upgradeAll(onLine: @escaping @Sendable (String) -> Void) async throws {
        // As in a terminal.
        try await change(["upgrade"], named: nil, onLine: onLine)
    }

    /// Removes a package. An app's settings stay.
    /// - Parameters:
    ///   - package: The package.
    ///   - onLine: Gets each line as it's printed.
    public func uninstall(_ package: BrewPackage, onLine: @escaping @Sendable (String) -> Void) async throws {
        // As in a terminal.
        try await change(["uninstall", package.kind.option, package.name], named: package.name, onLine: onLine)
    }

    /// Runs a command that changes something, and throws why it didn't work.
    /// - Parameters:
    ///   - arguments: The command.
    ///   - name: The package it names, checked first.
    ///   - onLine: Gets each line as it's printed.
    private func change(
        _ arguments: [String], named name: String?, onLine: @escaping @Sendable (String) -> Void
    ) async throws {
        // Never an option in disguise.
        if let name, !BrewPackage.isSafe(name) { throw BrewFailure.said(name) }
        // Run.
        guard let result = await runner.run(arguments, onLine: onLine) else { throw BrewFailure.said("brew") }
        // The user stopped it.
        try Task.checkCancellation()
        // It worked.
        guard result.status != 0 else { return }
        // Why not.
        throw Self.failure(result.output, command: (["brew"] + arguments).joined(separator: " "))
    }

    /// Reads why a command failed.
    /// - Parameters:
    ///   - output: What it printed.
    ///   - command: The command, for a terminal.
    static func failure(_ output: String, command: String) -> BrewFailure {
        // Some apps install with administrator rights, and there's no terminal to ask for a password.
        if output.contains("sudo: a terminal is required") || output.contains("sudo: a password is required") {
            // The command to run there.
            return .needsTerminal(command)
        }
        // Each line.
        let lines = output.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
        // Homebrew marks the reason; the last line has to do otherwise.
        let reason = lines.first { $0.hasPrefix("Error:") }.map { String($0.dropFirst(6)) } ?? lines.last ?? ""
        // Without the mark.
        return .said(reason.trimmingCharacters(in: .whitespaces))
    }

    /// The names Homebrew finds.
    /// - Parameters:
    ///   - text: What to look for.
    ///   - kind: Which kind.
    private func names(matching text: String, kind: BrewKind) async -> [String] {
        // Nothing found ends with an error; then the output is empty.
        guard let result = await runner.run(["search", kind.option, text], onLine: nil), result.status == 0 else {
            return []
        }
        // One per line; headings start with an arrow.
        return result.output.split(whereSeparator: \.isWhitespace).map(String.init).filter(BrewPackage.isSafe)
    }

    /// Describes the first few names.
    /// - Parameters:
    ///   - names: The names, best first.
    ///   - kind: Which kind.
    private func details(_ names: [String], kind: BrewKind) async -> [BrewPackage] {
        // Nothing to describe.
        guard !names.isEmpty else { return [] }
        // In one go.
        let result = await runner.run(
            ["info", "--json=v2", kind.option] + names.prefix(Self.detailed), onLine: nil)
        // By name.
        let found = Dictionary(
            BrewPackage.parse(result?.output ?? "").map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first })
        // In Homebrew's order, with the bare name where there's no description.
        return names.prefix(Self.detailed).map { found[$0] ?? BrewPackage(name: $0, kind: kind) }
    }

    /// What can be updated first, then what the user asked for, then by name.
    /// - Parameter packages: The packages.
    static func sorted(_ packages: [BrewPackage]) -> [BrewPackage] {
        // Compared one thing at a time.
        packages.sorted { first, second in
            // Updates first.
            if first.isOutdated != second.isOutdated { return first.isOutdated }
            // Then the user's own.
            if first.isRequested != second.isRequested { return first.isRequested }
            // Then by name.
            return first.title.localizedStandardCompare(second.title) == .orderedAscending
        }
    }
}
