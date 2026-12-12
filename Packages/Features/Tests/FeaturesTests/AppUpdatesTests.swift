// Foundation provides URLs and dates.
import Foundation
// NotchKit provides canned web answers.
import NotchKit
// SystemBridge provides tool results.
import SystemBridge
// Swift Testing.
import Testing

// The features under test.
@testable import AppUpdates
// Homebrew.
@testable import Homebrew

/// A Homebrew that runs nothing: answers come from a script, and commands are remembered.
actor ScriptedBrew: BrewRunning {
    /// Always there.
    nonisolated let isInstalled: Bool
    /// The answers by the command's first words.
    private var answers: [String: SystemTool.Result]
    /// Every command, in order.
    private(set) var commands: [String] = []

    /// Creates the double.
    /// - Parameters:
    ///   - answers: The answers by the command's beginning.
    ///   - isInstalled: Whether Homebrew is there.
    init(_ answers: [String: SystemTool.Result] = [:], isInstalled: Bool = true) {
        // Kept.
        self.answers = answers
        // Kept.
        self.isInstalled = isInstalled
    }

    /// Changes an answer.
    /// - Parameters:
    ///   - beginning: The command's beginning.
    ///   - result: The answer.
    func answer(_ beginning: String, with result: SystemTool.Result) {
        // Kept.
        answers[beginning] = result
    }

    /// Remembers the command and gives the answer with the longest matching beginning.
    /// - Parameters:
    ///   - arguments: The command.
    ///   - onLine: Gets one line.
    func run(_ arguments: [String], onLine: (@Sendable (String) -> Void)?) -> SystemTool.Result? {
        // As one text.
        let command = arguments.joined(separator: " ")
        // Remembered.
        commands.append(command)
        // Something to show.
        onLine?("working")
        // The best match.
        let key = answers.keys.filter { command.hasPrefix($0) }.max { $0.count < $1.count }
        // Or nothing to say.
        return key.flatMap { answers[$0] } ?? SystemTool.Result(status: 0, output: "")
    }
}

/// Homebrew's lists and jobs, and updates from all three sources.
@MainActor
struct AppUpdatesTests {
    /// What `brew info --json=v2 --installed` answers, with a warning before it.
    static let installedJSON = """
        Warning: something unrelated
        {"formulae":[
          {"full_name":"ripgrep","desc":"Search tool","versions":{"stable":"15.0"},
           "installed":[{"version":"14.1","installed_on_request":true}],"outdated":true},
          {"full_name":"pcre2","desc":null,"versions":{"stable":"10.4"},
           "installed":[{"version":"10.4","installed_on_request":false}],"outdated":false}],
         "casks":[
          {"token":"rectangle","name":["Rectangle"],"desc":"Window manager","version":"0.90,99",
           "installed":"0.80,90","outdated":true}]}
        """

    /// Homebrew's answer becomes packages: updates first, then the user's own, then the rest.
    @Test func readsPackages() {
        // Read and sorted.
        let packages = BrewClient.sorted(BrewPackage.parse(Self.installedJSON))
        // In order.
        #expect(packages.map(\.name) == ["rectangle", "ripgrep", "pcre2"])
        // The checksum after the comma is gone.
        #expect(packages.first?.installed == "0.80" && packages.first?.latest == "0.90")
        // Both versions are shown.
        #expect(packages.first.map(HomebrewTab.versions) == "0.80 → 0.90")
        // Not an answer.
        #expect(BrewPackage.parse("Error: nothing").isEmpty)
    }

