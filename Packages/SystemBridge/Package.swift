// swift-tools-version: 6.0
// The tools version above selects the Swift 6 manifest API and the Swift 6 language mode.

// Brings in the manifest API (Package, Target, Product and friends).
import PackageDescription

/// SystemBridge wraps every private or low-level macOS API the app touches.
///
/// Each wrapper lives in its own file, checks availability at runtime and has a kill switch,
/// so a macOS update that breaks a private API turns one feature off instead of crashing the app.
let package = Package(
    // The package name shown in Xcode and used by `swift test`.
    name: "SystemBridge",
    // macOS 14 Sonoma is the oldest system BetterNotchOut supports.
    platforms: [.macOS(.v14)],
    // What other packages, the app and the helper link against.
    products: [
        // Exposes the SystemBridge target as a library product.
        .library(name: "SystemBridge", targets: ["SystemBridge"]),
        // What the app and the privileged helper share; the helper links only this.
        .library(name: "HelperInterface", targets: ["HelperInterface"]),
    ],
    // The package's own targets.
    targets: [
        // The helper's commands and the System Management Controller, small enough to run as root.
        .target(name: "HelperInterface"),
        // The wrappers themselves.
        .target(name: "SystemBridge", dependencies: ["HelperInterface"]),
        // Unit tests for the availability and kill-switch pattern.
        .testTarget(name: "SystemBridgeTests", dependencies: ["SystemBridge", "HelperInterface"]),
    ]
)
