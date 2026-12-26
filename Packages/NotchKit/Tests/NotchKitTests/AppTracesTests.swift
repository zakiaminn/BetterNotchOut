// Foundation provides FileManager and regular expressions.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Compares the list of everything the app leaves on a Mac with the source code.
///
/// These tests fail on purpose when somebody writes a new kind of file, setting or secret. The way to fix them
/// is to add it to `AppTraces` (and to ADR 0011), which is what makes backup, reset and uninstall know it.
@Suite("Everything the app leaves behind")
struct AppTracesTests {
    /// Where a source file puts what it writes.
    enum Destination {
        /// In the app's own folder, as listed in `AppTraces.files`.
        case listed([String])
        /// Somewhere else, and why that's fine.
        case elsewhere(String)
    }

    /// Every source file that writes, moves or deletes files, and where.
    static let writers: [String: Destination] = [
        // The features' own files.
        "AIUsage/AIUsageFeature.swift": .listed(["aiUsage/usage.json", "aiUsage/warnings.json"]),
        "Activity/ActivityFeature.swift": .listed(["activity/history.json"]),
        "AgentApprovals/AgentApprovalsFeature.swift": .listed(["agents"]),
        "AgentApprovals/HookScript.swift": .listed(["agents"]),
        "AgentApprovals/StandingApprovals.swift": .listed(["agents"]),
        "Clipboard/ClipboardStore.swift": .listed(["Clipboard"]),
        "DesktopPet/DesktopPetFeature.swift": .listed(["desktopPet/pets.json"]),
        "DesktopWidgets/DesktopWidgetsFeature.swift": .listed(["desktopWidgets/widgets.json"]),
        "LongCommands/LongCommandsFeature.swift": .listed(["longCommands"]),
        "LongCommands/ShellHook.swift": .listed(["longCommands"]),
        "NetworkHistory/NetworkHistoryFeature.swift": .listed(["networkHistory/traffic.json"]),
        "Palette/PaletteFeature.swift": .listed(["palette/rates.json"]),
        "ScreenTime/ScreenTimeFeature.swift": .listed(["screenTime/usage.json"]),
        "YearInReview/SharePicture.swift": .elsewhere("A picture, where the user wants it."),
        "YearInReview/YearKeeper.swift": .listed(["yearInReview/months.json"]),
        "Screenshots/ScreenshotsFeature.swift": .listed(["screenshots/recent.json"]),
        "Shelf/DriveMonitor.swift": .listed(["Shelf"]),
        "Shelf/LocalSendServer.swift": .listed(["Shelf"]),
        "Shelf/ShelfFeature.swift": .listed(["Shelf"]),
        "Shelf/ShelfStore.swift": .listed(["Shelf"]),
        "SongID/SongIDFeature.swift": .listed(["songID/library.json"]),
        "Teleprompter/TeleprompterFeature.swift": .listed(["teleprompter/script.json"]),
        "Housekeeping/SettingsSync.swift": .listed(["settingsSync/state.json"]),
        "Feedback/CrashLogs.swift": .listed(["feedback"]),
        // Tools the others use.
        "Languages/LanguagePack.swift": .listed(["languages"]),
        "Languages/Languages.swift": .listed([]),
        "Support/ConfigFileEditor.swift": .elsewhere("Other programs' settings; the caller's hook undoes it."),
        "Support/FeatureDataFile.swift": .elsewhere("Writes for its callers, which are listed."),
        "Support/LocalSocketServer.swift": .elsewhere("Sockets in its callers' folders."),
        "Settings/SettingsStore.swift": .elsewhere("Settings, which have a list of their own."),
        // The housekeeping itself.
        "Housekeeping/Housekeeper.swift": .elsewhere("Deletes what's listed."),
        "Housekeeping/SettingsBackup.swift": .elsewhere("Puts back what's listed."),
        "Housekeeping/BackupPage.swift": .elsewhere("A backup, where the user wants it."),
        "Housekeeping/SyncedSettings.swift": .elsewhere("iCloud Drive, which uninstalling asks about."),
        "Clipboard/SavedSync.swift": .elsewhere("iCloud Drive, which uninstalling asks about."),
        // Copies in the temporary folder.
        "Clipboard/HistoryImporter.swift": .elsewhere("A temporary copy, deleted after reading."),
        "SongID/SongIDServices.swift": .elsewhere("A temporary recording, deleted after the search."),
        // The user's own documents, which stay.
        "Obsidian/ObsidianFiles.swift": .elsewhere("The user's notes."),
        "ScreenRecorder/ScreenRecorderFeature.swift": .elsewhere("The user's recordings."),
        "SystemBridge/ScreenRecordingBridge.swift": .elsewhere("The user's recordings."),
        "Screenshots/MarkupEditor.swift": .elsewhere("The user's screenshots."),
        "Shelf/ArchiveTools.swift": .elsewhere("The user's files."),
        "Shelf/DocumentTools.swift": .elsewhere("The user's files."),
        "Shelf/ImageTools.swift": .elsewhere("The user's files."),
        "Uninstaller/Leftovers.swift": .elsewhere("Moves other apps' files to the Trash."),
    ]

