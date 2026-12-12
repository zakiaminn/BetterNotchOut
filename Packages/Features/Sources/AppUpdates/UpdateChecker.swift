// Foundation provides requests.
import Foundation
// Homebrew provides the list of outdated apps.
import Homebrew
// NotchKit provides web requests.
import NotchKit

/// Looks for updates in the App Store, the apps' own feeds and Homebrew (SYS-10).
struct UpdateChecker: Sendable {
    /// How many feeds are asked at the same time.
    static let width = 6

    /// Lists the installed apps.
    var apps: @Sendable () async -> [AppRecord] = { await AppRecord.installed() }
    /// Asks the web.
    var web: any HTTPFetching = URLSessionFetcher()
    /// Asks Homebrew.
    var brew = BrewClient()
    /// The user's country, for the App Store.
    var country = (Locale.current.region?.identifier ?? "US").lowercased()
    /// This Mac's version of macOS.
    var system: String = {
        // As numbers.
        let version = ProcessInfo.processInfo.operatingSystemVersion
        // As feeds write it.
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }()

    /// Every update there is, by name, with each app listed once.
    func check() async -> [AppUpdate] {
        // What's installed.
        let apps = await apps()
        // The App Store.
        async let store = storeUpdates(for: apps.filter(\.isFromAppStore))
        // The feeds; App Store apps don't use theirs.
        async let feeds = feedUpdates(for: apps.filter { !$0.isFromAppStore && $0.feed != nil })
        // Homebrew.
        async let casks = brewUpdates()
        // Homebrew first: it can update in place.
        return Self.merged(await casks + store + feeds)
    }

    /// The updates by name, with each app listed once, under the first source that has it.
    /// - Parameter updates: The updates, the preferred source first.
    static func merged(_ updates: [AppUpdate]) -> [AppUpdate] {
        // The names seen.
        var seen = Set<String>()
        // The first of each.
        let unique = updates.filter { seen.insert($0.name.lowercased()).inserted }
        // By name.
        return unique.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Asks Apple, a few dozen apps at a time.
    /// - Parameter apps: The App Store apps.
    private func storeUpdates(for apps: [AppRecord]) async -> [AppUpdate] {
        // The updates.
        var updates: [AppUpdate] = []
        // Each group.
        for start in stride(from: 0, to: apps.count, by: AppStoreLookup.batch) {
            // Its apps.
            let group = Array(apps[start..<min(start + AppStoreLookup.batch, apps.count)])
            // Ask; without an answer there's nothing to say.
            guard let request = AppStoreLookup.request(for: group.map(\.bundleID), country: country),
                let data = try? await web.successfulData(for: request)
            else { continue }
            // Compared.
            updates += AppStoreLookup.updates(in: data, for: group)
        }
        // All of them.
        return updates
    }

    /// Asks each app's own feed, a few at a time.
    /// - Parameter apps: The apps with a feed.
    private func feedUpdates(for apps: [AppRecord]) async -> [AppUpdate] {
        // Side by side.
        await withTaskGroup(of: AppUpdate?.self) { group in
            // The apps left.
            var waiting = apps.makeIterator()
            // The updates.
            var updates: [AppUpdate] = []
            /// Asks the next app's feed.
            func askNext() {
                // Nobody left.
                guard let app = waiting.next(), let feed = app.feed else { return }
                // In the group.
                group.addTask { [web, system] in
                    // Never an old answer.
                    let request = URLRequest(url: feed, cachePolicy: .reloadIgnoringLocalCacheData)
                    // Without an answer there's nothing to say.
                    guard let data = try? await web.successfulData(for: request) else { return nil }
                    // Compared.
                    return Appcast.update(in: Appcast.items(in: data), for: app, system: system)
                }
            }
            // The first few.
            for _ in 0..<Self.width { askNext() }
            // As each one answers, the next one is asked.
            for await update in group {
                // Kept.
                if let update { updates.append(update) }
                // On.
                askNext()
            }
            // All of them.
            return updates
        }
    }

    /// Asks Homebrew which apps it can update.
    private func brewUpdates() async -> [AppUpdate] {
        // Nothing to ask.
        guard brew.isInstalled else { return [] }
        // Newer lists first.
        await brew.refreshLists()
        // The apps with a newer version; tools have their own tab.
        return await brew.installed().filter { $0.kind == .cask && $0.isOutdated }.map { package in
            // Described.
            AppUpdate(
                id: "homebrew/\(package.name)", name: package.title, path: "/Applications/\(package.title).app",
                source: .homebrew, installed: package.installed ?? "", latest: package.latest)
        }
    }
}
