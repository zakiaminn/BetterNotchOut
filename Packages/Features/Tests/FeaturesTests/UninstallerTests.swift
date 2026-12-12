// Foundation provides files.
import Foundation
// Swift Testing.
import Testing

// The feature under test.
@testable import Uninstaller

/// Finds made-up files and remembers what was moved; nothing on disk is touched.
actor MemoryLeftovers: LeftoverFinding {
    /// The apps.
    private var current: [AppIdentity]
    /// Files by app.
    private let files: [String: [Leftover]]
    /// Files that can't be moved.
    private let locked: Set<String>
    /// What was moved.
    private(set) var trashed: [String] = []

    /// Creates the double.
    /// - Parameters:
    ///   - files: Each app's files, the app first.
    ///   - locked: Files that can't be moved.
    init(_ files: [(AppIdentity, [Leftover])], locked: Set<String> = []) {
        // The apps.
        current = files.map(\.0)
        // Their files.
        self.files = Dictionary(uniqueKeysWithValues: files.map { ($0.0.path, $0.1) })
        // Kept.
        self.locked = locked
    }

    /// The apps that are left.
    func apps() -> [AppIdentity] {
        // As they are.
        current
    }

    /// An app's files.
    /// - Parameter app: The app.
    func leftovers(of app: AppIdentity) -> [Leftover] {
        // As given.
        files[app.path] ?? []
    }

    /// Remembers what was moved.
    /// - Parameter paths: The files.
    func trash(_ paths: [String]) -> [String] {
        // Not the locked ones.
        trashed += paths.filter { !locked.contains($0) }
        // Apps that are gone.
        current.removeAll { trashed.contains($0.path) }
        // What stayed.
        return paths.filter(locked.contains)
    }
}

/// Whether a made-up app runs.
@MainActor
final class RunningFlag {
    /// It does, until a test says otherwise.
    var isRunning = true
}

/// The uninstaller: whose file is whose, and nothing moves without the user.
@MainActor
struct UninstallerTests {
    /// An app to remove.
    static let app = AppIdentity(name: "Paint", path: "/Applications/Paint.app", bundleID: "com.maker.Paint")