    /// Calls that write, move or delete a file.
    static let writing =
        #"FeatureDataFile(<\w+>)?\(|\.write\(to:|createDirectory\(|createFile\(|copyItem\(|moveItem\(|"#
        + #"DatabaseQueue\(|DatabasePool\(|writePrivately|makePrivateFolder|replaceItem|"#
        + #"CGImageDestinationCreateWithURL|AVAssetWriter\(|trashItem|removeItem\("#

    /// The `Packages` folder this test was built from.
    static let packages = URL(fileURLWithPath: #filePath)
        // The file, its folder, "Tests" and "NotchKit".
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Every source file of the app by "folder/name.swift", without its comments.
    static let sources: [String: String] = {
        // What was found.
        var result: [String: String] = [:]
        // The app itself, and each package's sources but not their tests.
        let folders =
            ["Features", "NotchKit", "NotchUI", "SystemBridge"].map {
                // Its sources.
                packages.appendingPathComponent("\($0)/Sources")
            }
            + ["App/Sources", "App/Updater"].map { packages.deletingLastPathComponent().appendingPathComponent($0) }
        // Each of them.
        for folder in folders {
            // Everything inside.
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
            // Swift only.
            while let file = files?.nextObject() as? URL {
                // Readable source.
                guard file.pathExtension == "swift", let text = try? String(contentsOf: file, encoding: .utf8) else {
                    // The next one.
                    continue
                }
                // Lines that aren't comments.
                let code = text.split(separator: "\n").filter {
                    // Every line of code has a comment above it.
                    !$0.drop(while: \.isWhitespace).hasPrefix("//")
                }
                // By its folder and name, which is unique.
                let name = "\(file.deletingLastPathComponent().lastPathComponent)/\(file.lastPathComponent)"
                // Kept.
                result[name] = code.joined(separator: "\n")
            }
        }
        // All of them.
        return result
    }()

    /// The first group of every match in all sources.
    /// - Parameter pattern: A regular expression with one group.
    static func matches(_ pattern: String) throws -> Set<String> {
        // Compiled once.
        let expression = try NSRegularExpression(pattern: pattern)
        // What was found.
        var found: Set<String> = []
        // Each file.
        for text in sources.values {
            // As Foundation counts it.
            let whole = NSRange(text.startIndex..., in: text)
            // Each match.
            for match in expression.matches(in: text, range: whole) {
                // Its group.
                if let range = Range(match.range(at: 1), in: text) { found.insert(String(text[range])) }
            }
        }
        // Each once.
        return found
    }

    /// Every file that writes something is in the table above, and nothing else is.
    @Test func everyWriterIsKnown() throws {
        // The sources were found at all.
        #expect(Self.sources.count > 300)
        // Those that write.
        let expression = try NSRegularExpression(pattern: Self.writing)
        // By name.
        let found = Self.sources.filter {
            // At least one call.
            expression.firstMatch(in: $0.value, range: NSRange($0.value.startIndex..., in: $0.value)) != nil
        }
        // New ones need a look.
        #expect(Set(found.keys).subtracting(Self.writers.keys).sorted() == [])
        // Old ones have to go from the table.
        #expect(Set(Self.writers.keys).subtracting(found.keys).sorted() == [])
    }

    /// What the table says and what `AppTraces` lists are the same.
    @Test func everyFileIsListed() {
        // What the writers write.
        let written = Self.writers.values.flatMap { destination -> [String] in
            // Only in our own folder.
            if case .listed(let paths) = destination { paths } else { [] }
        }
        // Neither has more.
        #expect(Set(written) == Set(AppTraces.files.map(\.path)))
        // And each is there once.
        #expect(Set(AppTraces.files.map(\.path)).count == AppTraces.files.count)
    }

    /// `brew uninstall --zap` deletes the same places as the app's own uninstaller.
    @Test func homebrewKnowsEveryPlace() throws {
        // The released app on somebody's Mac.
        let places = AppPlaces(
            home: URL(fileURLWithPath: "/~"), identity: AppIdentity(bundleID: AppLifecycle.releaseBundleID))
        // The cask.
        let cask = try String(
            contentsOf: Self.packages.deletingLastPathComponent()
                .appendingPathComponent("Scripts/homebrew/betternotchout.rb"), encoding: .utf8)
        // Everything in quotes that begins at home.
        let listed = cask.matches(of: /"(~\/[^"]+)"/).map { "/" + $0.1 }
        // The same, in any order.
        #expect(
            listed.sorted() == ([places.support, places.settingsFile] + places.libraryLeftovers).map(\.path).sorted())
    }

    /// Every setting's area is listed, so backup and sync know it.
    @Test func everySettingIsListed() throws {
        // Every key's name, up to the first dot.
        let areas = try Self.matches(#"(?:SettingKey|LayoutKey)(?:<[^(]*>)?\(\s*"([A-Za-z]+)\."#)
        // The search works.
        #expect(areas.count > 60)
        // All of them.
        #expect(areas.subtracting(AppTraces.settingAreas).sorted() == [])
    }

    /// Settings that a backup or the sync treats differently exist; a renamed one would slip through.
    @Test func exceptionsAreRealSettings() {
        // All of the source.
        let everything = Self.sources.filter { $0.key != "Housekeeping/AppTraces.swift" }.values.joined()
        // Each exception.
        for name in AppTraces.neverCopied.union(AppTraces.perMac).union(AppTraces.content) {
            // A feature's switch is made from its ID.
            let parts = name.split(separator: ".")
            // Its name, or the feature's.
            let isSwitch = parts.first == "feature" && parts.last == "enabled"
            // As it's written in the source.
            let needle = isSwitch ? "\"\(parts[1])\"" : "\"\(name)\""
            // Looked for outside of #expect, which would print all of the source.
            let isThere = everything.contains(needle)
            // It's there.
            #expect(isThere, "\(name)")
        }
    }

    /// Secrets are only written by two types, and each name is listed.
    @Test func everySecretIsListed() {
        // Who talks to the Keychain.
        let writers = Self.sources.filter { $0.value.contains("SecItemAdd(") }.keys
        // The app's own service, and Face Unlock's; both are swept.
        #expect(Set(writers) == ["Keeper/DirectKeychain.swift", "FaceUnlock/FaceVault.swift"])
        // Both use this copy's services.
        let services = AppPlaces.current.keychainServices
        // The same.
        #expect(services == [AppIdentity.current.keychainService, AppIdentity.current.faceUnlockService])
        // All of the source.
        let everything = Self.sources.filter { $0.key != "Housekeeping/AppTraces.swift" }.values.joined()
        // Each listed name is used somewhere.
        for name in AppTraces.secrets {
            // Looked for outside of #expect, which would print all of the source.
            let isThere = everything.contains("\"\(name)")
            // It's there.
            #expect(isThere, "\(name)")
        }
    }

    /// Who writes to the defaults without a typed key.
    @Test func directDefaultsAreKnown() {
        // Past the settings store.
        let writers = Self.sources.filter { $0.value.contains("UserDefaults.standard.set(") }.keys
        // The menu bar's dividers, beside macOS's own notes about them.
        #expect(Set(writers) == ["MenuBarIcons/MenuBarDividers.swift"])
    }

    /// What's ours, what's copied and what's shared.
    @Test func settingsAreSorted() {
        // An ordinary setting goes everywhere.
        #expect(AppTraces.isSynced("clipboard.limit"))
        // So does a shortcut.
        #expect(AppTraces.isSynced("KeyboardShortcuts_toggleIsland"))
        // Folders are in a backup, but not on other Macs.
        #expect(AppTraces.isCopied("capture.folder") && !AppTraces.isSynced("capture.folder"))
        // Displays as well.
        #expect(AppTraces.isCopied("display.main") && !AppTraces.isSynced("display.main"))
        // These have to be switched on in person.
        for name in ["feature.faceUnlock.enabled", "feature.agents.enabled", "feature.localAPI.enabled"] {
            // In no copy.
            #expect(AppTraces.isOurs(name) && !AppTraces.isCopied(name))
        }
        // Which events were dismissed and which notifications were removed is only true on this Mac.
        for name in ["calendar.island.dismissed", "notifications.removed"] {
            // A reset deletes it, and no copy has it.
            #expect(AppTraces.isOurs(name) && !AppTraces.isCopied(name))
            // "Restore Defaults" doesn't bring them back.
            #expect(!AppTraces.isRestorable(name))
        }
        // macOS's notes aren't ours.
        for name in ["NSWindow Frame BetterNotchOutSettings", "AppleLanguages", "NSNavLastRootDirectory"] {
            // Left alone.
            #expect(!AppTraces.isOurs(name))
        }
    }
}
