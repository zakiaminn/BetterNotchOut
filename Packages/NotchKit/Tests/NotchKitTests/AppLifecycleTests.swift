// Swift Testing provides the test macros.
import Testing

// The module under test, with access to its internals.
@testable import NotchKit

/// Which running apps count as another copy of this one.
@MainActor
struct AppLifecycleTests {
    /// The release and a build from source each look for the other, so only one of them runs.
    @Test func copiesKnowEachOther() {
        // The released app.
        let release = "io.github.zakiaminn.betternotchout"
        // A build from source; the same text as in Config/App.xcconfig.
        let source = "io.github.zakiaminn.betternotchout.dev"
        // The release looks for both.
        #expect(AppLifecycle.copies(of: release) == [release, source])
        // So does a build from source.
        #expect(AppLifecycle.copies(of: source) == [release, source])
        // A copy made for measuring runs beside both.
        #expect(AppLifecycle.copies(of: "test.copy") == ["test.copy"])
    }
}
