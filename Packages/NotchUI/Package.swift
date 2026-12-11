// swift-tools-version: 6.0
// The tools version above selects the Swift 6 manifest API and the Swift 6 language mode.

// Brings in the manifest API (Package, Target, Product and friends).
import PackageDescription

/// NotchUI is the design system: island shapes, the shared motion system, metrics and palette.
///
/// It has no dependencies on the rest of the app, so any feature can use it.
let package = Package(
    // The package name shown in Xcode and used by `swift test`.
    name: "NotchUI",
    // macOS 14 Sonoma is the oldest system BetterNotchOut supports.
    platforms: [.macOS(.v14)],
    // The single library other packages and the app link against.
    products: [
        // Exposes the NotchUI target as a library product.
        .library(name: "NotchUI", targets: ["NotchUI"])
    ],
    // The package's own targets.
    targets: [
        // Shapes, motion, metrics and colors.
        .target(name: "NotchUI"),
        // Unit tests for the motion system and shape geometry.
        .testTarget(name: "NotchUITests", dependencies: ["NotchUI"]),
    ]
)
