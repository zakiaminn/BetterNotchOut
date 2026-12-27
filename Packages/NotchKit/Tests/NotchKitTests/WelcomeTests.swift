// Foundation provides UserDefaults.
import Foundation
// Swift Testing provides @Test, @Suite and #expect.
import Testing

// The module under test.
@testable import NotchKit

/// Tests for what the app shows when it starts (APP-03).
@Suite("Welcome")
struct WelcomeTests {
    /// New users get the tour, those who updated get the news, and everybody else is left alone.
    @Test func showsWhatIsDue() {
        // Nothing stored at all.
        #expect(WelcomeKind.due(hadSettings: false, lastVersion: "", current: "1.0.0") == .tour)
        // From 0.1.2, which didn't write its version down.
        #expect(WelcomeKind.due(hadSettings: true, lastVersion: "", current: "1.0.0") == .whatsNew)
        // An update.
        #expect(WelcomeKind.due(hadSettings: true, lastVersion: "1.0.0", current: "1.1.0") == .whatsNew)
        // From a beta to its release.
        #expect(WelcomeKind.due(hadSettings: true, lastVersion: "1.1.0-beta.2", current: "1.1.0") == .whatsNew)
        // The same again.
        #expect(WelcomeKind.due(hadSettings: true, lastVersion: "1.1.0", current: "1.1.0") == .nothing)
        // Back to an older one.
        #expect(WelcomeKind.due(hadSettings: true, lastVersion: "1.1.0", current: "1.0.0") == .nothing)
    }

    /// Only the app's own settings count, not what macOS keeps in the same place.
    @Test func noticesOldSettings() {
        // A domain nobody has.
        let domain = "NotchKitTests.\(UUID().uuidString)"
        // Gone afterwards.
        defer { UserDefaults.standard.removePersistentDomain(forName: domain) }
        // Empty.
        #expect(!WelcomeKind.hasSettings(domain: domain))
        // A window's place, by macOS.
        UserDefaults.standard.setPersistentDomain(["NSWindow Frame Settings": "0 0 1 1"], forName: domain)
        // Still new.
        #expect(!WelcomeKind.hasSettings(domain: domain))
        // A shortcut, which every version stored on its first start.
        UserDefaults.standard.setPersistentDomain(["KeyboardShortcuts_toggleIsland": "{}"], forName: domain)
        // Was here before.
        #expect(WelcomeKind.hasSettings(domain: domain))
    }

    /// The changelog has one part per version, and only the right one is read.
    @Test func readsReleaseNotes() throws {
        // Two versions.
        let changelog = """
            # Changelog

            What changed.

            ## 1.1.0

            Better.

            - **New**: one thing.
            - Another thing
              that goes on.

            ## 1.0.0

            - Old.
            """
        // The newer one.
        let notes = try #require(ReleaseNotes(version: "1.1.0", changelog: changelog))
        // Before the points.
        #expect(notes.introduction == "Better.")
        // The points, with their Markdown.
        #expect(notes.points == ["**New**: one thing.", "Another thing that goes on."])
        // The older one.
        #expect(ReleaseNotes(version: "1.0.0", changelog: changelog)?.points == ["Old."])
        // "1.0" isn't "1.0.0".
        #expect(ReleaseNotes(version: "1.0", changelog: changelog) == nil)
    }

    /// The real changelog can be read, and Markdown in it comes out as text.
    @Test func readsTheRealChangelog() throws {
        // At the top of the repository.
        let file = URL(fileURLWithPath: #filePath)
            // Up from the test, its folder, the tests, the package and the packages.
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            // To the top.
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("CHANGELOG.md")
        // Its text.
        let changelog = try String(contentsOf: file, encoding: .utf8)
        // The first beta has a point with a dash inside, and a link before the points.
        let notes = try #require(ReleaseNotes(version: "0.1.0", changelog: changelog))
        // All of its points.
        #expect(notes.points.count == 5)
        // The introduction is Markdown too.
        #expect(notes.introduction.contains("[open an issue]"))
        // A link becomes its words.
        #expect(
            String(WhatsNewView.styled("See [this](https://example.com) **now**").characters) == "See this now")
    }
}