    /// Nothing that could be an option or a path reaches `brew`.
    @Test func refusesOddNames() async {
        // Names Homebrew uses.
        #expect(["ripgrep", "python@3.14", "oven-sh/bun/bun", "gtk+3"].allSatisfy(BrewPackage.isSafe))
        // Names it doesn't.
        #expect(!["--force", "", "a b", "../x", "/etc/passwd", "a;b", "a/b/c/d"].contains(where: BrewPackage.isSafe))
        // A Homebrew that remembers.
        let brew = ScriptedBrew()
        // Asked for something odd.
        await #expect(throws: BrewFailure.self) {
            // Refused before it starts.
            try await BrewClient(runner: brew).install(BrewPackage(name: "--help", kind: .cask)) { _ in }
        }
        // Nothing found either.
        #expect(await BrewClient(runner: brew).search("--help").isEmpty)
        // Nothing ran.
        #expect(await brew.commands.isEmpty)
    }

    /// Why a command failed is said in Homebrew's words, or sends the user to a terminal.
    @Test func explainsFailures() {
        // The marked line.
        #expect(BrewClient.failure("==> Fetching\nError: No such cask\nhint", command: "") == .said("No such cask"))
        // Or the last one.
        #expect(BrewClient.failure("one\ntwo\n", command: "") == .said("two"))
        // A password is needed.
        #expect(
            BrewClient.failure("sudo: a terminal is required to read the password", command: "brew install x")
                == .needsTerminal("brew install x"))
    }

    /// Searching describes what was found; installing runs one job and then reads again.
    @Test func searchesAndInstalls() async throws {
        // A cask named after the search.
        let brew = ScriptedBrew([
            "info --json=v2 --installed": .init(status: 0, output: Self.installedJSON),
            "search --cask rect": .init(status: 0, output: "rectangle\nrectangle-pro\n"),
            "search --formula rect": .init(status: 1, output: "Error: No formulae found"),
            "info --json=v2 --cask rectangle": .init(
                status: 0, output: #"{"casks":[{"token":"rectangle-pro","name":["Rectangle Pro"],"version":"3"}]}"#),
        ])
        // A fresh context.
        let harness = FeatureHarness(HomebrewFeature.id)
        // The feature.
        let feature = HomebrewFeature(context: harness.context, client: BrewClient(runner: brew))
        // Started: Homebrew wasn't asked.
        try await feature.start()
        // Nothing ran.
        #expect(await brew.commands.isEmpty)
        // The tab opens.
        await feature.model.load()
        // Two things can be updated.
        #expect(feature.model.outdatedCount == 2)
        // Type.
        feature.model.query = "rect"
        // Found, also the one without a description.
        #expect(
            await harness.eventually { feature.model.found?.map(\.title) == ["rectangle", "Rectangle Pro"] })
        // Install the second one.
        feature.model.install(BrewPackage(name: "rectangle-pro", kind: .cask, title: "Rectangle Pro"))
        // A second job has to wait.
        feature.model.upgradeAll()
        // Done, and said.
        #expect(await harness.eventually { harness.said == ["Installing Rectangle Pro: done"] })
        // One job ran.
        #expect(await brew.commands.contains("install --cask rectangle-pro"))
        // Not the other.
        #expect(await !brew.commands.contains("upgrade"))
        // One that fails.
        await brew.answer("upgrade", with: .init(status: 1, output: "Error: No space"))
        // Again.
        feature.model.upgradeAll()
        // Said why.
        #expect(await harness.eventually { feature.model.failure == .said("No space") && feature.model.job == nil })
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }

    /// Versions compare the way people read them.
    @Test func versions() {
        // Newer.
        for (new, old) in [("1.10", "1.9"), ("2.0", "2.0 beta 3"), ("2", "1.9.9"), ("v1.3", "1.2"), ("1.2b2", "1.2b1")]
        {
            // One way.
            #expect(AppVersion.isNewer(new, than: old), "\(new) > \(old)")
            // Not the other.
            #expect(!AppVersion.isNewer(old, than: new), "\(old) < \(new)")
        }
        // The same.
        #expect(!AppVersion.isNewer("1.2.0", than: "1.2") && !AppVersion.isNewer("1.2", than: "1.2.0"))
        // With a build number after it.
        #expect(!AppVersion.isNewer("1.2 (99)", than: "1.2 (1)"))
    }

    /// A feed offers only what's meant for everyone and runs on this Mac.
    @Test func readsFeeds() {
        // Numbers as attributes, as elements, a beta, one for a newer macOS and one for Windows.
        let feed = """
            <?xml version="1.0"?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>
            <item><title>Old</title>
              <enclosure url="https://x.test/a.zip" sparkle:version="10" sparkle:shortVersionString="1.0"/></item>
            <item><sparkle:version>20</sparkle:version><sparkle:shortVersionString>2.0</sparkle:shortVersionString>
              <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
              <enclosure url="https://x.test/b.zip"/></item>
            <item><sparkle:version>30</sparkle:version><sparkle:channel>beta</sparkle:channel></item>
            <item><sparkle:version>40</sparkle:version><sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion></item>
            <item><enclosure sparkle:version="50" sparkle:os="windows"/></item>
            </channel></rss>
            """
        // Read.
        let items = Appcast.items(in: Data(feed.utf8))
        // All five.
        #expect(items.map(\.build) == ["10", "20", "30", "40", "50"])
        // An app with build 10.
        let app = AppRecord(name: "App", bundleID: "x.app", version: "1.0", build: "10")
        // Version 2.0 it is.
        #expect(Appcast.update(in: items, for: app, system: "14.5.0")?.latest == "2.0")
        // Already there.
        let newest = AppRecord(name: "App", bundleID: "x.app", version: "2.0", build: "20")
        // Nothing.
        #expect(Appcast.update(in: items, for: newest, system: "14.5.0") == nil)
        // Not a feed.
        #expect(Appcast.items(in: Data("<html".utf8)).isEmpty)
    }

    /// All three sources end up in one list, each app once, and nobody is asked too much.
    @Test func mergesSources() async {
        // What's installed.
        let apps = [
            AppRecord(name: "Store App", bundleID: "x.Store", version: "1.0", isFromAppStore: true),
            AppRecord(
                name: "Feed App", bundleID: "x.feed", version: "1.0", build: "1",
                feed: URL(string: "https://x.test/feed")),
            AppRecord(
                name: "Rectangle", bundleID: "x.rectangle", version: "0.80", build: "1",
                feed: URL(string: "https://x.test/feed")),
            AppRecord(name: "Quiet App", bundleID: "x.quiet", version: "1.0"),
        ]
        // Canned answers.
        let web = FixtureFetcher { request in
            // The address.
            let url = request.url?.absoluteString ?? ""
            // Apple is asked only about the App Store app.
            if url.hasPrefix("https://itunes.apple.com/lookup?bundleId=x.Store&") {
                // A newer version, with the bundle ID written differently.
                return .text(#"{"results":[{"bundleId":"X.store","version":"1.1","trackId":7}]}"#)
            }
            // The feed.
            return url == "https://x.test/feed"
                ? .text("<rss><item><sparkle:version>2</sparkle:version></item></rss>") : nil
        }
        // With Homebrew's answer.
        let checker = UpdateChecker(
            apps: { apps }, web: web,
            brew: BrewClient(
                runner: ScriptedBrew(["info --json=v2 --installed": .init(status: 0, output: Self.installedJSON)])),
            country: "us", system: "14.5.0")
        // Looked.
        let updates = await checker.check()
        // By name, each once; Homebrew wins over Rectangle's own feed. Tools aren't apps.
        #expect(updates.map(\.name) == ["Feed App", "Rectangle", "Store App"])
        // Their sources.
        #expect(updates.map(\.source) == [.sparkle, .homebrew, .appStore])
        // The store's page.
        #expect(updates.last?.page?.absoluteString == "macappstore://apps.apple.com/app/id7")
    }

    /// Nothing is asked until the tab opens or a day is over; Homebrew apps update in place.
    @Test func featureAsksOnlyWhenWanted() async throws {
        // Homebrew with one app to update.
        let brew = ScriptedBrew(["info --json=v2 --installed": .init(status: 0, output: Self.installedJSON)])
        // A fresh context.
        let harness = FeatureHarness(AppUpdatesFeature.id)
        // The feature.
        let feature = AppUpdatesFeature(
            context: harness.context,
            checker: UpdateChecker(
                apps: { [] }, web: FixtureFetcher { _ in nil }, brew: BrewClient(runner: brew), country: "us",
                system: "14.0.0"))
        // Started.
        try await feature.start()
        // Nothing ran, and no timer waits.
        #expect(await brew.commands.isEmpty)
        // None.
        #expect(harness.context.resources.count(of: .timer) == 0)
        // Daily checks on.
        harness.settings[AppUpdatesSettings.checksDaily] = true
        // Now one does.
        #expect(harness.context.resources.count(of: .timer) == 1)
        // A day is over.
        feature.checkDaily()
        // Looked, and said.
        #expect(await harness.eventually { harness.said == ["1 app update"] })
        // Not again the same day.
        feature.checkDaily()
        // Nor when the tab opens right after.
        feature.checkIfOld()
        // Nobody is looking.
        #expect(!feature.model.isChecking)
        // The update.
        let update = try #require(feature.model.updates?.first)
        // Updated here.
        feature.update(update)
        // Off the list.
        #expect(await harness.eventually { feature.model.updates?.isEmpty == true && feature.model.installing == nil })
        // By Homebrew.
        #expect(await brew.commands.last == "upgrade --cask rectangle")
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }
}