    /// Files are matched by whole parts of the bundle ID, and never taken from another app.
    @Test func matchesFiles() {
        // With a sibling whose ID begins with the same parts.
        let rule = LeftoverRule(app: Self.app, others: ["com.maker.Paint.Pro", "com.other.Tool"])
        // The app's.
        for name in [
            "com.maker.Paint", "com.maker.paint.plist", "com.maker.Paint.savedState", "com.maker.Paint.helper",
            "ABCDE12345.com.maker.Paint", "group.com.maker.Paint", "ABCDE12345.group.com.maker.Paint",
            "com.maker.Paint.binarycookies",
        ] {
            // Found.
            #expect(rule.matches(name, matchesName: false), "\(name)")
        }
        // Somebody else's.
        for name in [
            "com.maker.Paint.Pro", "com.maker.Paint.Pro.plist", "com.maker.PaintBrush", "com.maker", "maker.Paint",
            "com.other.Tool", "Paint", "Painter",
        ] {
            // Left alone.
            #expect(!rule.matches(name, matchesName: false), "\(name)")
        }
        // Its own folder by name, only where that's usual.
        #expect(rule.matches("Paint", matchesName: true) && !rule.matches("Painter", matchesName: true))
        // Two letters could be anything.
        #expect(
            !LeftoverRule(app: AppIdentity(name: "Go", path: "", bundleID: "x.y"), others: [])
                .matches("Go", matchesName: true))
        // An ID without a dot is too vague.
        #expect(
            !LeftoverRule(app: AppIdentity(name: "Tool", path: "", bundleID: "tool"), others: [])
                .matches("tool", matchesName: false))
    }

    /// The scanner finds an app's files in a made-up home folder, and only those.
    @Test func scansFolders() async throws {
        // A temporary Mac.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("uninstaller-\(UUID().uuidString)")
        // Gone afterwards.
        defer { try? FileManager.default.removeItem(at: root) }
        /// Makes a file with its folders.
        /// - Parameters:
        ///   - path: Where, under the root.
        ///   - data: What's in it.
        func make(_ path: String, _ data: Data = Data(repeating: 1, count: 5000)) throws {
            // The whole path.
            let url = root.appendingPathComponent(path)
            // Its folders.
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            // The file.
            try data.write(to: url)
        }
        /// An app's property list.
        /// - Parameter id: Its bundle ID.
        func info(_ id: String) throws -> Data {
            // As Xcode writes it.
            try PropertyListSerialization.data(
                fromPropertyList: ["CFBundleIdentifier": id, "CFBundleShortVersionString": "1.0"], format: .xml,
                options: 0)
        }
        // Two apps, one in a folder.
        try make("Apps/Paint.app/Contents/Info.plist", info("com.maker.Paint"))
        // The other one.
        try make("Apps/Maker/Paint Pro.app/Contents/Info.plist", info("com.maker.Paint.Pro"))
        // The first one's files.
        try make("Home/Library/Application Support/Paint/data")
        // Its settings.
        try make("Home/Library/Preferences/com.maker.Paint.plist")
        // Somebody else's.
        try make("Home/Library/Preferences/com.maker.Paint.Pro.plist")
        // For everyone.
        try make("Shared/LaunchDaemons/com.maker.Paint.helper.plist")
        // The scanner.
        let scanner = LeftoverScanner(
            home: root.path + "/Home", shared: root.path + "/Shared", appFolders: [root.path + "/Apps"])
        // Both apps.
        let apps = await scanner.apps()
        // By name.
        #expect(apps.map(\.name) == ["Paint", "Paint Pro"])
        // The first one's files.
        let files = await scanner.leftovers(of: try #require(apps.first))
        // The app first, then exactly its own.
        #expect(
            files.map { $0.path.replacingOccurrences(of: root.path, with: "") } == [
                "/Apps/Paint.app", "/Home/Library/Application Support/Paint",
                "/Home/Library/Preferences/com.maker.Paint.plist",
                "/Shared/LaunchDaemons/com.maker.Paint.helper.plist",
            ])
        // With their sizes.
        #expect(files.first?.isApp == true && files.allSatisfy { $0.size > 0 })
    }

    /// Only what's checked moves, a running app is asked to quit first, and what's refused stays.
    @Test func movesOnlyWhatsChosen() async throws {
        // Three files.
        let files = [
            Leftover(path: Self.app.path, size: 100, isApp: true), Leftover(path: "/a", size: 10, isApp: false),
            Leftover(path: "/b", size: 1, isApp: false),
        ]
        // One of them locked.
        let finder = MemoryLeftovers([(Self.app, files)], locked: ["/b"])
        // Whether the app runs.
        let running = RunningFlag()
        // A fresh context.
        let harness = FeatureHarness(UninstallerFeature.id)
        // The feature.
        let feature = UninstallerFeature(context: harness.context, finder: finder) { _ in running.isRunning }
        // Started: nothing is read.
        try await feature.start()
        // The tab opens.
        await feature.loadApps()
        // Search.
        feature.model.query = "pai"
        // Found.
        #expect(feature.model.shownApps == [Self.app])
        // Chosen.
        feature.pick(Self.app)
        // Everything is checked.
        #expect(await harness.eventually { feature.model.chosenSize == 111 })
        // Not this one.
        feature.model.chosen.remove("/a")
        // It runs: asked to quit, nothing moves.
        feature.trash()
        // Said.
        #expect(harness.said.count == 1 && !feature.model.isMoving)
        // Nothing moved.
        #expect(await finder.trashed.isEmpty)
        // It quit.
        running.isRunning = false
        // Again.
        feature.trash()
        // The locked one stays on screen.
        #expect(await harness.eventually { feature.model.refused == ["/b"] })
        // Only the app moved; the unchecked file didn't.
        #expect(await finder.trashed == [Self.app.path])
        // Both are still listed.
        #expect(feature.model.leftovers?.map(\.path) == ["/a", "/b"])
        // Stopped.
        await feature.stop()
        // Nothing left.
        #expect(harness.context.resources.isEmpty)
    }
}
