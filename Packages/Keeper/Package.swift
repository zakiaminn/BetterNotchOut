// swift-tools-version: 6.0
// The tools version above selects the Swift 6 manifest API and the Swift 6 language mode.

// Brings in the manifest API (Package, Target, Product and friends).
import PackageDescription

/// The keeper: a very small program inside the app that is the only one to read and write the app's secrets in the
/// login keychain (docs/adr/0014).
///
/// macOS ties a secret to the exact file of the program that stored it, so this file must stay the same in every
/// release. The finished one is in `Signed/` and that's the one that ships; the app is never built with a new one.
/// Changing anything in `Sources/` or `Service/` makes `Scripts/ci.sh` fail until somebody has read
/// "The day it has to change" in docs/adr/0014.
let package = Package(
    // The package name shown in Xcode and used by `swift test`.
    name: "Keeper",
    // The same as the app.
    platforms: [.macOS(.v14)],
    // What the app links.
    products: [
        // Only what both sides agree on.
        .library(name: "KeeperInterface", targets: ["KeeperInterface"])
    ],
    // The package's own targets.
    targets: [
        // The names of messages, who may send them, and how a secret is packed.
        .target(name: "KeeperInterface"),
        // Everything the keeper does.
        .target(name: "KeeperCore", dependencies: ["KeeperInterface"]),
        // Starts it.
        .executableTarget(name: "BetterNotchOutKeeper", dependencies: ["KeeperCore"]),
        // Tests with a keychain in memory.
        .testTarget(name: "KeeperCoreTests", dependencies: ["KeeperCore", "KeeperInterface"]),
    ]
)
