// Foundation provides bundles, JSON and XML.
import Foundation
// NotchKit provides the app list and web requests.
import NotchKit

/// What an installed app says about itself.
struct AppRecord: Equatable, Sendable {
    /// Its name.
    let name: String
    /// Where it is.
    let path: String
    /// Its bundle ID.
    let bundleID: String
    /// The version people see.
    let version: String
    /// The build number, which Sparkle compares.
    let build: String
    /// Where it looks for updates itself (Sparkle), if it does.
    let feed: URL?
    /// Whether it came from the App Store.
    let isFromAppStore: Bool

    /// Describes an app.
    /// - Parameters:
    ///   - name: Its name.
    ///   - path: Where it is.
    ///   - bundleID: Its bundle ID.
    ///   - version: The version people see.
    ///   - build: The build number.
    ///   - feed: Its Sparkle feed.
    ///   - isFromAppStore: Whether it came from the App Store.
    init(
        name: String, path: String = "", bundleID: String, version: String, build: String = "", feed: URL? = nil,
        isFromAppStore: Bool = false
    ) {
        // Kept.
        self.name = name
        // Kept.
        self.path = path
        // Kept.
        self.bundleID = bundleID
        // Kept.
        self.version = version
        // Kept.
        self.build = build
        // Kept.
        self.feed = feed
        // Kept.
        self.isFromAppStore = isFromAppStore
    }

    /// Reads an app from its bundle; nil when it has no bundle ID or version.
    /// - Parameter app: The app.
    init?(_ app: InstalledApp) {
        // Its property list, read from disk rather than kept in memory by Bundle.
        let contents = URL(fileURLWithPath: app.path).appendingPathComponent("Contents")
        // Parsed.
        guard let data = try? Data(contentsOf: contents.appendingPathComponent("Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            let bundleID = info["CFBundleIdentifier"] as? String,
            let version = (info["CFBundleShortVersionString"] ?? info["CFBundleVersion"]) as? String
        else { return nil }
        // Only encrypted feeds are asked.
        let feed = (info["SUFeedURL"] as? String).flatMap { URL(string: $0) }.flatMap {
            $0.scheme == "https" ? $0 : nil
        }
        // The App Store leaves a receipt.
        let receipt = contents.appendingPathComponent("_MASReceipt/receipt").path
        // Described.
        self.init(
            name: app.name, path: app.path, bundleID: bundleID, version: version,
            build: info["CFBundleVersion"] as? String ?? version, feed: feed,
            isFromAppStore: FileManager.default.fileExists(atPath: receipt))
    }

    /// Every app the user installed, off the main thread. macOS updates its own.
    static func installed() async -> [AppRecord] {
        // The two places people put apps.
        let apps = await InstalledApps.all(in: ["/Applications", NSHomeDirectory() + "/Applications"])
        // Each one's own words.
        return apps.compactMap { AppRecord($0) }
    }
}

/// Where an update comes from.
enum UpdateSource: String, Sendable {
    /// The App Store.
    case appStore
    /// The app's own feed.
    case sparkle
    /// Homebrew.
    case homebrew
}

/// One app with a newer version.
struct AppUpdate: Equatable, Identifiable, Sendable {
    /// Unique among updates.
    let id: String
    /// The app's name.
    let name: String
    /// Where the app is, for its icon; empty when unknown.
    let path: String
    /// Where the update comes from.
    let source: UpdateSource
    /// The installed version.
    let installed: String
    /// The newer one.
    let latest: String
    /// The App Store page, for App Store apps.
    let page: URL?

    /// Describes an update.
    /// - Parameters:
    ///   - id: Unique among updates.
    ///   - name: The app's name.
    ///   - path: Where the app is.
    ///   - source: Where the update comes from.
    ///   - installed: The installed version.
    ///   - latest: The newer one.
    ///   - page: The App Store page.
    init(
        id: String, name: String, path: String = "", source: UpdateSource, installed: String, latest: String,
        page: URL? = nil
    ) {
        // Kept.
        self.id = id
        // Kept.
        self.name = name
        // Kept.
        self.path = path
        // Kept.
        self.source = source
        // Kept.
        self.installed = installed
        // Kept.
        self.latest = latest
        // Kept.
        self.page = page
    }
}

/// Asks Apple which versions App Store apps have.
enum AppStoreLookup {
    /// How many apps one request asks about.
    static let batch = 40

    /// The request for some apps.
    /// - Parameters:
    ///   - bundleIDs: The apps.
    ///   - country: The user's country, e.g. "us"; versions can differ.
    static func request(for bundleIDs: [String], country: String) -> URLRequest? {
        // Apple's public lookup.
        var components = URLComponents(string: "https://itunes.apple.com/lookup")
        // Only Mac apps.
        components?.queryItems = [
            URLQueryItem(name: "bundleId", value: bundleIDs.joined(separator: ",")),
            URLQueryItem(name: "entity", value: "macSoftware"), URLQueryItem(name: "country", value: country),
        ]
        // Never an old answer.
        return components?.url.map { URLRequest(url: $0, cachePolicy: .reloadIgnoringLocalCacheData) }
    }

    /// Compares Apple's answer with what's installed.
    /// - Parameters:
    ///   - data: The answer.
    ///   - apps: The apps asked about.
    static func updates(in data: Data, for apps: [AppRecord]) -> [AppUpdate] {
        /// The whole answer.
        struct Answer: Decodable {
            /// One app.
            struct App: Decodable {
                /// Its bundle ID.
                var bundleId: String?
                /// Its version in the store.
                var version: String?
                /// Its number in the store.
                var trackId: Int?
            }
            /// The apps found.
            var results: [App]
        }
        // Read.
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return [] }
        // By bundle ID, which Apple sometimes writes differently.
        let found = Dictionary(
            answer.results.compactMap { app in app.bundleId.map { ($0.lowercased(), app) } },
            uniquingKeysWith: { first, _ in first })
        // Each app that has a newer version there.
        return apps.compactMap { app in
            // Its entry.
            guard let entry = found[app.bundleID.lowercased()], let latest = entry.version,
                AppVersion.isNewer(latest, than: app.version)
            else { return nil }
            // Its page in the App Store app.
            return AppUpdate(
                id: "appStore/\(app.bundleID)", name: app.name, path: app.path, source: .appStore,
                installed: app.version, latest: latest,
                page: entry.trackId.flatMap { URL(string: "macappstore://apps.apple.com/app/id\($0)") })
        }
    }
}

/// Reads the feeds apps with Sparkle publish.
enum Appcast {
    /// One version in a feed.
    struct Item: Equatable {
        /// The build number, which decides.
        var build = ""
        /// The version people see.
        var version = ""
        /// A channel such as "beta"; empty for everyone's.
        var channel = ""
        /// The oldest macOS it runs on; empty for any.
        var minimumSystem = ""
        /// The system it's for; empty for macOS.
        var system = ""
    }