/// Tests for the report the user can copy (APP-02).
@Suite("Diagnostics")
struct DiagnosticsTests {
    /// Every fact is in the text, and nothing about the user.
    @Test func describesTheMac() {
        // Made-up facts.
        var report = Diagnostics()
        // The app.
        report.app = "1.0.0 (7)"
        // macOS.
        report.system = "26.3.0"
        // The Mac.
        report.hardware = "MacBookPro18,3, Apple M1 Pro"
        // One display.
        report.displays = "1, 1 with a notch"
        // English.
        report.language = "en"
        // Installed.
        report.copy = AppCopy(place: .applications, signature: .certificate)
        // One of two is there.
        report.permissions = [("accessibility", .granted), ("camera", .denied)]
        // One feature.
        report.features = [Diagnostics.FeatureLine(id: "huds", state: "running")]
        // As the user sees it.
        #expect(
            report.text == """
                BetterNotchOut 1.0.0 (7)
                macOS 26.3.0
                Mac: MacBookPro18,3, Apple M1 Pro
                Displays: 1, 1 with a notch
                Language: en
                Runs from: the Applications folder
                Signed with: a certificate

                Permissions
                - accessibility: granted
                - camera: denied

                Features that are on
                - huds: running
                """)
    }

    /// An error with a path doesn't name the user.
    @Test func hidesTheHomeFolder() {
        // As it's in an error.
        let message = "Can't read /Users/somebody/Library/file"
        // Shortened.
        #expect(Diagnostics.withoutHome(message, home: "/Users/somebody") == "Can't read ~/Library/file")
        // The state of a feature that failed uses it.
        #expect(Diagnostics.describe(.failed("no \(NSHomeDirectory())/x")) == "failed: no ~/x")
        // What a feature waits for.
        #expect(Diagnostics.describe(.needsPermission([.accessibility])) == "waiting for accessibility")
    }

    /// Where the app runs from decides whether permissions stay.
    @Test func knowsWhereItRuns() {
        // Somebody's home folder.
        let home = URL(fileURLWithPath: "/Users/somebody")
        // The usual place.
        #expect(AppCopy.place(of: URL(fileURLWithPath: "/Applications/A.app"), home: home) == .applications)
        // The user's own.
        #expect(
            AppCopy.place(of: URL(fileURLWithPath: "/Users/somebody/Applications/A.app"), home: home) == .applications)
        // Just downloaded.
        #expect(
            AppCopy.place(of: URL(fileURLWithPath: "/Users/somebody/Downloads/A.app"), home: home) == .elsewhere)
        // macOS's hidden copy.
        #expect(
            AppCopy.place(
                of: URL(fileURLWithPath: "/private/var/folders/x/T/AppTranslocation/1/d/A.app"), home: home)
                == .translocated)
    }

    /// Lists with a + get more steps than questions macOS asks itself.
    @Test @MainActor func explainsPermissions() {
        // The hard kind, which doesn't need a restart.
        let hard = PermissionGuide(PermissionsCenter.accessibilityDescriptor, state: .denied).steps
        // Ask, switch, add, remove and add again.
        #expect(hard.count >= 4)
        // The kind with a restart ends with it.
        #expect(PermissionGuide(PermissionsCenter.inputMonitoringDescriptor, state: .denied).steps.count == 5)
        // The easy kind.
        #expect(PermissionGuide(PermissionDescriptor.camera, state: .denied).steps.count == 2)
    }

    /// Contacts count at once when they're allowed in macOS's question. After a "no" macOS goes on saying no until
    /// the app is started again, so only then the row says so.
    @Test @MainActor func contactsNeedARestartAfterARefusal() {
        // The permission.
        let contacts = PermissionDescriptor.contacts
        // Never asked: ask, or look in System Settings.
        #expect(!contacts.offersRestart(in: .unknown) && PermissionGuide(contacts, state: .unknown).steps.count == 2)
        // Refused: the same two, and the restart as the last step, for which the row has the button.
        #expect(contacts.offersRestart(in: .denied) && PermissionGuide(contacts, state: .denied).steps.count == 3)
        // Allowed: nothing is left to do.
        #expect(!contacts.offersRestart(in: .granted))
        // Others stay as they were: always, or never.
        #expect(PermissionsCenter.accessibilityDescriptor.offersRestart(in: .granted))
        // Never, whatever the user said.
        #expect(!PermissionDescriptor.camera.offersRestart(in: .denied))
    }
}
