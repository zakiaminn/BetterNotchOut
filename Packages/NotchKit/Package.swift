// swift-tools-version: 6.0
// The tools version above selects the Swift 6 manifest API and the Swift 6 language mode.

// Brings in the manifest API (Package, Target, Product and friends).
import PackageDescription

/// NotchKit is the core: displays and notch geometry, the NotchPanel window, the island state
/// machine, the feature registry, the settings store and window, the permissions center, global
/// shortcuts, logging and app-level plumbing (login item, restart, force quit).
let package = Package(
    // The package name shown in Xcode and used by `swift test`.
    name: "NotchKit",
    // English is the development language of the package's String Catalog.
    defaultLocalization: "en",
    // macOS 14 Sonoma is the oldest system BetterNotchOut supports.
    platforms: [.macOS(.v14)],
    // The single library the app and the Features package link against.
    products: [
        // Exposes the NotchKit target as a library product.
        .library(name: "NotchKit", targets: ["NotchKit"]),
        // Settings in memory, for this package's tests and the features'; the app doesn't link it.
        .library(name: "NotchTestSupport", targets: ["NotchTestSupport"]),
    ],
    // Other packages NotchKit builds on.
    dependencies: [
        // The design system (shapes, motion, metrics).
        .package(path: "../NotchUI"),
        // Low-level and private API wrappers.
        .package(path: "../SystemBridge"),
        // What the app and the keeper agree on. The keeper itself isn't linked (docs/adr/0014).
        .package(path: "../Keeper"),
        // Global hotkeys and the shortcut recorder (MIT). Pinned exactly for reproducible builds.
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts", exact: "3.1.0"),
    ],
    // The package's own targets.
    targets: [
        // The core library.
        .target(
            // Target name, matching Sources/NotchKit.
            name: "NotchKit",
            // Libraries the core imports.
            dependencies: [
                // Shapes, motion, palette.
                .product(name: "NotchUI", package: "NotchUI"),
                // Accessibility and private framework wrappers.
                .product(name: "SystemBridge", package: "SystemBridge"),
                // The keeper's messages.
                .product(name: "KeeperInterface", package: "Keeper"),
                // Hotkeys.
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
            ],
            // The String Catalog with every user-facing string in the core.
            resources: [.process("Resources")]
        ),
        // Unit tests: geometry, state machine, settings, registry lifecycle, catalog search.
        .testTarget(
            name: "NotchKitTests",
            dependencies: ["NotchKit", "NotchTestSupport", .product(name: "KeeperInterface", package: "Keeper")]),
        // What tests share.
        .target(name: "NotchTestSupport", path: "Tests/TestSupport"),
    ]
)
