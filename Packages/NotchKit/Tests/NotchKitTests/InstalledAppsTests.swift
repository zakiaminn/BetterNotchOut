// Foundation makes the test folders.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The code under test.
@testable import NotchKit

/// Finding apps in folders.
@Suite("Installed apps")
struct InstalledAppsTests {
    /// Apps one level down count, each once; hidden and other files don't.
    @Test func findsApps() async throws {
        // A folder of its own.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: root) }
        // Three apps, a hidden one and a deep one.
        for path in ["Zebra.app", "Suite/Alpha.app", "Suite/Deep/Hidden.app", ".Secret.app", "Notes"] {
            // As empty folders.
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(path), withIntermediateDirectories: true)
        }
        // The same folder twice, and one that doesn't exist.
        let apps = await InstalledApps.all(in: [root.path, root.path, "/nowhere"])
        // By name.
        #expect(apps.map(\.name) == ["Alpha", "Zebra"])
        // With their paths.
        #expect(apps.first?.path == root.path + "/Suite/Alpha.app")
    }
}
