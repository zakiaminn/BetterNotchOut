// swift-tools-version: 6.0
// The tools version above selects the Swift 6 manifest API and the Swift 6 language mode.

// FileManager lists the feature directories.
import Foundation
// Brings in the manifest API (Package, Target, Product and friends).
import PackageDescription

// This manifest's folder, so the paths below work wherever the package is checked out.
let packageRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
// Where every feature target lives.
let sourcesRoot = packageRoot.appendingPathComponent("Sources")

/// Every feature directory under Sources/, except the `Features` umbrella itself.
///
/// Adding a feature is adding a folder: no list to edit here, in the umbrella or in the app
/// (see docs/adr/0001-feature-self-registration.md).
///
/// SwiftPM caches this manifest's result by its text, in a cache Xcode shares across projects, so
/// a local Xcode build can miss a folder added since this text last changed. `swift build` and
/// `swift test` take `--manifest-cache none`; for Xcode, editing any line of this file (this one too)
/// makes it look again. Fresh machines, like CI's, aren't affected. So name the newest folder here
/// when you add one: DesktopPet.
let featureNames: [String] = {
    // The entries in Sources/; an unreadable folder means no features.
    let entries = (try? FileManager.default.contentsOfDirectory(atPath: sourcesRoot.path)) ?? []
    // Keep visible directories other than the umbrella, in a stable order.
    return entries.filter { name in
        // Skip the umbrella and hidden files.
        guard name != "Features", !name.hasPrefix(".") else { return false }
        // Flag set by fileExists for directories.
        var isDirectory: ObjCBool = false
        // Only directories are targets.
        let exists = FileManager.default.fileExists(
            atPath: sourcesRoot.appendingPathComponent(name).path, isDirectory: &isDirectory)
        // Directories only.
        return exists && isDirectory.boolValue
    }.sorted()
}()

/// True when a feature has a Resources folder (its String Catalog, images…).
/// - Parameter name: The feature's directory name.
func hasResources(_ name: String) -> Bool {
    // Look for Sources/<name>/Resources.
    FileManager.default.fileExists(
        atPath: sourcesRoot.appendingPathComponent(name).appendingPathComponent("Resources").path)
}

// What every feature target imports.
let featureDependencies: [Target.Dependency] = [
    // The core: Feature protocol, context, settings, tabs.
    .product(name: "NotchKit", package: "NotchKit"),
    // The design system.
    .product(name: "NotchUI", package: "NotchUI"),
    // Low-level wrappers (each feature reaches private APIs only through these).
    .product(name: "SystemBridge", package: "SystemBridge"),
]

/// Extra libraries a single feature needs, by feature folder name. Add a line here rather than
/// reshaping the manifest, so parallel branches merge cleanly.
let featureExtras: [String: [Target.Dependency]] = [
    // Clipboard history lives in SQLite through GRDB (bulk data goes in SQLite, settings in UserDefaults); ⌃⌥C is a recordable shortcut.
    "Clipboard": [
        .product(name: "GRDB", package: "GRDB.swift"),
        .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
    ],
    // The palette answers sums, searches the web and translates the way those features do.
    "Palette": ["Calculator", "QuickSearch", "Translate"],
    // Selected text is searched and translated the same way.
    "TextActions": ["QuickSearch", "Translate"],
    // Replies go out the way quick messages do.
    "MessageReply": ["QuickMessage"],
    // The terminal itself: a screen, a parser and a PTY.
    "NotchTerminal": [.product(name: "SwiftTerm", package: "SwiftTerm")],
    // What a reply cost comes from the logs the AI Usage tab reads; a terminal's tab is found with a script.
    "AgentApprovals": ["AIUsage", "QuickMessage"],
    // A command's terminal is found the way an agent's is.
    "LongCommands": ["AgentApprovals"],
    // Updates for apps that came from Homebrew are found and installed the way that feature does.
    "AppUpdates": ["Homebrew"],
    // A snapped window goes straight to where that feature would move it.
    "WindowSnapping": ["WindowsBelow"],
]

/// The Features package: one target per feature, plus a `Features` umbrella the app links.
let package = Package(
    // The package name shown in Xcode and used by `swift test`.
    name: "Features",
    // English is the development language of each feature's String Catalog.
    defaultLocalization: "en",
    // macOS 14 Sonoma is the oldest system BetterNotchOut supports.
    platforms: [.macOS(.v14)],
    // The app links only the umbrella.
    products: [
        // Exposes the umbrella (and through it every feature) as one library.
        .library(name: "Features", targets: ["Features"])
    ],
    // Sibling packages.
    dependencies: [
        // The core.
        .package(path: "../NotchKit"),
        // The design system.
        .package(path: "../NotchUI"),
        // Low-level wrappers.
        .package(path: "../SystemBridge"),
        // SQLite stores (MIT; docs/adr/0004-grdb-for-local-stores.md).
        .package(url: "https://github.com/groue/GRDB.swift", exact: "7.9.0"),
        // The terminal (MIT; docs/adr/0008-swiftterm-for-the-notch-terminal.md).
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.21.0"),
        // Global shortcuts; the same pinned version NotchKit uses.
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "3.1.0"),
    ],
    // One target per feature folder, then the umbrella and the tests.
    targets: featureNames.map { name in
        // A feature target named after its folder, with its resources if it has any.
        .target(
            name: name, dependencies: featureDependencies + (featureExtras[name] ?? []),
            resources: hasResources(name) ? [.process("Resources")] : nil)
    } + [
        // The umbrella: depends on every feature so they all link into the app.
        .target(
            name: "Features",
            dependencies: [.product(name: "NotchKit", package: "NotchKit")]
                + featureNames.map { .target(name: $0) }),
        // Lifecycle tests run against every discovered feature; features' own tests import them.
        .testTarget(
            name: "FeaturesTests",
            dependencies: [
                "Features", .product(name: "NotchKit", package: "NotchKit"),
                .product(name: "NotchTestSupport", package: "NotchKit"),
                .product(name: "SystemBridge", package: "SystemBridge"),
            ] + featureNames.map { .target(name: $0) }),
    ]
)