    /// Every version in a feed, in the feed's order; damaged feeds give what could be read.
    /// - Parameter data: The feed.
    static func items(in data: Data) -> [Item] {
        // The reader.
        let reader = AppcastReader()
        // macOS's XML parser, which loads nothing else.
        let parser = XMLParser(data: data)
        // Reads into the reader.
        parser.delegate = reader
        // Never anything the feed points to.
        parser.shouldResolveExternalEntities = false
        // Read.
        _ = parser.parse()
        // What was found.
        return reader.items
    }

    /// The newest version this Mac can run that's meant for everyone, if it's newer than the
    /// installed one.
    /// - Parameters:
    ///   - items: The feed's versions.
    ///   - app: The installed app.
    ///   - system: This Mac's version of macOS.
    static func update(in items: [Item], for app: AppRecord, system: String) -> AppUpdate? {
        // For everyone, for macOS, and for this one.
        let fitting = items.filter { item in
            // No channel, the right system, and a macOS that's new enough.
            item.channel.isEmpty && (item.system.isEmpty || item.system == "macos")
                && !AppVersion.isNewer(item.minimumSystem, than: system) && !item.build.isEmpty
        }
        // The newest one.
        guard let newest = fitting.max(by: { AppVersion.isNewer($1.build, than: $0.build) }),
            AppVersion.isNewer(newest.build, than: app.build)
        else { return nil }
        // Described.
        return AppUpdate(
            id: "sparkle/\(app.bundleID)", name: app.name, path: app.path, source: .sparkle, installed: app.version,
            latest: newest.version.isEmpty ? newest.build : newest.version)
    }
}

/// Collects the versions while the XML parser walks a feed.
private final class AppcastReader: NSObject, XMLParserDelegate {
    /// What was found.
    var items: [Appcast.Item] = []
    /// The version being read, inside an `<item>`.
    private var current: Appcast.Item?
    /// The text of the element being read.
    private var text = ""

    /// An element begins.
    /// - Parameters:
    ///   - parser: The parser.
    ///   - elementName: Its name.
    ///   - namespaceURI: Unused.
    ///   - qName: Unused.
    ///   - attributes: Its attributes.
    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?,
        attributes: [String: String]
    ) {
        // Its text starts here.
        text = ""
        // By name.
        switch elementName {
        // A version.
        case "item": current = Appcast.Item()
        // The download, which carries the numbers in older feeds. Deltas have their own list after it.
        case "enclosure":
            // The build.
            if current?.build.isEmpty == true { current?.build = attributes["sparkle:version"] ?? "" }
            // The version.
            if current?.version.isEmpty == true { current?.version = attributes["sparkle:shortVersionString"] ?? "" }
            // The system.
            if current?.system.isEmpty == true { current?.system = attributes["sparkle:os"] ?? "" }
        // Nothing to keep.
        default: break
        }
    }

    /// Text inside an element, possibly in pieces.
    /// - Parameters:
    ///   - parser: The parser.
    ///   - string: A piece.
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        // Together.
        text += string
    }

    /// An element ends.
    /// - Parameters:
    ///   - parser: The parser.
    ///   - elementName: Its name.
    ///   - namespaceURI: Unused.
    ///   - qName: Unused.
    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?
    ) {
        // Its text.
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // By name.
        switch elementName {
        // The numbers as elements, which win.
        case "sparkle:version": current?.build = value
        // The version people see.
        case "sparkle:shortVersionString": current?.version = value
        // Not for everyone.
        case "sparkle:channel": current?.channel = value
        // The oldest macOS.
        case "sparkle:minimumSystemVersion": current?.minimumSystem = value
        // The version is complete.
        case "item":
            // Kept.
            if let current { items.append(current) }
            // The next one.
            current = nil
        // Nothing to keep.
        default: break
        }
    }
}
